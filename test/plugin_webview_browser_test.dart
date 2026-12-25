@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;
import 'package:webview_core/webview_core.dart';

void main() {
  testWidgets('plugin iframe stays sandboxed when JavaScript changes', (
    tester,
  ) async {
    final document = web.document;
    final create = document['createElement'] as JSFunction;
    web.HTMLIFrameElement? frame;
    final observe = ((JSObject self, JSString tag, [JSAny? options]) {
      final element = options == null
          ? create.callAsFunction(self, tag)
          : create.callAsFunction(self, tag, options);
      if (tag.toDart == 'iframe') frame = element as web.HTMLIFrameElement;
      return element;
    }).toJSCaptureThis;
    document.setProperty('createElement'.toJS, observe);
    addTearDown(() => document.delete('createElement'.toJS));

    final controller = WebViewController(isolatedCookies: const {});
    addTearDown(controller.dispose);
    await controller.setJavaScriptEnabled(false);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: WebViewWidget(controller: controller),
      ),
    );
    await tester.pump();
    expect(frame, isNotNull);
    expect(frame!.getAttribute('sandbox'), 'allow-forms');
    expect(frame!.hasAttribute('credentialless'), isTrue);
    expect(frame!.getAttribute('referrerpolicy'), 'no-referrer');
    await controller.setJavaScriptEnabled(true);
    expect(frame!.getAttribute('sandbox'), 'allow-scripts allow-forms');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
