import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'package:web/web.dart' as web;

const bool canSaveFiles = true;
const bool canPickFiles = true;

Future<bool> saveBytes(String name, Uint8List bytes, String mime) async {
  final blob = web.Blob(<JSAny>[bytes.toJS].toJS, web.BlobPropertyBag(type: mime));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = name;
  web.document.body!.append(anchor);
  anchor.click();
  anchor.remove();
  web.URL.revokeObjectURL(url);
  return true;
}

Future<({String name, String text})?> pickTextFile() {
  final done = Completer<({String name, String text})?>();
  final input = web.document.createElement('input') as web.HTMLInputElement
    ..type = 'file'
    ..accept = '.csv,.txt,text/csv,text/plain';
  input.onchange = ((web.Event _) {
    final file = input.files?.item(0);
    if (file == null) { if (!done.isCompleted) done.complete(null); return; }
    file.text().toDart.then((text) { if (!done.isCompleted) done.complete((name: file.name, text: text.toDart)); },
        onError: (Object _) { if (!done.isCompleted) done.complete(null); });
  }).toJS;
  input.addEventListener('cancel', ((web.Event _) { if (!done.isCompleted) done.complete(null); }).toJS);
  input.click();
  return done.future;
}
