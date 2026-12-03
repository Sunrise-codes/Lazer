import 'package:flutter/widgets.dart';

import '../theme/lazer_theme.dart' show formatSkinColor, parseSkinColor;

@immutable
sealed class LuaPluginPageNode {
  const LuaPluginPageNode(this.flex);

  static const maxDepth = 16;
  static const maxNodes = 256;

  final int flex;

  static LuaPluginPageNode fromSpec(Object? raw, Set<String> elementIds) {
    var remaining = maxNodes;
    LuaPluginPageNode read(Object? value, int depth) {
      if (depth > maxDepth || remaining-- <= 0) {
        throw const FormatException('Plugin page body exceeds layout limits');
      }
      if (value is! Map) {
        throw const FormatException('Invalid plugin page body node');
      }
      final flex = _number(value['flex'], 24) ?? 0;
      if (flex != flex.truncateToDouble()) {
        throw const FormatException('Invalid plugin page flex');
      }
      final type =
          value['type'] ?? (value.containsKey('ref') ? 'element' : null);
      if (type == 'element') {
        final ref = value['ref'] ?? value['id'];
        if (ref is! String || !elementIds.contains(ref)) {
          throw const FormatException('Unknown plugin page element reference');
        }
        return LuaPluginPageRef._(flex.toInt(), ref);
      }
      if (type == 'container') {
        return LuaPluginPageBox._(
          flex.toInt(),
          child: value['child'] == null
              ? null
              : read(value['child'], depth + 1),
          width: _number(value['width'], 2400),
          height: _number(value['height'], 2400),
          padding: _insets(value['padding']),
          margin: _insets(value['margin']),
          alignment: _alignment(value['alignment']),
          background: _color(value['background']),
          radius: _number(value['radius'], 96) ?? 0,
          borderColor: _color(value['borderColor']),
          borderWidth: _number(value['borderWidth'], 16) ?? 1,
        );
      }
      if (type == 'scroll') {
        return LuaPluginPageScroll._(
          flex.toInt(),
          read(value['child'], depth + 1),
        );
      }
      final kind = _enumValue(LuaPluginPageGroupType.values, type);
      final items = value['children'];
      final children = items is Map && items.isEmpty ? const [] : items;
      if (children is! List || children.length > remaining) {
        throw const FormatException('Invalid plugin page layout children');
      }
      final gap = _number(value['gap'], 96) ?? 0;
      final crossAxis = _enumValue(
        CrossAxisAlignment.values,
        value['crossAxis'] ?? 'start',
      );
      if (crossAxis == CrossAxisAlignment.baseline ||
          (kind == LuaPluginPageGroupType.wrap &&
              crossAxis == CrossAxisAlignment.stretch)) {
        throw const FormatException('Invalid plugin page crossAxis');
      }
      return LuaPluginPageGroup._(
        flex.toInt(),
        kind: kind,
        children: List.unmodifiable([
          for (final item in children) read(item, depth + 1),
        ]),
        gap: gap,
        runGap: _number(value['runGap'], 96) ?? gap,
        mainAxis: _enumValue(
          MainAxisAlignment.values,
          value['mainAxis'] ?? 'start',
        ),
        crossAxis: crossAxis,
        alignment: _alignment(value['alignment']) ?? Alignment.topLeft,
      );
    }

    return read(raw, 1);
  }

  Map<String, Object?> toSpec() => _encode((id) => id)!;

  LuaPluginPageNode retainReferences(
    Set<String> ids, {
    String? previousId,
    String? replacementId,
  }) {
    final spec = _encode((id) {
      if (id == previousId) return replacementId;
      return ids.contains(id) ? id : null;
    });
    return fromSpec(spec ?? {'type': 'column', 'children': []}, ids);
  }

  Map<String, Object?>? _encode(String? Function(String) reference);
}

final class LuaPluginPageRef extends LuaPluginPageNode {
  const LuaPluginPageRef._(super.flex, this.id);

  final String id;

  @override
  Map<String, Object?>? _encode(String? Function(String) reference) {
    final resolved = reference(id);
    return resolved == null
        ? null
        : {'ref': resolved, if (flex > 0) 'flex': flex};
  }
}

enum LuaPluginPageGroupType { row, column, wrap, stack }

final class LuaPluginPageGroup extends LuaPluginPageNode {
  const LuaPluginPageGroup._(
    super.flex, {
    required this.kind,
    required this.children,
    required this.gap,
    required this.runGap,
    required this.mainAxis,
    required this.crossAxis,
    required this.alignment,
  });

  final LuaPluginPageGroupType kind;
  final List<LuaPluginPageNode> children;
  final double gap, runGap;
  final MainAxisAlignment mainAxis;
  final CrossAxisAlignment crossAxis;
  final Alignment alignment;

  @override
  Map<String, Object?> _encode(String? Function(String) reference) => {
    'type': kind.name,
    if (flex > 0) 'flex': flex,
    if (gap > 0) 'gap': gap,
    if (runGap != gap) 'runGap': runGap,
    if (mainAxis != MainAxisAlignment.start) 'mainAxis': mainAxis.name,
    if (crossAxis != CrossAxisAlignment.start) 'crossAxis': crossAxis.name,
    if (alignment != Alignment.topLeft) 'alignment': _alignmentName(alignment),
    'children': [for (final child in children) ?child._encode(reference)],
  };
}

final class LuaPluginPageBox extends LuaPluginPageNode {
  const LuaPluginPageBox._(
    super.flex, {
    required this.child,
    required this.width,
    required this.height,
    required this.padding,
    required this.margin,
    required this.alignment,
    required this.background,
    required this.radius,
    required this.borderColor,
    required this.borderWidth,
  });

  final LuaPluginPageNode? child;
  final double? width, height;
  final EdgeInsets padding, margin;
  final Alignment? alignment;
  final Color? background, borderColor;
  final double radius, borderWidth;

  @override
  Map<String, Object?> _encode(String? Function(String) reference) => {
    'type': 'container',
    if (flex > 0) 'flex': flex,
    'width': ?width,
    'height': ?height,
    if (padding != EdgeInsets.zero) 'padding': _insetSpec(padding),
    if (margin != EdgeInsets.zero) 'margin': _insetSpec(margin),
    if (alignment != null) 'alignment': _alignmentName(alignment!),
    if (background != null) 'background': formatSkinColor(background!),
    if (radius > 0) 'radius': radius,
    if (borderColor != null) 'borderColor': formatSkinColor(borderColor!),
    if (borderWidth != 1) 'borderWidth': borderWidth,
    'child': ?child?._encode(reference),
  };
}

final class LuaPluginPageScroll extends LuaPluginPageNode {
  const LuaPluginPageScroll._(super.flex, this.child);

  final LuaPluginPageNode child;

  @override
  Map<String, Object?>? _encode(String? Function(String) reference) {
    final contents = child._encode(reference);
    return contents == null
        ? null
        : {'type': 'scroll', if (flex > 0) 'flex': flex, 'child': contents};
  }
}

T _enumValue<T extends Enum>(List<T> values, Object? value) {
  for (final item in values) {
    if (item.name == value) return item;
  }
  throw const FormatException('Invalid plugin page layout option');
}

double? _number(Object? value, double maximum) {
  if (value == null) return null;
  if (value is! num || !value.isFinite) {
    throw const FormatException('Invalid plugin page layout number');
  }
  return value.toDouble().clamp(0.0, maximum);
}

Color? _color(Object? value) {
  if (value == null) return null;
  if (value is String && value.length <= 16 || value is num && value.isFinite) {
    final color = parseSkinColor(value);
    if (color != null) return color;
  }
  throw const FormatException('Invalid plugin page layout color');
}

EdgeInsets _insets(Object? value) {
  if (value is! Map) return EdgeInsets.all(_number(value, 96) ?? 0);
  final horizontal = _number(value['horizontal'], 96) ?? 0;
  final vertical = _number(value['vertical'], 96) ?? 0;
  return EdgeInsets.fromLTRB(
    _number(value['left'], 96) ?? horizontal,
    _number(value['top'], 96) ?? vertical,
    _number(value['right'], 96) ?? horizontal,
    _number(value['bottom'], 96) ?? vertical,
  );
}

Object _insetSpec(EdgeInsets insets) => insets == EdgeInsets.all(insets.left)
    ? insets.left
    : {
        'left': insets.left,
        'top': insets.top,
        'right': insets.right,
        'bottom': insets.bottom,
      };

const _alignments = {
  'topLeft': Alignment.topLeft,
  'topCenter': Alignment.topCenter,
  'topRight': Alignment.topRight,
  'centerLeft': Alignment.centerLeft,
  'center': Alignment.center,
  'centerRight': Alignment.centerRight,
  'bottomLeft': Alignment.bottomLeft,
  'bottomCenter': Alignment.bottomCenter,
  'bottomRight': Alignment.bottomRight,
};

Alignment? _alignment(Object? name) {
  if (name == null) return null;
  return _alignments[name] ??
      (throw const FormatException('Invalid plugin page layout alignment'));
}

String _alignmentName(Alignment value) =>
    _alignments.entries.firstWhere((entry) => entry.value == value).key;
