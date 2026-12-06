import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../plugins/plugin_manager.dart';

abstract final class PluginCanvasFonts {
  static final _pages = Expando<Future<Map<String, String>>>();
  static final _registered = <String, Future<void>>{};
  static int _bytes = 0;

  static Future<Map<String, String>> load(
    PluginManager manager,
    InstalledPlugin plugin,
  ) {
    if (plugin.manifest.fonts.isEmpty) return Future.value(const {});
    return _pages[plugin] ??= _load(manager, plugin);
  }

  static Future<Map<String, String>> _load(
    PluginManager manager,
    InstalledPlugin plugin,
  ) async {
    try {
      final files = await manager.readPageFonts(plugin);
      final families = <String, String>{};
      for (final entry in files.entries) {
        final bytes = entry.value;
        final family =
            'LazerPlugin_${plugin.manifest.id}_${sha256.convert(bytes)}';
        var ready = _registered[family];
        if (ready == null) {
          // Flutter keeps loaded faces for the engine's lifetime. Further
          // aliases fall through to the next family once the budget is full.
          if (_registered.length >= 256 ||
              _bytes + bytes.length > 64 * 1024 * 1024) {
            continue;
          }
          _bytes += bytes.length;
          final loader = FontLoader(family)
            ..addFont(Future.value(ByteData.sublistView(bytes)));
          ready = _registered[family] = loader.load().catchError((
            Object error,
          ) {
            _registered.remove(family);
            _bytes -= bytes.length;
            throw error;
          });
        }
        await ready;
        families[entry.key] = family;
      }
      return Map.unmodifiable(families);
    } catch (_) {
      _pages[plugin] = null;
      rethrow;
    }
  }
}
