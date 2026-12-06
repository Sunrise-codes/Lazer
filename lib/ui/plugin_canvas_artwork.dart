import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;

import '../cache/media_cache.dart';
import '../widgets/artwork_image.dart';

typedef _Raster = ({int width, int height, Uint8List rgba});

/// Keep source RGB and alpha independent for projected and filtered artwork.
class PluginArtworkSource {
  PluginArtworkSource._(this._raster, this.planes);
  final _Raster _raster;
  int get width => _raster.width;
  int get height => _raster.height;
  final ui.Image planes;

  static Future<PluginArtworkSource> load(ImageProvider provider) async {
    final bytes = switch (provider) {
      MemoryImage p => p.bytes,
      ArtworkImage p => await ArtworkCache.shared.bytes(p.url),
      _ => throw ArgumentError('Unknown artwork source'),
    };
    final raster = await compute(_straightPng, bytes) ?? await _decode(bytes);
    final packed = await compute(_pack, raster);
    final ready = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      packed,
      raster.width,
      raster.height + (raster.height + 2) ~/ 3,
      ui.PixelFormat.rgba8888,
      ready.complete,
    );
    return PluginArtworkSource._(raster, await ready.future);
  }

  static _Raster? _straightPng(Uint8List bytes) {
    if (bytes.length < 33) return null;
    final header = ByteData.sublistView(bytes);
    if (header.getUint32(0) != 0x89504e47 ||
        header.getUint32(4) != 0x0d0a1a0a) {
      return null;
    }
    final w = header.getUint32(16), h = header.getUint32(20);
    if (w < 1 || h < 1 || w > 4096 || h > 4096 || w * h > 4 * 1024 * 1024) {
      return null;
    }
    final frame = img.PngDecoder().decode(bytes, frame: 0);
    if (frame == null) return null;
    final rgba = frame.convert(format: img.Format.uint8, numChannels: 4);
    return (
      width: w,
      height: h,
      rgba: rgba.getBytes(order: img.ChannelOrder.rgba),
    );
  }

  static Future<_Raster> _decode(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        final w = descriptor.width, h = descriptor.height;
        final limit = 2048 / (w > h ? w : h);
        final codec = await descriptor.instantiateCodec(
          targetWidth: limit < 1 ? (w * limit).round().clamp(1, 2048) : w,
          targetHeight: limit < 1 ? (h * limit).round().clamp(1, 2048) : h,
        );
        try {
          final image = (await codec.getNextFrame()).image;
          try {
            final data = await image.toByteData(
              format: ui.ImageByteFormat.rawStraightRgba,
            );
            return (
              width: image.width,
              height: image.height,
              rgba: Uint8List.sublistView(data!),
            );
          } finally {
            image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  static Uint8List _pack(_Raster image) {
    final w = image.width, h = image.height;
    final packed = Uint8List(w * (h + (h + 2) ~/ 3) * 4);
    for (var i = 3; i < packed.length; i += 4) {
      packed[i] = 255;
    }
    for (var y = 0; y < h; y++) {
      final mask = 4 * (h + y ~/ 3) * w + y % 3;
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        packed[i] = image.rgba[i];
        packed[i + 1] = image.rgba[i + 1];
        packed[i + 2] = image.rgba[i + 2];
        packed[mask + x * 4] = image.rgba[i + 3];
      }
    }
    return packed;
  }
}

class PluginArtworkLoader extends StatefulWidget {
  const PluginArtworkLoader({
    super.key,
    required this.provider,
    required this.builder,
  });
  final ImageProvider provider;
  final Widget Function(PluginArtworkSource?) builder;
  @override
  State<PluginArtworkLoader> createState() => _PluginArtworkLoaderState();
}

class _PluginArtworkLoaderState extends State<PluginArtworkLoader> {
  int generation = 0;
  PluginArtworkSource? current;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(PluginArtworkLoader old) {
    super.didUpdateWidget(old);
    if (widget.provider != old.provider) {
      _retire();
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final epoch = ++generation;
    try {
      final source = await PluginArtworkSource.load(widget.provider);
      if (!mounted || epoch != generation) {
        source.planes.dispose();
        return;
      }
      setState(() => current = source);
    } catch (_) {
      // An unavailable current cover leaves the plugin's static base visible.
    }
  }

  void _retire() {
    final image = current?.planes;
    current = null;
    if (image != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => image.dispose());
    }
  }

  @override
  void dispose() {
    generation++;
    _retire();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(current);
}

typedef PluginArtworkPass = ({
  int x,
  int y,
  int width,
  int height,
  int start,
  int uSize,
  int vSize,
});

/// Compose a static base with a UV map or a sequence of masked artwork layers.
class PluginMappedArtwork extends StatefulWidget {
  const PluginMappedArtwork({
    super.key,
    required this.base,
    required this.map,
    required this.artwork,
    this.x = 0,
    this.y = 0,
    this.clear,
    this.passes,
    this.source,
    this.builder,
  });
  final ui.Image base, map;
  final ui.Image? clear;
  final ImageProvider artwork;
  final int x, y;
  final List<PluginArtworkPass>? passes;
  final PluginArtworkSource? source;
  final Widget Function(ui.Image? image)? builder;

  static List<PluginArtworkPass>? parsePasses(
    Object? data,
    ui.Image base,
    ui.Image atlas,
  ) {
    if (data is! List || data.isEmpty || data.length > 32) return null;
    final passes = <PluginArtworkPass>[];
    var pixels = 0;
    for (final row in data) {
      if (row is! List || row.isEmpty) return null;
      final project = row.first == 'project';
      if ((!project && row.first != 'over') ||
          row.length != (project ? 8 : 6) ||
          !row.skip(1).every((n) => n is int && n >= 0 && n <= 0x1000000)) {
        return null;
      }
      final x = row[1] as int, y = row[2] as int;
      final w = row[3] as int, h = row[4] as int, start = row[5] as int;
      final u = project ? row[6] as int : 0, v = project ? row[7] as int : 0;
      if (w == 0 ||
          h == 0 ||
          x + w > base.width ||
          y + h > base.height ||
          project && (u < 1 || u > 4096 || v < 1 || v > 4096)) {
        return null;
      }
      final count = w * h;
      final end = start + (project ? count * 3 : count + (count + 2) ~/ 3);
      pixels += count;
      if (end > atlas.width * atlas.height || pixels > 16 * 1024 * 1024) {
        return null;
      }
      passes.add((
        x: x,
        y: y,
        width: w,
        height: h,
        start: start,
        uSize: u,
        vSize: v,
      ));
    }
    return passes;
  }

  @override
  State<PluginMappedArtwork> createState() => _MappedArtworkState();
}

class _MappedArtworkState extends State<PluginMappedArtwork> {
  ImageStream? stream;
  ImageStreamListener? listener;
  ui.Image? composed;
  int generation = 0;
  PluginArtworkSource? resolvedSource;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(PluginMappedArtwork old) {
    super.didUpdateWidget(old);
    if (widget.base != old.base ||
        widget.map != old.map ||
        widget.clear != old.clear ||
        widget.source != old.source ||
        !listEquals(widget.passes, old.passes) ||
        widget.artwork != old.artwork ||
        widget.x != old.x ||
        widget.y != old.y) {
      _resolve(force: true);
    }
  }

  void _resolve({bool force = false}) {
    if (widget.source case final source?) {
      if (!force && identical(resolvedSource, source)) return;
      _detach();
      composed?.dispose();
      composed = null;
      resolvedSource = source;
      unawaited(_compose(null, ++generation));
      return;
    }
    resolvedSource = null;
    final next = widget.artwork.resolve(createLocalImageConfiguration(context));
    if (!force && stream?.key == next.key) return;
    _detach();
    composed?.dispose();
    composed = null;
    stream = next;
    listener = ImageStreamListener((info, _) {
      unawaited(_compose(info, ++generation));
    }, onError: (Object _, StackTrace? _) {});
    next.addListener(listener!);
  }

  Future<void> _compose(ImageInfo? info, int epoch) async {
    final cover = info?.image, raster = widget.source?._raster;
    final base = widget.base,
        map = widget.map,
        clear = widget.clear,
        x = widget.x,
        y = widget.y,
        passes = widget.passes;
    try {
      final width = base.width, height = base.height;
      final mw = map.width, mh = map.height ~/ 2;
      if (passes == null &&
          (map.height.isOdd ||
              x < 0 ||
              y < 0 ||
              x + mw > width ||
              y + mh > height)) {
        return;
      }
      if (clear != null && (clear.width != mw || clear.height != mh)) return;
      final cw = raster?.width ?? cover!.width,
          ch = raster?.height ?? cover!.height;
      Future<ByteData?> rawData(ui.Image image) =>
          image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      final raw = await Future.wait([
        rawData(base),
        rawData(map),
        if (raster != null)
          Future.value(ByteData.sublistView(raster.rgba))
        else
          rawData(cover!),
        if (clear != null) rawData(clear),
      ]);
      if (!mounted || epoch != generation || raw.any((b) => b == null)) return;
      final rgba = await compute(_remap, (
        bytes: raw.map((b) => Uint8List.sublistView(b!)).toList(),
        width: width,
        mw: mw,
        mh: mh,
        cw: cw,
        ch: ch,
        x: x,
        y: y,
        passes: passes,
      ));
      if (!mounted || epoch != generation) return;
      final done = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        rgba,
        width,
        height,
        ui.PixelFormat.rgba8888,
        done.complete,
      );
      final image = await done.future;
      if (!mounted || epoch != generation) {
        image.dispose();
      } else {
        composed?.dispose();
        setState(() => composed = image);
      }
    } catch (error, stack) {
      if (mounted && epoch == generation) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'plugin canvas',
            context: ErrorDescription('while composing page artwork'),
          ),
        );
      }
    } finally {
      info?.dispose();
    }
  }

  void _detach() {
    generation++;
    if (listener != null) stream?.removeListener(listener!);
    stream = null;
    listener = null;
  }

  @override
  void dispose() {
    _detach();
    composed?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => KeyedSubtree(
    key: ValueKey(composed != null),
    child:
        widget.builder?.call(composed) ??
        RawImage(
          image: composed,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.low,
        ),
  );
}

typedef _Mapping = ({
  List<Uint8List> bytes,
  int width,
  int mw,
  int mh,
  int cw,
  int ch,
  int x,
  int y,
  List<PluginArtworkPass>? passes,
});

Uint8List _remap(_Mapping p) {
  final base = p.bytes[0], map = p.bytes[1], cover = p.bytes[2];
  if (p.passes case final passes?) {
    for (final pass in passes) {
      _applyPass(base, map, cover, p.width, p.cw, p.ch, pass);
    }
  } else {
    _applyGainMap(p);
  }
  for (int i = 0; i < base.length; i += 4) {
    final alpha = base[i + 3];
    if (alpha < 255) {
      for (int c = 0; c < 3; c++) {
        base[i + c] = (base[i + c] * alpha + 127) ~/ 255;
      }
    }
  }
  return base;
}

void _applyGainMap(_Mapping p) {
  final base = p.bytes[0], map = p.bytes[1], cover = p.bytes[2];
  final clear = p.bytes.length == 4 ? p.bytes[3] : null;
  final plane = 4 * p.mw * p.mh;
  for (int y = 0; y < p.mh; y++) {
    for (int x = 0; x < p.mw; x++) {
      final i = (y * p.mw + x) * 4;
      final redGain = map[i + 2], adjustments = map[i + plane + 2];
      if (redGain == 0 && adjustments == 0x88) continue;
      final u = (((map[i] << 8) | map[i + plane]) * p.cw) ~/ 65536;
      final v = (((map[i + 1] << 8) | map[i + plane + 1]) * p.ch) ~/ 65536;
      final src = 4 * (p.cw * v + u), dst = 4 * (p.width * (p.y + y) + p.x + x);
      final alpha = cover[src + 3];
      for (int c = 0; c < 3; c++) {
        final gain = switch (c) {
          1 => redGain + (adjustments >> 4) - 8,
          2 => redGain + (adjustments & 15) - 8,
          _ => redGain,
        };
        final opaque = base[dst + c] * 255 + cover[src + c] * gain;
        final transparent = (clear?[i + c] ?? base[dst + c]) * 255;
        base[dst + c] =
            ((opaque * alpha + transparent * (255 - alpha) + 32512) ~/ 65025)
                .clamp(0, 255);
      }
    }
  }
}

void _applyPass(
  Uint8List base,
  Uint8List atlas,
  Uint8List cover,
  int width,
  int cw,
  int ch,
  PluginArtworkPass pass,
) {
  final count = pass.width * pass.height;
  final first = pass.start * 4, controls = first + 4 * count;
  final project = pass.uSize != 0;
  for (var y = 0, i = 0; y < pass.height; y++) {
    var dst = ((pass.y + y) * width + pass.x) * 4;
    for (var x = 0; x < pass.width; x++, i++, dst += 4) {
      final fg = first + 4 * i;
      var alpha = 0, source = 0, coverWeight = 0, frameWeight = 0;
      if (project) {
        final control = controls + 4 * i, limit = atlas[control + 1];
        if (limit == 0) continue;
        final address = control + count * 4, frameAlpha = atlas[control];
        if (atlas[address + 2] != 0) {
          final high = atlas[control + 2];
          final u = (high >> 4) * 256 + atlas[address];
          final v = (high & 15) * 256 + atlas[address + 1];
          if (u < pass.uSize && v < pass.vSize) {
            source = ((v * ch ~/ pass.vSize) * cw + u * cw ~/ pass.uSize) * 4;
            coverWeight = cover[source + 3] * (255 - frameAlpha);
          }
        }
        frameWeight = 255 * frameAlpha;
        alpha = ((frameWeight + coverWeight + 127) ~/ 255).clamp(0, limit);
      } else {
        alpha = atlas[controls + 4 * (i ~/ 3) + i % 3];
      }
      if (alpha == 0) continue;
      final weight = frameWeight + coverWeight;
      final under = base[dst + 3] * (255 - alpha);
      final combined = alpha * 255 + under;
      for (var c = 0; c < 3; c++) {
        var color = atlas[fg + c];
        if (coverWeight != 0) {
          color =
              (color * frameWeight +
                  cover[source + c] * coverWeight +
                  weight ~/ 2) ~/
              weight;
        }
        base[dst + c] =
            (color * alpha * 255 + base[dst + c] * under + combined ~/ 2) ~/
            combined;
      }
      base[dst + 3] = (combined + 127) ~/ 255;
    }
  }
}
