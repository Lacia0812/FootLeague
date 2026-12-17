import 'dart:async';
import 'dart:js_interop';
import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

bool get googleButtonSupported => true;

@JS('google.accounts.id.initialize')
external void _initialize(_Config config);
@JS('google.accounts.id.renderButton')
external void _renderButton(web.HTMLElement parent, _ButtonStyle style);

extension type _Config._(JSObject _) implements JSObject {
  // ignore: non_constant_identifier_names
  external factory _Config({String client_id, JSFunction callback, String ux_mode, bool auto_select, String context});
}
extension type _ButtonStyle._(JSObject _) implements JSObject {
  // ignore: non_constant_identifier_names
  external factory _ButtonStyle({String type, String theme, String size, String text, String shape, String logo_alignment, int width, String locale});
}
extension type _Response._(JSObject _) implements JSObject { external String get credential; }

/// Google's script is loaded only when a sign-in form is on screen, never on the public pages.
class _Gsi {
  static Future<void>? _loading;
  static String? _clientId;
  /// The button on screen; Google keeps one callback for the whole page.
  static ValueChanged<String>? onCredential;
  static Future<void> ready(String clientId) async {
    await (_loading ??= _load());
    if (_clientId == clientId) return;
    _initialize(_Config(client_id: clientId, callback: ((_Response r) => onCredential?.call(r.credential)).toJS, ux_mode: 'popup', auto_select: false, context: 'signin'));
    _clientId = clientId;
  }
  static Future<void> _load() {
    final done = Completer<void>();
    final script = web.HTMLScriptElement()..src = 'https://accounts.google.com/gsi/client?hl=vi'..async = true;
    script.onload = ((web.Event _) { if (!done.isCompleted) done.complete(); }).toJS;
    script.onerror = ((web.Event _) { _loading = null; script.remove(); if (!done.isCompleted) done.completeError(StateError('gsi')); }).toJS;
    web.document.head!.append(script);
    return done.future.timeout(const Duration(seconds: 15));
  }
}

/// Web: Google draws this button itself (required for its ID token flow); it opens Google's own window, so the page never sees the password.
class GoogleButton extends StatefulWidget {
  const GoogleButton({super.key, required this.clientId, required this.busy, required this.onCredential, required this.onError});
  final String clientId; final bool busy; final ValueChanged<String> onCredential; final ValueChanged<String> onError;
  @override
  State<GoogleButton> createState() => _GoogleButtonState();
}

class _GoogleButtonState extends State<GoogleButton> {
  late final Future<void> _ready = _Gsi.ready(widget.clientId);
  void _handle(String credential) { if (mounted && !widget.busy) widget.onCredential(credential); }
  @override
  void initState() { super.initState(); _Gsi.onCredential = _handle; }
  @override
  void dispose() { if (_Gsi.onCredential == _handle) _Gsi.onCredential = null; super.dispose(); }
  @override
  Widget build(BuildContext context) {
    return FutureBuilder(future: _ready, builder: (context, s) {
      if (s.hasError) return Text('Không tải được nút đăng nhập Google. Bạn vẫn đăng nhập được bằng email.', textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant));
      if (s.connectionState != ConnectionState.done) return const SizedBox(height: 44);
      return LayoutBuilder(builder: (context, box) {
        final width = box.maxWidth.clamp(200, 400).floor();
        return Center(child: SizedBox(width: width.toDouble(), height: 44, child: HtmlElementView.fromTagName(key: ValueKey(width), tagName: 'div', onElementCreated: (element) {
          final host = element as web.HTMLElement;
          host.style.colorScheme = 'light'; // the Google frame is light-only: without this a dark page paints a white box around it
          _renderButton(host, _ButtonStyle(type: 'standard', theme: 'outline', size: 'large', text: 'continue_with', shape: 'pill', logo_alignment: 'center', width: width, locale: 'vi'));
        })));
      });
    });
  }
}
