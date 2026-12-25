import 'package:flutter/foundation.dart' show kIsWeb;

import 'plugin_manifest.dart';

/// Data-only request. Ownership and the allowed origins come from the caller.
final class PluginWebViewRequest {
  PluginWebViewRequest._(
    this.url,
    this.title,
    this.javaScript,
    this.userAgent,
    this.cookies,
  );

  final Uri url;
  final String? title;
  final bool javaScript;
  final String? userAgent;
  final Map<String, String> cookies;

  static final _cookieName = RegExp(r"^[!#$%&'*+\-.^_`|~0-9a-zA-Z]+$");
  static final _cookieValue = RegExp(
    r'^[\x21\x23-\x2b\x2d-\x3a\x3c-\x5b\x5d-\x7e]*$',
  );
  static final _control = RegExp(r'[\x00-\x1f\x7f]');

  static Uri? permittedUrl(PluginManifest caller, String raw) {
    if (raw.length > 8192 || _control.hasMatch(raw) || raw.contains('\\')) {
      return null;
    }
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        !caller.permits(uri)) {
      return null;
    }
    return uri;
  }

  factory PluginWebViewRequest.parse(PluginManifest caller, Object? spec) {
    if (!caller.navigation) {
      throw const FormatException('Navigation permission required');
    }
    if (spec is! Map || spec['url'] is! String) {
      throw const FormatException('Expected a WebView URL');
    }
    final url = permittedUrl(caller, spec['url'] as String);
    if (url == null) throw const FormatException('Network permission denied');

    String? option(String key, int limit) {
      final value = spec[key];
      if (value == null) return null;
      if (value is! String ||
          value.trim().isEmpty ||
          value.length > limit ||
          _control.hasMatch(value)) {
        throw FormatException('Invalid WebView $key');
      }
      return value;
    }

    final title = option('title', 128);
    final userAgent = option('userAgent', 512);
    final javaScript = spec['javaScript'] ?? true;
    final raw = spec['cookies'] ?? const {};
    if (javaScript is! bool || raw is! Map || raw.length > 32) {
      throw const FormatException('Invalid WebView options');
    }
    if (kIsWeb && (raw.isNotEmpty || userAgent != null)) {
      throw const FormatException(
        'Browser frames cannot set cookies or User-Agent',
      );
    }
    final cookies = <String, String>{};
    var total = 0;
    for (final entry in raw.entries) {
      final name = entry.key;
      final value = entry.value;
      if (name is! String ||
          value is! String ||
          name.length + value.length > 4000 ||
          !_cookieName.hasMatch(name) ||
          !_cookieValue.hasMatch(value)) {
        throw const FormatException('Invalid WebView cookie');
      }
      total += name.length + value.length + 3;
      if (total > 8192) {
        throw const FormatException('WebView cookies too large');
      }
      cookies[name] = value;
    }
    return PluginWebViewRequest._(
      url,
      title,
      javaScript,
      userAgent,
      Map.unmodifiable(cookies),
    );
  }
}
