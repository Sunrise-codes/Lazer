import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../plugins/plugin_page_navigation.dart' show PluginPageAddress;
import '../state/app_state.dart';
import '../widgets/media_shortcut_listener.dart';
import 'plugin_settings.dart';

class PluginStartupHome extends StatefulWidget {
  const PluginStartupHome({
    super.key,
    required this.state,
    required this.page,
    required this.onOpenNowPlaying,
    required this.fallback,
  });

  final AppState state;
  final PluginPageAddress page;
  final VoidCallback onOpenNowPlaying;
  final Widget fallback;

  @override
  PluginStartupHomeState createState() => PluginStartupHomeState();
}

class PluginStartupHomeState extends State<PluginStartupHome> {
  late final Future<void> _restore = widget.state.pluginManager.restore();
  bool _useBuiltInHome = false;

  PluginPageAddress? get visiblePage {
    if (_useBuiltInHome) return null;
    final page = widget.page;
    return widget.state.pluginManager.pluginPages.any(
          (item) => item.pluginId == page.pluginId && item.id == page.pageId,
        )
        ? page
        : null;
  }

  void _returnHome() => setState(() => _useBuiltInHome = true);

  @override
  Widget build(BuildContext context) {
    if (_useBuiltInHome) return widget.fallback;
    return FutureBuilder<void>(
      future: _restore,
      builder: (context, restore) => ListenableBuilder(
        listenable: widget.state.pluginManager,
        builder: (context, _) {
          final available = visiblePage != null;
          if (!available && restore.connectionState == ConnectionState.done) {
            return widget.fallback;
          }
          return PopScope<void>(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _returnHome();
            },
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): _returnHome,
                const SingleActivator(LogicalKeyboardKey.goBack): _returnHome,
              },
              child: Focus(
                autofocus: true,
                child: available
                    ? MediaShortcutListener(
                        state: widget.state,
                        onOpenNowPlaying: widget.onOpenNowPlaying,
                        child: LuaPluginPageView(
                          state: widget.state,
                          pluginId: widget.page.pluginId,
                          pageId: widget.page.pageId,
                        ),
                      )
                    : const Scaffold(
                        body: Center(child: CircularProgressIndicator()),
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}
