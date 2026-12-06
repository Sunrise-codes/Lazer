part of 'plugin_canvas_sprites.dart';

// Match the precision of the vertex stream, including intermediate products.
// Preparing these planes once per primitive also keeps them out of the
// fragment program compiled by the desktop graphics driver.
final _floatWord = Float32List(1);
double _f32(double n) {
  _floatWord[0] = n;
  return _floatWord[0];
}

Offset _point32(Offset p) => Offset(_f32(p.dx), _f32(p.dy));
double _cross32(Offset a, Offset b) =>
    _f32(_f32(a.dx * b.dy) - _f32(a.dy * b.dx));

typedef _ClipPoint = ({double x, double y, double w});

_ClipPoint _clipPoint(Offset point, double reciprocalW, Size size) {
  double coordinate(double logical, double extent) {
    final center = extent * .5;
    return _f32(_f32((logical - center) / center) / reciprocalW);
  }

  return (
    x: coordinate(point.dx, size.width),
    y: coordinate(point.dy, size.height),
    w: _f32(1 / reciprocalW),
  );
}

Offset _projectToViewport(_ClipPoint point, Size device) {
  final projectedW = point.w == 0 ? 1.0 : _f32(1 / point.w);
  double coordinate(double clip, double pixels) {
    final half = _f32(pixels * .5);
    return _f32(_f32(_f32(clip * projectedW) * half) + half);
  }

  return Offset(
    coordinate(point.x, device.width),
    coordinate(point.y, device.height),
  );
}

double _snapCoordinate(double device, double grid) {
  final x = device * grid, lo = x.floor();
  return (x - lo == .5 && lo.isEven ? lo : (x + .5).floor()) / grid;
}

Offset _nearestEven(Offset p, double grid) => grid <= 0
    ? p
    : Offset(_snapCoordinate(p.dx, grid), _snapCoordinate(p.dy, grid));

// A triangle crossing the eye plane can project to an unbounded region.
// Keep its winding and clip it before dividing by w and snapping the edges.
List<double>? _cameraCoverage(
  List<_ClipPoint> quad,
  List<int> indices,
  Size viewport,
  double grid,
) {
  var polygon = [for (final i in indices) (point: quad[i], sourceEdge: true)];
  for (var plane = 0; plane < 5; plane++) {
    double distance(_ClipPoint p) => switch (plane) {
      0 => p.w,
      1 => _f32(p.w + p.x),
      2 => _f32(p.w - p.x),
      3 => _f32(p.w + p.y),
      _ => _f32(p.w - p.y),
    };
    final input = polygon;
    polygon = [];
    var a = input.last.point, da = distance(a);
    for (final vertex in input) {
      final b = vertex.point, db = distance(b);
      if ((da < 0) != (db < 0)) {
        final inv = _f32(1 / _f32(db - da));
        double cut(double u, double v) =>
            _f32(_f32(_f32(db * u) - _f32(da * v)) * inv);
        final p = (x: cut(a.x, b.x), y: cut(a.y, b.y), w: cut(a.w, b.w));
        polygon.add((point: p, sourceEdge: da >= 0 && vertex.sourceEdge));
      }
      if (db >= 0) polygon.add(vertex);
      a = b;
      da = db;
    }
    if (polygon.length < 3) return null;
  }
  final points = [
    for (final v in polygon)
      _nearestEven(_projectToViewport(v.point, viewport), grid),
  ];
  var area = 0.0;
  var a = points.last;
  for (final b in points) {
    area += a.dx * b.dy - a.dy * b.dx;
    a = b;
  }
  if (area == 0) return null;
  final edges = <double>[];
  for (var i = 0; i < points.length; i++) {
    final b = points[i];
    if (polygon[i].sourceEdge && a != b) {
      final edge = (b - a) * area.sign;
      edges.addAll([a.dx, a.dy, edge.dx, edge.dy]);
    }
    a = b;
  }
  // The canvas already clips against the viewport. Its top edge accepts
  // every in-bounds MSAA sample and fills any unused shader edge slot.
  while (edges.length < 12) {
    edges.addAll(const [0, 0, 1, 0]);
  }
  return edges;
}

// Coverage uses the edge after viewport clipping. Attribute interpolation
// uses the triangle before clipping, including for pixels along the border.
(Offset, Offset) _clipEdge(
  Offset a,
  Offset b,
  Size viewport,
  double grid,
) {
  final delta = _point32(b - a);
  var start = 0.0, end = 1.0;
  void clip(double from, double step, double extent) {
    if (step == 0) return;
    final lo = _f32(-from / step);
    final hi = _f32(_f32(extent - from) / step);
    start = math.max(start, math.min(lo, hi));
    end = math.min(end, math.max(lo, hi));
  }

  clip(a.dx, delta.dx, viewport.width);
  clip(a.dy, delta.dy, viewport.height);
  final first = start < end && start > 0
      ? _point32(a + _point32(delta * start))
      : a;
  final last = start < end && end < 1 ? _point32(a + _point32(delta * end)) : b;
  return (_nearestEven(first, grid), _nearestEven(last, grid));
}

// A feathered strip interpolates a single opacity (or texture distance)
// between its two edges. Its viewport projection has already taken place.
void _ringTriangle(
  List<double> out,
  Offset va,
  Offset vb,
  Offset vc,
  double la,
  double lb,
  double lc,
  Size viewport,
  double grid,
) {
  final a = _nearestEven(va, grid),
      b = _nearestEven(vb, grid),
      c = _nearestEven(vc, grid);
  final ab = b - a, ac = c - a;
  final area = _cross32(ab, ac);
  if (area == 0) {
    out.addAll(List.filled(16, 0.0));
    return;
  }
  final bounds = Rect.fromPoints(
    va,
    vb,
  ).expandToInclude(Rect.fromPoints(vc, vc));
  final clipped =
      bounds.left < 0 ||
      bounds.top < 0 ||
      bounds.right > viewport.width ||
      bounds.bottom > viewport.height;
  void edge(Offset rawA, Offset rawB, Offset start, Offset end) {
    if (clipped) {
      (start, end) = _clipEdge(rawA, rawB, viewport, grid);
    }
    final v = (end - start) * area.sign;
    out.addAll([start.dx, start.dy, v.dx, v.dy]);
  }

  edge(va, vb, a, b);
  edge(vb, vc, b, c);
  edge(vc, va, c, a);
  out.addAll([
    a.dx,
    a.dy,
    ((lb - la) * ac.dy - (lc - la) * ab.dy) / area,
    ((lc - la) * ab.dx - (lb - la) * ac.dx) / area,
  ]);
}

void _spriteTriangle(
  List<double> output,
  List<int> indices,
  List<Offset> vertices,
  List<Offset> uv,
  List<double> reciprocalW,
  List<double> color,
  Size viewport,
  double grid, {
  bool screenRectangle = false,
  List<_ClipPoint>? cameraQuad,
}) {
  final points = [for (final i in indices) _nearestEven(vertices[i], grid)];
  final w = [for (final i in indices) _f32(1 / reciprocalW[i])];
  final area = _cross32(points[1] - points[0], points[2] - points[0]);
  if (area == 0) {
    output.addAll(List.filled(36, 0.0));
    return;
  }
  if (cameraQuad != null) {
    final edges = _cameraCoverage(cameraQuad, indices, viewport, grid);
    if (edges == null) {
      output.addAll(List.filled(36, 0.0));
      return;
    }
    output.addAll(edges);
  } else {
    for (var i = 0; i < 3; i++) {
      final next = (i + 1) % 3;
      final (a, b) = grid > 0
          ? _clipEdge(
              vertices[indices[i]],
              vertices[indices[next]],
              viewport,
              grid,
            )
          : (points[i], points[next]);
      final edge = (b - a) * (area.sign * w[(i + 2) % 3].sign);
      output.addAll([a.dx, a.dy, edge.dx, edge.dy]);
    }
  }

  // Rotate each triangle to its farthest vertex, breaking ties in clip
  // space. Retain the winding when two vertices share an extremum.
  final clipY = [
    for (var i = 0; i < 3; i++)
      _f32(_f32(viewport.height * .5 - points[i].dy) * w[i]),
  ];
  final lowest = clipY.reduce(math.min), farthest = w.reduce(math.max);
  final first =
      ((clipY[1] == lowest ? 1 : 0) + (clipY[2] == lowest ? 2 : 0)) % 3;
  // On a screen-aligned rectangle both triangles interpolate from its
  // bottom-right corner, including samples on the shared diagonal.
  final a = screenRectangle
      ? indices.indexOf(2)
      : (first +
                (w[(first + 1) % 3] == farthest ? 1 : 0) +
                (w[(first + 2) % 3] == farthest ? 2 : 0)) %
            3;
  final b = (a + 1) % 3, c = (a + 2) % 3;
  final aw = reciprocalW[indices[a]];
  final e1 = _point32(_point32(points[b] - points[a]) * w[b]);
  final e2 = _point32(_point32(points[c] - points[a]) * w[c]);
  final inv = _f32(1 / _cross32(e1, e2));
  final n1 = Offset(e2.dy, -e2.dx), n2 = Offset(-e1.dy, e1.dx);
  final g0 = _point32(
    _point32(_point32(-n2 * w[c]) - _point32(n1 * w[b])) * _f32(inv * aw),
  );
  final g1 = _point32(n1 * inv), g2 = _point32(n2 * inv);
  final depth = _point32(_point32(g0 + g1) + g2);
  final ua = uv[indices[a]], ub = uv[indices[b]], uc = uv[indices[c]];
  Offset slope(double x, double y, double z) => _point32(
    _point32(_point32(ua * x) + _point32(ub * y)) + _point32(uc * z),
  );
  final dx = slope(g0.dx, g1.dx, g2.dx), dy = slope(g0.dy, g1.dy, g2.dy);
  double tint(double k, double x, double y, double z) =>
      _f32(_f32(_f32(k * x) + _f32(k * y)) + _f32(k * z));
  output.addAll([
    points[a].dx,
    points[a].dy,
    depth.dx,
    depth.dy,
    dx.dx,
    dx.dy,
    dy.dx,
    dy.dy,
    _f32(ua.dx * aw),
    _f32(ua.dy * aw),
    aw,
    1,
    for (final k in color) tint(k, g0.dx, g1.dx, g2.dx),
    for (final k in color) tint(k, g0.dy, g1.dy, g2.dy),
    for (final k in color) _f32(k * aw),
  ]);
}
