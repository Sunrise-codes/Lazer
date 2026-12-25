import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_core/webview_core.dart';

import '../l10n/app_localizations.dart';
import '../plugins/plugin_manifest.dart';
import '../plugins/plugin_webview.dart';

class PluginWebViewPage extends StatefulWidget {
  const PluginWebViewPage({
    super.key,
    required this.manifest,
    required this.request,
  });

  final PluginManifest manifest;
  final PluginWebViewRequest request;

  @override
  State<PluginWebViewPage> createState() => _PluginWebViewPageState();
}

class _PluginWebViewPageState extends State<PluginWebViewPage> {
  late WebViewController _controller;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  void _open() {
    final spec = widget.request;
    final controller = _controller = WebViewController(
      isolatedCookies: spec.cookies,
    );
    // Configure the view before mount so its first request uses these settings.
    unawaited(controller.setJavaScriptEnabled(spec.javaScript));
    unawaited(controller.setUserAgent(spec.userAgent));
    bool allowed(String url) =>
        PluginWebViewRequest.permittedUrl(widget.manifest, url)?.origin ==
        spec.url.origin;

    void fail() {
      if (!mounted || controller != _controller || _failed) return;
      setState(() => _failed = true);
      unawaited(controller.dispose());
    }

    unawaited(
      controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (navigation) => allowed(navigation.url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          // Some platforms do not ask the delegate before redirects or form posts.
          onPageStarted: (url) {
            if (url != 'about:blank' && !allowed(url)) fail();
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame != false) fail();
          },
        ),
      ),
    );
    unawaited(controller.loadRequest(spec.url));
  }

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spec = widget.request;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  spec.title ?? widget.manifest.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${widget.manifest.id} · ${spec.url.origin}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            actions: [
              if (!_failed)
                IconButton(
                  tooltip: context.tr('刷新'),
                  icon: const Icon(Icons.refresh),
                  onPressed: _controller.reload,
                ),
            ],
          ),
          body: SafeArea(
            child: _failed
                ? Center(
                    child: TextButton.icon(
                      icon: const Icon(Icons.refresh),
                      label: const TrText('重试'),
                      onPressed: () {
                        setState(() {
                          _failed = false;
                          _open();
                        });
                      },
                    ),
                  )
                : WebViewWidget(controller: _controller),
          ),
        ),
      ),
    );
  }
}
