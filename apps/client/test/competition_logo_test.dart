import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/features/auth/profile_photo.dart';
import 'package:footleague_client/features/seasons/competition_logo.dart';

void main() {
  test('logo address: version in the query, none without a logo', () {
    expect(competitionLogoUrl({'slug': 'giai-a', 'logoVersion': null}), isNull);
    expect(competitionLogoUrl(null), isNull);
    expect(competitionLogoUrl({'slug': 'giai-a', 'logoVersion': '0123456789abcdef'}), endsWith('/api/v1/public/competitions/giai-a/logo?v=0123456789abcdef'));
  });

  testWidgets('a wide logo fits whole inside the round frame, on white; a photo still fills it', (t) async {
    await t.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 400, 200), Paint()..color = const Color(0xffff0000));
      final image = await recorder.endRecording().toImage(400, 200);
      const size = Size(400, 200); final min = PhotoCrop.fitting(size);
      final box = PhotoCrop(zoom: min).clamped(size, min: min).place(size, 256);
      expect((box.bottomRight - box.topLeft).distance, closeTo(256, .01)); // corners touch the circle
      expect(const PhotoCrop(offset: Offset(3, 3)).clamped(size).offset, const Offset(.5, 0)); // photos: frame stays covered
      final png = await renderAvatar(image, PhotoCrop(zoom: min), minZoom: min);
      final frame = (await (await ui.instantiateImageCodec(Uint8List.fromList(png))).getNextFrame()).image;
      final px = (await frame.toByteData())!;
      int green(int x, int y) => px.getUint8((y * 256 + x) * 4 + 1);
      expect([frame.width, green(128, 128), green(128, 10), green(4, 128)], [256, 0, 255, 255]);
    });
  });
}
