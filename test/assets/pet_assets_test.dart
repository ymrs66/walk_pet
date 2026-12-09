// Phase 1a 手順11：ペット画像（WebP）の参照がすべて実在し、読み込めることの確認
import 'dart:io';

import 'package:flutter/material.dart';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/core/pet_asset_resolver.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/models/pet_emotion.dart';
import 'package:walk_pet/presentation/widgets/pet_display.dart';

/// アプリが参照するペット画像のパス（段階 × 感情 ＋ 変身 × 感情）
List<String> _allReferencedPaths() => {
  for (final s in PetStage.values)
    for (final e in PetEmotion.values) ...[
      PetAssetResolver.assetPath(s, e),
      PetAssetResolver.normalAssetPath(s),
    ],
  for (final f in PetForm.values.where((f) => f != PetForm.normal))
    for (final e in PetEmotion.values) ...[
      PetAssetResolver.formAssetPath(f, e),
      PetAssetResolver.formNormalAssetPath(f),
    ],
}.toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('画像は表示の大きさに合わせて縮小して読み込む（512px が上限）', () {
    expect(decodeSizeFor(80, 1), 80);
    expect(decodeSizeFor(80, 3), 240);
    expect(decodeSizeFor(180, 2), 360);
    expect(decodeSizeFor(200, 3), 512); // 600 ではなく元画像の 512 まで
  });

  test('参照するパスはすべて .webp', () {
    for (final p in _allReferencedPaths()) {
      expect(p, endsWith('.webp'), reason: p);
    }
  });

  test('normal / happy / hungry の 18 枚は、ファイルが実在する', () {
    const emotions = [PetEmotion.normal, PetEmotion.happy, PetEmotion.hungry];
    final required = [
      for (final s in PetStage.values)
        for (final e in emotions) PetAssetResolver.assetPath(s, e),
      for (final f in PetForm.values.where((f) => f != PetForm.normal))
        for (final e in emotions) PetAssetResolver.formAssetPath(f, e),
    ];
    expect(required.length, 18);
    for (final p in required) {
      expect(File(p).existsSync(), isTrue, reason: '$p がない');
    }
  });

  test('ほかの感情は画像がなくても、フォールバック先（normal）が実在する', () {
    for (final s in PetStage.values) {
      expect(File(PetAssetResolver.normalAssetPath(s)).existsSync(), isTrue);
    }
    for (final f in PetForm.values.where((f) => f != PetForm.normal)) {
      expect(
        File(PetAssetResolver.formNormalAssetPath(f)).existsSync(),
        isTrue,
      );
    }
  });

  test('古い .png は残っていない（参照漏れ・二重登録の防止）', () {
    final pngs = Directory('assets/images/pet')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.png'))
        .toList();
    expect(pngs, isEmpty);
  });

  test('実在する画像はアセットとして登録され、512×512 の WebP として読める', () async {
    final existing = _allReferencedPaths().where((p) => File(p).existsSync());
    expect(existing.length, 18);
    for (final p in existing) {
      final data = await rootBundle.load(p); // pubspec に登録されていなければ失敗
      final bytes = data.buffer.asUint8List();
      // RIFF....WEBP
      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF', reason: p);
      expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WEBP', reason: p);
      final codec = await ui.instantiateImageCodecFromBuffer(
        await ui.ImmutableBuffer.fromUint8List(bytes),
      );
      final frame = await codec.getNextFrame();
      expect(frame.image.width, 512, reason: p);
      expect(frame.image.height, 512, reason: p);
    }
  });

  testWidgets('全段階・全変身・全感情で、絵文字ではなく画像が表示される', (tester) async {
    final pets = [
      for (final s in PetStage.values)
        Pet.defaultPet.copyWith(
          exp: switch (s) {
            PetStage.stage1 => 0,
            PetStage.stage2 => 6,
            PetStage.stage3 => 30,
          },
        ),
      for (final f in PetForm.values.where((f) => f != PetForm.normal))
        Pet.defaultPet.copyWith(
          form: f,
          formUntilDate: '2099-01-01T00:00:00.000',
        ),
    ];
    for (final pet in pets) {
      for (final e in PetEmotion.values) {
        await tester.pumpWidget(
          MaterialApp(
            home: PetDisplay(pet: pet, emotion: e, size: 180, key: UniqueKey()),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        expect(
          find.byType(Image),
          findsOneWidget,
          reason: '${pet.stage} ${pet.form} $e',
        );
      }
    }
  });
}
