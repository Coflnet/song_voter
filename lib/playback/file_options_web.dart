import 'package:file_picker/file_picker.dart';
import 'package:file_picker_web/file_picker_web.dart';
import 'package:web/web.dart' as web;

// Guests don't need the audio engine. Start fetching it when a host first
// opens the picker, without losing the browser's user activation.
WebOptions get audioOptions {
  if (web.document.getElementById('soloud') == null) {
    final script = web.HTMLScriptElement()
      ..id = 'soloud'
      ..src = '/assets/packages/flutter_soloud/web/init_soloud.js';
    script.onError.first.then((_) => script.remove());
    web.document.head!.appendChild(script);
  }
  // 13.x still preloads every selected file unless explicitly opted out.
  // ignore: deprecated_member_use
  return const FilePickerWebOptions(withData: false);
}

void releaseFile(PlatformFile file) =>
    web.URL.revokeObjectURL(file.uri.toString());
