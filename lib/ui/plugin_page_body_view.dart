import 'package:flutter/widgets.dart';

import '../plugins/plugin_page_body.dart';

class PluginPageBodyView extends StatelessWidget {
  const PluginPageBodyView({
    super.key,
    required this.node,
    required this.buildElement,
  });

  final LuaPluginPageNode node;
  final Widget Function(String id) buildElement;

  Widget _child(LuaPluginPageNode child) =>
      PluginPageBodyView(node: child, buildElement: buildElement);

  @override
  Widget build(BuildContext context) {
    final node = this.node;
    switch (node) {
      case LuaPluginPageRef():
        return KeyedSubtree(
          key: ValueKey(node.id),
          child: buildElement(node.id),
        );
      case LuaPluginPageBox():
        return Container(
          width: node.width,
          height: node.height,
          padding: node.padding,
          margin: node.margin,
          alignment: node.alignment,
          decoration: BoxDecoration(
            color: node.background,
            borderRadius: BorderRadius.circular(node.radius),
            border: node.borderColor != null && node.borderWidth > 0
                ? Border.all(color: node.borderColor!, width: node.borderWidth)
                : null,
          ),
          clipBehavior: node.radius > 0 ? Clip.antiAlias : Clip.none,
          child: node.child == null ? null : _child(node.child!),
        );
      case LuaPluginPageScroll():
        final child = _child(node.child);
        return LayoutBuilder(
          builder: (context, constraints) => constraints.hasBoundedHeight
              ? SingleChildScrollView(primary: false, child: child)
              : child,
        );
      case LuaPluginPageGroup():
        return switch (node.kind) {
          LuaPluginPageGroupType.row => LayoutBuilder(
            builder: (context, constraints) => _row(
              node,
              constraints.hasBoundedWidth
                  ? constraints.maxWidth
                  : MediaQuery.sizeOf(context).width,
              constraints.hasBoundedHeight,
            ),
          ),
          LuaPluginPageGroupType.column => LayoutBuilder(
            builder: (_, constraints) => _column(node, constraints),
          ),
          LuaPluginPageGroupType.wrap => Wrap(
            alignment: WrapAlignment.values.byName(node.mainAxis.name),
            crossAxisAlignment: WrapCrossAlignment.values.byName(
              node.crossAxis.name,
            ),
            spacing: node.gap,
            runSpacing: node.runGap,
            children: [for (final child in node.children) _child(child)],
          ),
          LuaPluginPageGroupType.stack =>
            node.children.isEmpty
                ? const SizedBox.shrink()
                : Stack(
                    alignment: node.alignment,
                    children: [
                      for (final child in node.children) _child(child),
                    ],
                  ),
        };
    }
  }

  Widget _row(
    LuaPluginPageGroup group,
    double viewportWidth,
    bool boundedHeight,
  ) {
    if (group.children.isEmpty) return const SizedBox.shrink();
    var fixedWidth = group.gap * (group.children.length - 1);
    var unsized = 0;
    for (final child in group.children) {
      if (child is LuaPluginPageBox && child.flex == 0 && child.width != null) {
        fixedWidth += child.width! + child.margin.horizontal;
      } else {
        unsized++;
      }
    }
    final scrolls =
        fixedWidth > viewportWidth ||
        (fixedWidth == viewportWidth && unsized > 0);
    final width = scrolls
        ? fixedWidth + (unsized > 0 ? viewportWidth : 0)
        : viewportWidth;
    final naturalWidthLimit = unsized == 0
        ? 0.0
        : (width - fixedWidth) / unsized;
    final content = SizedBox(
      width: width,
      child: Row(
        mainAxisAlignment: group.mainAxis,
        crossAxisAlignment: _crossAxis(group, boundedHeight),
        spacing: group.gap,
        children: [
          for (final child in group.children)
            if (child.flex > 0)
              Expanded(flex: child.flex, child: _child(child))
            else if (child is LuaPluginPageBox && child.width != null)
              _child(child)
            else
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: naturalWidthLimit),
                child: _child(child),
              ),
        ],
      ),
    );
    if (scrolls) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        primary: false,
        child: content,
      );
    }
    return content;
  }

  Widget _column(LuaPluginPageGroup group, BoxConstraints constraints) {
    final bounded = constraints.hasBoundedHeight;
    final content = Column(
      mainAxisSize: bounded ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: group.mainAxis,
      crossAxisAlignment: _crossAxis(group, constraints.hasBoundedWidth),
      spacing: group.gap,
      children: [
        for (final child in group.children)
          if (bounded && child.flex > 0)
            Expanded(flex: child.flex, child: _child(child))
          else
            _child(child),
      ],
    );
    if (bounded && group.children.every((child) => child.flex == 0)) {
      return SingleChildScrollView(
        primary: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.minHeight),
          child: content,
        ),
      );
    }
    return content;
  }

  CrossAxisAlignment _crossAxis(LuaPluginPageGroup group, bool bounded) =>
      !bounded && group.crossAxis == CrossAxisAlignment.stretch
      ? CrossAxisAlignment.start
      : group.crossAxis;
}
