import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/features/auth/auth_repository.dart';
import 'package:footleague_client/features/auth/profile_photo.dart';

class _Api implements HttpClientAdapter {
  final calls = <String>[]; Uint8List? stored; String name = 'Tên Cũ';
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add('${o.method} ${o.path}');
    ResponseBody json(Object v) => ResponseBody.fromString(jsonEncode(v), 200, headers: {'content-type': ['application/json']});
    if (o.path == 'me/avatar') {
      if (o.method == 'GET') return ResponseBody.fromBytes(stored!, 200, headers: {'content-type': ['image/png']});
      if (o.method == 'PUT') { expect(o.headers['content-type'], 'image/png'); stored = Uint8List.fromList([await for (final b in body!) ...b]); return json({'avatarVersion': 'v1'}); }
      stored = null; return json({'avatarVersion': null});
    }
    if (o.method == 'PATCH') { name = (o.data as Map)['displayName'] as String; return json({'version': 2}); }
    return json({'id': 'u1', 'displayName': name, 'email': 'a@example.invalid', 'version': 1, 'roles': [], 'teamName': null, 'avatarVersion': stored == null ? null : 'v1'});
  }
  @override
  void close({bool force = false}) {}
}

/// Left half red, right half blue.
Future<Uint8List> picture(int w, int h) async {
  final r = ui.PictureRecorder(); final c = Canvas(r);
  c..drawRect(Rect.fromLTWH(0, 0, w / 2, h.toDouble()), Paint()..color = const Color(0xffff0000))..drawRect(Rect.fromLTWH(w / 2, 0, w / 2, h.toDouble()), Paint()..color = const Color(0xff0000ff));
  return (await (await r.endRecording().toImage(w, h)).toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  test('crop always covers the frame', () {
    const wide = Size(400, 200);
    for (final crop in [const PhotoCrop(), const PhotoCrop(offset: Offset(9, 9)), const PhotoCrop(zoom: 9, offset: Offset(-9, 3)), const PhotoCrop(zoom: .2)]) {
      final r = crop.clamped(wide).place(wide, 100);
      expect(r.left <= 0.001 && r.top <= 0.001 && r.right >= 99.999 && r.bottom >= 99.999, isTrue, reason: '$r');
    }
  });

  testWidgets('a large photo becomes a 256×256 PNG of the chosen part', (tester) async {
    await tester.runAsync(() async {
      final image = await decodePhoto(await picture(3000, 1500)); expect((image.width, image.height), (2048, 1024));
      for (final (offset, red) in [(const Offset(9, 0), true), (const Offset(-9, 0), false)]) {
        final png = await renderAvatar(image, PhotoCrop(offset: offset));
        final out = await decodePhoto(png); expect((out.width, out.height), (avatarPixels, avatarPixels));
        final px = (await out.toByteData())!; expect(px.getUint8(0) > 200, red); expect(px.getUint8(2) > 200, !red);
      }
    });
  });

  for (final size in const [Size(360, 740), Size(1280, 800)]) {
    testWidgets('choose, position, save, delete and rename ($size)', (tester) async {
      tester.view..physicalSize = size..devicePixelRatio = 1; addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = size.width < 700 ? 1.4 : 1; addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final api = _Api(); final auth = AuthRepository(Dio(BaseOptions(baseUrl: 'http://x.invalid/'))..httpClientAdapter = api);
      late Uint8List file; await tester.runAsync(() async { file = await picture(600, 400); await auth.loadUser(); });
      var chosen = file;
      await tester.pumpWidget(ProviderScope(overrides: [authRepositoryProvider.overrideWithValue(auth), photoPickerProvider.overrideWithValue(() async => chosen)],
        child: MaterialApp(home: Scaffold(body: Builder(builder: (context) => TextButton(onPressed: () => showProfileEditor(context), child: const Text('mở')))))));
      Future<void> real(Finder f) async { await tester.tap(f); for (var i = 0; i < 8; i++) { await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40))); await tester.pump(const Duration(milliseconds: 100)); } await tester.pumpAndSettle(); }

      await real(find.text('mở')); expect(find.text('Xóa ảnh'), findsNothing);
      chosen = Uint8List.fromList(List.filled(200, 7)); await real(find.text('Chọn ảnh')); expect(find.textContaining('Không đọc được ảnh'), findsOneWidget);
      chosen = file; await real(find.text('Chọn ảnh')); expect(find.text('Căn ảnh hồ sơ'), findsOneWidget);
      await tester.drag(find.byType(CustomPaint).last, const Offset(30, 0), warnIfMissed: false); await tester.pumpAndSettle();
      await real(find.text('Dùng ảnh này')); expect(find.text('Đã đổi ảnh hồ sơ.'), findsOneWidget);
      expect(auth.avatar, api.stored); expect(api.stored!.length, greaterThan(60));

      await tester.pump(const Duration(seconds: 5)); await tester.pumpAndSettle();
      await real(find.text('mở')); await tester.enterText(find.byType(TextField), ' '); await real(find.text('Lưu tên')); expect(find.textContaining('từ 2 đến 100'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Tên Mới'); await real(find.text('Lưu tên')); expect(auth.user!['displayName'], 'Tên Mới');
      await tester.pump(const Duration(seconds: 5)); await tester.pumpAndSettle();
      await real(find.text('mở')); await real(find.text('Xóa ảnh')); expect(auth.avatar, isNull); expect(api.stored, isNull);
      expect(tester.takeException(), isNull);
    });
  }

  test('a saved photo is loaded with the account, once per version', () async {
    final api = _Api()..stored = Uint8List.fromList([1, 2, 3]); final auth = AuthRepository(Dio(BaseOptions(baseUrl: 'http://x.invalid/'))..httpClientAdapter = api);
    await auth.loadUser(); expect(auth.avatar, [1, 2, 3]); await auth.loadUser(); expect(api.calls.where((c) => c == 'GET me/avatar').length, 1);
  });
}
