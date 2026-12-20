import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'auth_repository.dart';
import 'google_sign_in.dart';
import '../../shared/ui/ui.dart';
import 'action_link.dart' if (dart.library.js_interop) 'action_link_web.dart';

/// Sign-in, sign-up and the email flows around them, over an animated night match (P22.33).
class AuthPage extends ConsumerStatefulWidget {
  const AuthPage({super.key, this.action = false, this.register = false});
  final bool action, register;
  @override
  ConsumerState<AuthPage> createState() => _AuthPageState();
}

/// login · register · forgot (asks for a reset link) · resend (asks for a new verification link) · verify / reset (opened from an
/// email link) · sent ("check your inbox" after any of the requests above).
class _AuthPageState extends ConsumerState<AuthPage> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _token = TextEditingController();
  late String _mode = widget.register ? 'register' : 'login';
  /// Which request led to 'sent': its email can be asked for again from there.
  String _sentBy = 'register';
  String? _notice;
  bool _noticeIsError = false;
  bool _busy = false;
  bool _showPassword = false;
  final _emailFocus = FocusNode(), _passwordFocus = FocusNode();
  /// Mouse position (-1..1) and where the goalkeeper looks: at the email while it is typed, otherwise at the mouse.
  final _pointer = ValueNotifier(Offset.zero), _gaze = ValueNotifier(Offset.zero);
  /// Refused attempts: the goalkeeper shakes the head.
  int _misses = 0;
  void _look([Offset? mouse]) {
    if (mouse != null) _pointer.value = mouse;
    _gaze.value = _emailFocus.hasFocus ? Offset((_email.text.length / 13 - 1).clamp(-1, 1).toDouble(), 1) : Offset((_pointer.value.dx * 1.6 - .7).clamp(-1, 1).toDouble(), _pointer.value.dy.clamp(-1, 1).toDouble());
  }
  void _focusChanged() { if (!mounted) return; _look(); setState(() {}); }
  @override
  void initState() {
    super.initState();
    _email.addListener(_look); _emailFocus.addListener(_focusChanged); _passwordFocus.addListener(_focusChanged);
    if (ref.read(googleClientIdProvider).hasError) Future.microtask(() { if (mounted) ref.invalidate(googleClientIdProvider); });
    if (widget.action) {
      final link = consumeActionLink();
      _token.text = link['token'] ?? '';
      _mode = link['purpose'] == 'RESET' ? 'reset' : 'verify';
    }
  }
  @override
  void dispose() { _emailFocus.dispose(); _passwordFocus.dispose(); _pointer.dispose(); _gaze.dispose(); _email.dispose(); _password.dispose(); _name.dispose(); _token.dispose(); super.dispose(); }

  String get _title => switch (_mode) {
    'register' => 'Tạo tài khoản', 'forgot' => 'Quên mật khẩu', 'resend' => 'Gửi lại email xác thực', 'verify' => 'Xác thực email', 'reset' => 'Đặt lại mật khẩu', 'sent' => 'Kiểm tra hộp thư', _ => 'Đăng nhập',
  };
  String get _subtitle => switch (_mode) {
    'register' => 'Miễn phí. Bạn sẽ nhận email để xác thực tài khoản.',
    'forgot' => 'Nhập email của tài khoản để nhận liên kết đặt lại mật khẩu.',
    'resend' => 'Dành cho tài khoản mới chưa xác thực. Nhập email đã đăng ký.',
    'verify' => 'Bấm nút bên dưới để hoàn tất đăng ký.',
    'reset' => 'Chọn mật khẩu mới cho tài khoản của bạn.',
    _ => 'Chào mừng bạn trở lại!',
  };
  String get _action => switch (_mode) { 'register' => 'Đăng ký', 'forgot' => 'Gửi liên kết', 'resend' => 'Gửi lại email', 'reset' => 'Lưu mật khẩu mới', _ => _title };

  Future<void> _run(Future<void> Function() job) async {
    setState(() { _busy = true; _notice = null; });
    try { await job(); } on DioException catch (error) {
      if (mounted) {
        setState(() {
          final data = error.response?.data;
          _notice = _mode == 'login' && data is Map && data['code'] == 'UNAUTHENTICATED' ? 'Email hoặc mật khẩu chưa đúng, hoặc tài khoản chưa xác thực email.' : authErrorMessage(error);
          _noticeIsError = true; _misses++;
        });
      }
    } catch (_) {
      if (mounted) setState(() { _notice = 'Không thể lưu phiên an toàn. Vui lòng thử lại.'; _noticeIsError = true; });
    } finally { if (mounted) setState(() { _busy = false; }); }
  }
  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    final auth = ref.read(authRepositoryProvider);
    await _run(() async {
      if (_mode == 'login') {
        await auth.login(_email.text, _password.text);
        _password.clear();
        if (mounted) context.go('/dashboard');
        return;
      }
      final mode = _mode;
      final (path, body) = switch (mode) {
        'register' => ('register', {'email': _email.text, 'password': _password.text, 'displayName': _name.text}),
        'forgot' => ('forgot-password', {'email': _email.text}),
        'resend' => ('resend-verification', {'email': _email.text}),
        'reset' => ('reset-password', {'token': _token.text, 'password': _password.text}),
        _ => ('verify-email', {'token': _token.text}),
      };
      await auth.post('auth/$path', body);
      _password.clear();
      if (!mounted) return;
      setState(() {
        if (['reset', 'verify'].contains(mode)) {
          _token.clear(); _mode = 'login'; _noticeIsError = false;
          _notice = mode == 'reset' ? 'Thành công. Hãy đăng nhập bằng mật khẩu mới.' : 'Thành công. Bạn có thể đăng nhập.';
        } else { _sentBy = mode; _mode = 'sent'; }
      });
    });
  }
  Future<void> _google(String credential) async {
    if (_busy) return;
    await _run(() async {
      await ref.read(authRepositoryProvider).loginWithGoogle(credential);
      _password.clear();
      if (mounted) context.go('/dashboard');
    });
  }
  Future<void> _sendAgain() => _run(() async {
    await ref.read(authRepositoryProvider).post(_sentBy == 'forgot' ? 'auth/forgot-password' : 'auth/resend-verification', {'email': _email.text});
    if (mounted) setState(() { _notice = 'Đã gửi lại yêu cầu. Email có thể mất vài phút.'; _noticeIsError = false; });
  });
  void _switch(String mode) => setState(() { _mode = mode; _notice = null; _password.clear(); _showPassword = false; });

  Widget _noticeBox(ColorScheme c) {
    final ink = _noticeIsError ? c.onErrorContainer : c.onSurface;
    return Padding(padding: const EdgeInsets.only(bottom: Space.lg), child: Semantics(liveRegion: true, child: Container(
      padding: const EdgeInsets.all(Space.md), decoration: BoxDecoration(color: _noticeIsError ? c.errorContainer : AppColors.success.withValues(alpha: .14), borderRadius: BorderRadius.circular(Radii.field)),
      child: Row(children: [Icon(_noticeIsError ? Icons.error_outline : Icons.check_circle_outline, color: ink), const SizedBox(width: Space.sm), Expanded(child: Text(_notice!, style: TextStyle(color: ink)))]))));
  }
  /// "Question? Action" line under the form; wraps instead of overflowing with large text.
  Widget _link(String question, String label, String mode) {
    final c = Theme.of(context).colorScheme;
    return Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(question, style: TextStyle(color: c.onSurfaceVariant)),
      TextButton(style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)), onPressed: _busy ? null : () => _switch(mode), child: Text(label)),
    ]);
  }
  Widget _back() => Center(child: TextButton.icon(onPressed: _busy ? null : () => _switch('login'), icon: const Icon(Icons.arrow_back, size: 20), label: const Text('Quay lại đăng nhập')));

  /// Keys carry the mode: switching screens drops old error texts but keeps the typed email (it lives in the controller).
  Widget _emailField() => Padding(padding: const EdgeInsets.only(bottom: Space.md), child: TextFormField(
    key: ValueKey('email-$_mode'), focusNode: _emailFocus, controller: _email, keyboardType: TextInputType.emailAddress, autocorrect: false, autofillHints: const [AutofillHints.email],
    textInputAction: ['login', 'register'].contains(_mode) ? TextInputAction.next : TextInputAction.done,
    onFieldSubmitted: ['login', 'register'].contains(_mode) ? null : (_) => _submit(),
    decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.mail_outline)), validator: (v) => v != null && v.length <= 254 && (v.contains('@') || _mode == 'login' && RegExp(r'^\s*[A-Za-z0-9][A-Za-z0-9._-]{2,63}\s*$').hasMatch(v)) ? null : 'Nhập email hợp lệ'));
  Widget _passwordField() => TextFormField(key: ValueKey('password-$_mode'), focusNode: _passwordFocus, controller: _password, obscureText: !_showPassword, enableSuggestions: false, autocorrect: false,
    autofillHints: [_mode == 'login' ? AutofillHints.password : AutofillHints.newPassword],
    decoration: InputDecoration(labelText: 'Mật khẩu', prefixIcon: const Icon(Icons.lock_outline), helperText: _mode == 'login' ? null : 'Từ 12 đến 128 ký tự',
      suffixIcon: IconButton(tooltip: _showPassword ? 'Ẩn mật khẩu' : 'Hiện mật khẩu', onPressed: () => setState(() => _showPassword = !_showPassword), icon: Icon(_showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined))),
    validator: (v) {
      final n = v?.runes.length ?? 0;
      if (_mode == 'login') return n == 0 ? 'Nhập mật khẩu' : null;
      return n < 12 || n > 128 ? 'Nhập từ 12 đến 128 ký tự; giữ nguyên khoảng trắng' : null;
    }, onFieldSubmitted: (_) => _submit());

  Widget _sent(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Center(child: Container(width: 76, height: 76, decoration: BoxDecoration(color: c.primaryContainer, shape: BoxShape.circle), child: Icon(Icons.mark_email_unread_outlined, size: 38, color: c.primary))),
      const SizedBox(height: Space.lg),
      Semantics(header: true, child: Text(_title, textAlign: TextAlign.center, style: t.headlineMedium)),
      const SizedBox(height: Space.sm),
      // Never says whether the address has an account: the server answers the same either way.
      Text.rich(TextSpan(children: [const TextSpan(text: 'Nếu thông tin hợp lệ, email sẽ được gửi tới '), TextSpan(text: _email.text, style: TextStyle(fontWeight: FontWeight.w700, color: c.onSurface)),
        TextSpan(text: _sentBy == 'forgot' ? '. Mở liên kết trong thư để đặt lại mật khẩu. Không thấy thư thì xem cả mục Thư rác.' : '. Mở liên kết trong thư để xác thực tài khoản. Không thấy thư thì xem cả mục Thư rác.')]),
        textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
      const SizedBox(height: Space.xl),
      if (_notice != null) _noticeBox(c),
      FilledButton(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)), onPressed: _busy ? null : () => _switch('login'), child: const Text('Về trang đăng nhập')),
      const SizedBox(height: Space.sm),
      Center(child: TextButton(onPressed: _busy ? null : _sendAgain, child: Text(_busy ? 'Đang gửi…' : 'Chưa nhận được? Gửi lại'))),
    ]);
  }

  Widget _formBody(BuildContext context) {
    if (_mode == 'sent') return _sent(context);
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final fromLink = ['verify', 'reset'].contains(_mode); final noToken = fromLink && _token.text.isEmpty;
    return Form(key: _form, child: AutofillGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FadeSlideIn(key: ValueKey('title-$_mode'), offset: 10, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text(_title, style: t.headlineMedium)),
        const SizedBox(height: Space.xs),
        Text(_subtitle, style: t.bodyLarge?.copyWith(color: c.onSurfaceVariant)),
      ])),
      const SizedBox(height: Space.xl),
      if (_notice != null) _noticeBox(c),
      if (_mode == 'register') Padding(padding: const EdgeInsets.only(bottom: Space.md), child: TextFormField(controller: _name, textInputAction: TextInputAction.next, autofillHints: const [AutofillHints.name],
        decoration: const InputDecoration(labelText: 'Tên hiển thị', prefixIcon: Icon(Icons.person_outline)), validator: (v) => (v?.runes.length ?? 0) < 2 || (v?.runes.length ?? 0) > 100 ? 'Nhập từ 2 đến 100 ký tự' : null)),
      if (!fromLink) _emailField(),
      if (['login', 'register', 'reset'].contains(_mode)) _passwordField(),
      if (noToken) const Padding(padding: EdgeInsets.symmetric(vertical: Space.md), child: Text('Hãy mở trang này từ liên kết trong email. Nếu liên kết đã hết hạn, yêu cầu gửi lại bên dưới.')),
      if (_mode == 'login') Align(alignment: Alignment.centerRight, child: Padding(padding: const EdgeInsets.only(top: Space.xs), child: TextButton(style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)), onPressed: _busy ? null : () => _switch('forgot'), child: const Text('Quên mật khẩu?')))),
      SizedBox(height: _mode == 'login' ? Space.sm : Space.lg),
      FilledButton(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)), onPressed: _busy || noToken ? null : _submit,
        child: _busy ? const Row(mainAxisSize: MainAxisSize.min, children: [SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2)), SizedBox(width: Space.sm), Text('Đang xử lý…')]) : Text(_action)),
      if (['login', 'register'].contains(_mode)) GoogleSignInSection(busy: _busy, onCredential: _google, onError: (text) => setState(() { _notice = text; _noticeIsError = true; })),
      const SizedBox(height: Space.lg),
      if (_mode == 'login') _link('Chưa có tài khoản?', 'Đăng ký', 'register')
      else if (_mode == 'register') _link('Đã có tài khoản?', 'Đăng nhập', 'login')
      else ...[
        if (_mode == 'reset') _link('Liên kết hết hạn?', 'Yêu cầu liên kết mới', 'forgot'),
        if (_mode == 'verify') _link('Liên kết hết hạn?', 'Gửi lại email xác thực', 'resend'),
        if (_mode == 'forgot') ...[
          // Verification mail is for new accounts only, so it is offered here instead of on the sign-in screen.
          const Divider(), const SizedBox(height: Space.md),
          _link('Tài khoản mới chưa xác thực?', 'Gửi lại email xác thực', 'resend'),
        ],
        _back(),
      ],
    ])));
  }

  Widget _logo(double size) => Row(mainAxisSize: MainAxisSize.min, children: [
    BrandMark(size: size),
    const SizedBox(width: Space.sm),
    Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text('FootLeague', style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: Colors.white)))),
  ]);
  Widget _browse() => TextButton.icon(style: TextButton.styleFrom(foregroundColor: Colors.white, backgroundColor: const Color(0x66070b16)), onPressed: () => context.go('/seasons'), icon: const Icon(Icons.explore_outlined), label: const Text('Xem giải đấu'));
  Widget _keeper() => KeeperMascot(gaze: _gaze, misses: _misses, mood: _showPassword ? KeeperMood.peeking : _passwordFocus.hasFocus ? KeeperMood.covering : KeeperMood.watching);

  /// Tablet/desktop: the match fills the window; the form floats on it with the goalkeeper leaning on its top edge.
  Widget _wide(BuildContext context) {
    final t = Theme.of(context).textTheme; final size = MediaQuery.sizeOf(context); final c = Theme.of(context).colorScheme;
    final side = size.width < 1200 ? 36.0 : size.width * .05;
    return MouseRegion(onHover: (e) => _look(Offset(e.position.dx / size.width * 2 - 1, e.position.dy / size.height * 2 - 1)), child: Stack(fit: StackFit.expand, children: [
      MatchNightScene(labels: size.width >= 1200, centre: .33, horizon: .57, pointer: _pointer),
      Positioned(left: side, top: 32, child: _logo(46)),
      Positioned(left: side, top: size.height * .14, width: size.width * .5, child: FadeSlideIn(index: 2, offset: 28, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Cả mùa giải\ntrong tầm tay.', style: t.displayLarge?.copyWith(color: Colors.white, fontSize: (size.width * .046).clamp(40, 76).toDouble(), height: 1.08, fontWeight: FontWeight.w800, letterSpacing: -1.5)),
        const SizedBox(height: Space.md),
        Text('Từ bốc thăm đến trận cuối, mọi thứ ở một nơi.', style: t.titleMedium?.copyWith(color: Colors.white.withValues(alpha: .86), fontWeight: FontWeight.w500)),
      ]))),
      Positioned(right: 0, top: 0, bottom: 0, width: 440 + side * 2, child: Center(child: SingleChildScrollView(padding: EdgeInsets.fromLTRB(side, KeeperMascot.edge + 28, side, 28), child: FadeSlideIn(index: 4, offset: 40, child: Stack(clipBehavior: Clip.none, alignment: Alignment.topCenter, children: [
        Container(width: 440, padding: const EdgeInsets.fromLTRB(32, 36, 32, 24),
          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(28), boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 60, offset: Offset(0, 24))]),
          child: AnimatedSize(duration: Motion.off(context) ? Duration.zero : Motion.medium, curve: Motion.curve, alignment: Alignment.topCenter, child: _formBody(context))),
        Positioned(top: -KeeperMascot.edge, child: _keeper()),
      ]))))),
      Positioned(top: 28, right: side, child: _browse()),
    ]));
  }

  /// Phone: the match on top, then the form on a rounded sheet that fills the rest; everything scrolls together above the keyboard.
  Widget _narrow(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top; final header = top + 248.0;
    return LayoutBuilder(builder: (context, box) => SingleChildScrollView(child: Stack(children: [
      Positioned(top: 0, left: 0, right: 0, height: header + 60, child: const MatchNightScene(labels: false, centre: .36, horizon: .6)),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(constraints: BoxConstraints(minHeight: header), padding: EdgeInsets.fromLTRB(Space.lg, top + Space.sm, Space.sm, Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Align(alignment: Alignment.centerLeft, child: _logo(38))), const SizedBox(width: Space.sm), Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: _browse()))]),
          const SizedBox(height: Space.md),
          FadeSlideIn(index: 1, child: Text('Cả mùa giải\ntrong tầm tay.', style: Theme.of(context).textTheme.headlineMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800, height: 1.15, shadows: const [Shadow(color: Color(0xcc000000), blurRadius: 14)]))),
        ])),
        Stack(clipBehavior: Clip.none, children: [
          Container(
            constraints: BoxConstraints(minHeight: (box.maxHeight - header).clamp(0, double.infinity)), width: double.infinity,
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: const BorderRadius.vertical(top: Radius.circular(28))),
            padding: EdgeInsets.fromLTRB(Space.lg, Space.xl, Space.lg, Space.lg + MediaQuery.paddingOf(context).bottom),
            child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: _formBody(context))),
          ),
          Positioned(top: -KeeperMascot.edge, right: Space.sm, child: _keeper()),
        ]),
      ]),
    ])));
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Android back: the sub-screens are modes of this page, not routes, so without this back closed the app.
    canPop: false,
    onPopInvokedWithResult: (didPop, _) { if (didPop || _busy) return; if (_mode == 'login') { context.go('/seasons'); } else { _switch('login'); } },
    child: MediaQuery.sizeOf(context).width >= 960
      ? Scaffold(body: _wide(context))
      : AnnotatedRegion<SystemUiOverlayStyle>(value: SystemUiOverlayStyle.light, child: Scaffold(body: _narrow(context))),
  );
}

/// Shown when the password was right but an admin has locked the account.
String lockedAccountMessage(Object? lockedUntil) {
  final until = lockedUntil is String ? DateTime.tryParse(lockedUntil)?.toLocal() : null;
  String two(int n) => n.toString().padLeft(2, '0');
  final when = until == null ? 'vĩnh viễn' : 'đến ${two(until.hour)}:${two(until.minute)} ngày ${two(until.day)}/${two(until.month)}/${until.year}';
  return 'Tài khoản của bạn đã bị khóa $when. Vui lòng liên hệ quản trị viên nếu cần hỗ trợ.';
}

String authErrorMessage(DioException error) {
  final data = error.response?.data;
  final code = data is Map ? data['code'] : null;
  return switch (code) {
    'ACCOUNT_LOCKED' => lockedAccountMessage(data is Map ? data['lockedUntil'] : null),
    'UNAUTHENTICATED' => 'Email hoặc mật khẩu không hợp lệ, tài khoản chưa xác thực hoặc phiên đã hết hạn. Nếu từng vào bằng Google, hãy bấm nút Google.',
    'GOOGLE_TOKEN_INVALID' => 'Google chưa xác nhận được lần đăng nhập này. Vui lòng bấm lại nút Google.',
    'GOOGLE_EMAIL_UNSUPPORTED' => 'Hãy chọn tài khoản có địa chỉ Gmail, hoặc đăng ký bằng email và mật khẩu.',
    'GOOGLE_ACCOUNT_REFUSED' => 'Tài khoản này không dùng được đăng nhập Google. Hãy đăng nhập bằng email và mật khẩu.',
    'GOOGLE_UNAVAILABLE' => 'Google đang không phản hồi. Vui lòng thử lại sau ít phút hoặc đăng nhập bằng email.',
    'TOKEN_INVALID' => 'Liên kết đã hết hạn hoặc đã dùng. Hãy yêu cầu gửi lại.',
    'RATE_LIMITED' => 'Bạn đã thử quá nhiều lần. Vui lòng chờ rồi thử lại.',
    'FORBIDDEN' => 'Bạn không có quyền làm việc này.',
    'VERSION_CONFLICT' => 'Thông tin đã thay đổi. Hãy tải lại trước khi lưu.',
    'INVALID_INPUT' => 'Thông tin chưa hợp lệ. Kiểm tra các trường đã nhập.',
    _ => 'Không thể hoàn tất. Kiểm tra kết nối và thử lại.',
  };
}
