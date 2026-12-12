import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

// The isolated extension script acknowledges a handled command synchronously.
// This lets the host offer installation help even when there is no extension.
bool command(Map<String, dynamic> data) => !web.window.dispatchEvent(
  web.CustomEvent(
    'songvoter-command',
    web.CustomEventInit(detail: jsonEncode(data).toJS, cancelable: true),
  ),
);

void Function() listenToPlayer(void Function(Map<String, dynamic>) report) {
  final listener = ((web.CustomEvent event) {
    final data = jsonDecode((event.detail as JSString).toDart);
    if (data is Map<String, dynamic>) report(data);
  }).toJS;
  web.window.addEventListener('songvoter-report', listener);
  return () => web.window.removeEventListener('songvoter-report', listener);
}
