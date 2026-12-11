// Phase 2：素材の差し替えの確認（大きさ・透過・足もと・余白）。

import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/domain/pets/asset_check.dart';

List<int> canvas(int w, int h, {required bool Function(int x, int y) on}) {
  final out = List<int>.filled(w * h * 4, 0);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (on(x, y)) out[(y * w + x) * 4 + 3] = 255;
    }
  }
  return out;
}

void main() {
  test('決まりどおり：512・透過・足もと 12%・幅高さの内側', () {
    // 100 分率で：x 20..80、y 20..88（足もと 12%）
    final c = AssetCheck.fromRgba(
      canvas(100, 100, on: (x, y) => x >= 20 && x < 80 && y >= 20 && y < 88),
      100,
      100,
    );
    expect(c.footFromBottom, closeTo(0.12, 0.001));
    expect(c.contentWidth, closeTo(0.60, 0.001));
    expect(c.warnings, ['大きさが 100×100（512×512 にする）'], reason: '大きさだけ違う');
  });

  test('背景が残っている・足もとがずれている・はみ出しを知らせる', () {
    final c = AssetCheck.fromRgba(
      canvas(512, 512, on: (x, y) => true),
      512,
      512,
    );
    expect(c.transparent, isFalse);
    expect(c.warnings, contains('四すみが透明ではない（背景を抜く）'));
    expect(c.warnings.any((w) => w.startsWith('足もとが')), isTrue);
    expect(c.warnings.any((w) => w.startsWith('幅が')), isTrue);
    expect(c.warnings.any((w) => w.startsWith('高さが')), isTrue);
  });

  test('空の画像', () {
    final c = AssetCheck.fromRgba(
      canvas(512, 512, on: (_, _) => false),
      512,
      512,
    );
    expect(c.empty, isTrue);
    expect(c.warnings, ['何も描かれていない']);
  });
}
