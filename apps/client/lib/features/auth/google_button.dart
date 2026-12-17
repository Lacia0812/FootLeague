import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';

bool get googleButtonSupported => defaultTargetPlatform == TargetPlatform.android;

/// Android: our own button opens the system account picker (Credential Manager). The app never sees the Google password.
class GoogleButton extends StatefulWidget {
  const GoogleButton({super.key, required this.clientId, required this.busy, required this.onCredential, required this.onError});
  final String clientId; final bool busy; final ValueChanged<String> onCredential; final ValueChanged<String> onError;
  @override
  State<GoogleButton> createState() => _GoogleButtonState();
}

class _GoogleButtonState extends State<GoogleButton> {
  bool _asking = false;
  Future<void> _ask() async {
    setState(() => _asking = true);
    try {
      final google = GoogleSignInPlatform.instance;
      await google.init(InitParameters(serverClientId: widget.clientId));
      final token = (await google.authenticate(const AuthenticateParameters())).authenticationTokens.idToken;
      if (!mounted) return;
      if (token == null) { widget.onError('Google chưa trả về thông tin đăng nhập. Vui lòng thử lại.'); } else { widget.onCredential(token); }
    } on GoogleSignInException catch (e) {
      // Closing the account picker is a choice, not an error.
      if (mounted && e.code != GoogleSignInExceptionCode.canceled) {
        widget.onError(const {GoogleSignInExceptionCode.clientConfigurationError, GoogleSignInExceptionCode.providerConfigurationError}.contains(e.code)
          ? 'Điện thoại này chưa dùng được đăng nhập Google. Hãy cập nhật Dịch vụ Google Play hoặc đăng nhập bằng email.'
          : 'Chưa đăng nhập được bằng Google. Kiểm tra mạng và tài khoản Google trên máy rồi thử lại.');
      }
    } catch (_) {
      if (mounted) widget.onError('Chưa đăng nhập được bằng Google. Vui lòng thử lại.');
    } finally { if (mounted) setState(() => _asking = false); }
  }
  @override
  Widget build(BuildContext context) => OutlinedButton(
    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54), foregroundColor: Theme.of(context).colorScheme.onSurface),
    onPressed: widget.busy || _asking ? null : _ask,
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Image.asset('assets/brand/google-g.png', width: 20, height: 20, excludeFromSemantics: true), const SizedBox(width: 12),
      const Flexible(child: Text('Tiếp tục với Google')),
    ]),
  );
}
