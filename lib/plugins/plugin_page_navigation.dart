import 'dart:async';

import 'plugin_manifest.dart';
import 'plugin_webview.dart';

/// Built-in routes Lua can request in the main application window.
enum PluginBuiltinPage {
  oobe('oobe'),
  settings('settings'),
  plugins('plugins'),
  nowPlaying('now_playing');

  const PluginBuiltinPage(this.id);
  final String id;

  static PluginBuiltinPage? tryFromId(Object? id) =>
      values.where((page) => page.id == id).firstOrNull;

  static PluginBuiltinPage fromId(Object? id) =>
      tryFromId(id) ?? (throw const FormatException('Unknown built-in page'));
}

final class PluginPageAddress {
  const PluginPageAddress(this.pluginId, this.pageId);

  final String pluginId;
  final String pageId;

  String get routeName => '/plugins/$pluginId/pages/$pageId';

  @override
  bool operator ==(Object other) =>
      other is PluginPageAddress &&
      other.pluginId == pluginId &&
      other.pageId == pageId;

  @override
  int get hashCode => Object.hash(pluginId, pageId);
}

/// Owned by the mounted shell. A request completes when navigation is accepted.
abstract interface class PluginPageNavigation {
  FutureOr<bool> push(PluginBuiltinPage page);

  FutureOr<bool> pushOwned(PluginPageAddress address);

  FutureOr<bool> openWebView(String pluginId, PluginWebViewRequest request);

  FutureOr<bool> pop({String? pluginId});
}

Future<bool> dispatchPluginPageNavigation(
  PluginPageNavigation? navigation,
  PluginManifest caller,
  String operation, {
  Object? id,
}) async {
  if (!caller.navigation) {
    throw const FormatException('Navigation permission required');
  }
  switch (operation) {
    case 'page_push':
      if (id is! String || id.isEmpty) {
        throw const FormatException('Expected a page ID');
      }
      final builtin = PluginBuiltinPage.tryFromId(id);
      if (builtin != null) return await navigation?.push(builtin) ?? false;
      final pageId = id.startsWith('self:') ? id.substring(5) : id;
      return await navigation?.pushOwned(
            PluginPageAddress(caller.id, pageId),
          ) ??
          false;
    case 'webview_open':
      if (id is! PluginWebViewRequest || !caller.permits(id.url)) {
        throw const FormatException('Invalid WebView request');
      }
      return await navigation?.openWebView(caller.id, id) ?? false;
    case 'page_pop':
      return await navigation?.pop(pluginId: caller.id) ?? false;
    default:
      throw const FormatException('Unknown page navigation operation');
  }
}
