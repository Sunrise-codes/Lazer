import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../animation/view_transitions.dart';
import '../player/now_playing_route.dart';
import '../plugins/plugin_manager.dart';
import '../plugins/plugin_page_navigation.dart';
import '../plugins/plugin_runtime.dart';
import '../plugins/plugin_webview.dart';
import '../state/app_state.dart';
import '../ui/oobe_page.dart';
import '../ui/plugin_manager_page.dart';
import '../ui/plugin_settings.dart';
import '../ui/plugin_webview_page.dart';
import '../ui/settings_page.dart';
import '../widgets/settings_detail.dart';

/// Routes exposed by the main window to installed plugins and its Lua console.
class PluginPageRoutes extends NavigatorObserver
    implements PluginPageNavigation {
  PluginPageRoutes(
    this.state, {
    required this.showingWelcomeAtRoot,
    this.pluginPageAtRoot,
  });

  final AppState state;
  final bool Function() showingWelcomeAtRoot;
  final PluginPageAddress? Function()? pluginPageAtRoot;
  final _opened = <Route<void>, PluginBuiltinPage>{};
  Route<dynamic>? _top;

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    _top = topRoute;
  }

  @override
  bool push(PluginBuiltinPage page) {
    final nav = navigator;
    final top = _top;
    if (nav == null || top is! PageRoute || !top.isCurrent) return false;
    if (_opened[top] == page ||
        (top.isFirst &&
            page == PluginBuiltinPage.oobe &&
            showingWelcomeAtRoot())) {
      return true;
    }
    final PageRoute<void> route;
    switch (page) {
      case PluginBuiltinPage.oobe:
        route = ApplePageRoute<void>(
          settings: const RouteSettings(name: '/oobe'),
          builder: (context) => OobePage(
            initialThemeMode: state.themeMode,
            onThemeModeChanged: state.setThemeMode,
            onFinished: () {
              final ownRoute = ModalRoute.of(context);
              if (ownRoute?.isCurrent == true) nav.pop();
            },
          ),
        );
      case PluginBuiltinPage.settings:
        route = ApplePageRoute<void>(
          settings: const RouteSettings(name: '/settings'),
          builder: (context) => SettingsDetailScaffold(
            title: '设置',
            child: AppSettingsPage(
              state: state,
              categorized: true,
              topInset: SettingsDetailScaffold.topInsetOf(context),
            ),
          ),
        );
      case PluginBuiltinPage.plugins:
        route = ApplePageRoute<void>(
          settings: const RouteSettings(name: '/plugins'),
          builder: (_) => PluginManagerPage(state: state),
        );
      case PluginBuiltinPage.nowPlaying:
        route = NowPlayingRoute(state: state);
    }
    _opened[route] = page;
    // Lua receives the result of opening the page while the route is visible.
    unawaited(nav.push<void>(route).then<void>((_) => _opened.remove(route)));
    return true;
  }

  @override
  bool pushOwned(PluginPageAddress address) {
    final nav = navigator;
    final top = _top;
    if (nav == null || top is! PageRoute || !top.isCurrent) return false;
    final owner = state.pluginManager.plugins
        .where((plugin) => plugin.manifest.id == address.pluginId)
        .firstOrNull;
    if (owner == null || !owner.enabled || owner.runtime == null) return false;
    final page = owner.pages
        .where((page) => page.id == address.pageId)
        .firstOrNull;
    if (page == null) return false;
    if (top.isFirst && pluginPageAtRoot?.call() == address) return true;
    if (top.settings.arguments == address &&
        (top is! _PluginPageRoute || top.isRegistered)) {
      return true;
    }
    unawaited(
      nav.push<void>(
        _PluginPageRoute(state, owner, address, canvas: page.canvas),
      ),
    );
    return true;
  }

  @override
  bool openWebView(String pluginId, PluginWebViewRequest request) {
    final nav = navigator;
    final top = _top;
    if (nav == null || top is! PageRoute || !top.isCurrent) return false;
    final owner = state.pluginManager.plugins
        .where((plugin) => plugin.manifest.id == pluginId)
        .firstOrNull;
    if (owner == null ||
        !owner.enabled ||
        owner.runtime == null ||
        !owner.networkGranted ||
        !owner.manifest.navigation ||
        !owner.manifest.permits(request.url)) {
      return false;
    }
    unawaited(nav.push<void>(_PluginPageRoute.webView(state, owner, request)));
    return true;
  }

  @override
  Future<bool> pop({String? pluginId}) async {
    final nav = navigator;
    final top = _top;
    if (nav == null ||
        top is! PageRoute ||
        !top.isCurrent ||
        top.isFirst ||
        top.popDisposition != RoutePopDisposition.pop) {
      return false;
    }
    if (top is _PluginPageRoute) {
      if (top.owner.manifest.id != pluginId || !top.isRegistered) {
        return false;
      }
    } else if (!_opened.containsKey(top)) {
      return false;
    }
    if (top.subtreeContext == null) {
      nav.pop();
      return true;
    }
    return nav.maybePop();
  }
}

class _PluginPageRoute extends ApplePageRoute<void> {
  _PluginPageRoute(
    AppState state,
    this.owner,
    PluginPageAddress address, {
    required bool canvas,
  }) : pageId = address.pageId,
       manager = state.pluginManager,
       runtime = owner.runtime!,
       super(
         settings: RouteSettings(name: address.routeName, arguments: address),
         fullscreenDialog: canvas,
         builder: (context) {
           void back() {
             if (ModalRoute.isCurrentOf(context) == true) {
               unawaited(Navigator.of(context).maybePop());
             }
           }

           return Listener(
             onPointerDown: (event) {
               if (event.buttons == kBackMouseButton) back();
             },
             child: CallbackShortcuts(
               bindings: {
                 const SingleActivator(LogicalKeyboardKey.escape): back,
                 const SingleActivator(LogicalKeyboardKey.goBack): back,
                 const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
                     back,
               },
               child: Focus(
                 autofocus: true,
                 child: LuaPluginPageView(
                   state: state,
                   pluginId: address.pluginId,
                   pageId: address.pageId,
                 ),
               ),
             ),
           );
         },
       );

  _PluginPageRoute.webView(
    AppState state,
    this.owner,
    PluginWebViewRequest request,
  ) : manager = state.pluginManager,
      runtime = owner.runtime!,
      pageId = null,
      super(
        // Keep the URL and cookies out of route names and diagnostics.
        settings: RouteSettings(name: '/plugins/${owner.manifest.id}/webview'),
        fullscreenDialog: true,
        builder: (_) =>
            PluginWebViewPage(manifest: owner.manifest, request: request),
      );

  final PluginManager manager;
  final InstalledPlugin owner;
  final PluginRuntime runtime;
  final String? pageId;

  bool get isRegistered =>
      owner.enabled &&
      identical(owner.runtime, runtime) &&
      manager.plugins.contains(owner) &&
      (pageId == null
          ? owner.networkGranted && owner.manifest.navigation
          : owner.pages.any((page) => page.id == pageId));

  @override
  void install() {
    super.install();
    manager.addListener(_checkRegistration);
  }

  void _checkRegistration() {
    if (!isActive || isRegistered) return;
    scheduleMicrotask(() {
      if (isActive && !isRegistered) navigator!.removeRoute(this);
    });
  }

  @override
  void dispose() {
    manager.removeListener(_checkRegistration);
    super.dispose();
  }
}
