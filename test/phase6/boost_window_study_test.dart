// Phase 6a の検証（報告書 98）：歩数ブーストで「使った時刻より後の歩数」を判定する方式。
//
// **アプリには組み込んでいない**。いまの方式（A）と、区間を取り直す方式（B）を、
// 歩数のまとまり（サンプル）が遅れて届く場面で比べるための小さなモデル。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

/// 歩数のまとまり。[arrives]：端末の健康データに届く時刻（すべて、その日の 0 時からの分）
typedef Sample = ({int start, int end, int steps, int arrives});

/// 区間の数え方の違い
enum Range {
  /// 区間の中で始まった分だけ（HealthKit の strictStartDate）
  strictStart,

  /// 重なった時間の割合で分ける（Health Connect の集計の実装）
  prorate,
}

int dayTotal(List<Sample> samples, int now) =>
    samples.where((s) => s.arrives <= now).fold(0, (n, s) => n + s.steps);

int rangeTotal(List<Sample> samples, int from, int now, Range mode) {
  var sum = 0.0;
  for (final s in samples.where((s) => s.arrives <= now && s.end > from)) {
    sum += switch (mode) {
      Range.strictStart => s.start >= from ? s.steps : 0,
      Range.prorate =>
        s.steps * (s.end - max(s.start, from)) / (s.end - s.start),
    };
  }
  return sum.floor();
}

/// 使った時刻 [usedAt] から後、[syncs] の時刻に同期したとき、効果が付いた歩数。
/// [range] が null なら方式 A（いまの実装：使った後に増えた分ぜんぶ）。
/// あれば方式 B（増えた分のうち、「使った時刻〜いま」の歩数を超えない分だけ）。
int boosted(
  List<Sample> samples, {
  required int usedAt,
  required List<int> syncs,
  Range? range,
  Set<int> failedRange = const {},
}) {
  var counted = dayTotal(samples, usedAt); // 使う直前の同期
  var boost = 0;
  var carry = 0; // B：効果を付けずに反映した分（あとで区間が増えたときに付ける）
  for (final now in syncs) {
    final total = max(counted, dayTotal(samples, now));
    final grew = total - counted;
    counted = total;
    if (range == null) {
      boost += grew;
      continue;
    }
    carry += grew;
    if (failedRange.contains(now)) continue; // 取得の失敗：次の同期まで保留
    final limit = rangeTotal(samples, usedAt, now, range);
    final add = min(carry, max(0, limit - boost));
    boost += add;
    carry -= add;
  }
  return boost;
}

void main() {
  const noon = 12 * 60;
  const evening = 20 * 60;

  // 朝に腕時計で 4,000 歩（同期は 13 時）。正午にどうぐを使い、夕方に 2,000 歩
  const lateWatch = <Sample>[
    (start: 480, end: 540, steps: 4000, arrives: 780),
    (start: 1020, end: 1050, steps: 2000, arrives: 1050),
  ];

  test('課題の再現：いまの方式は、使う前の歩数が あとから届くと効いてしまう', () {
    expect(boosted(lateWatch, usedAt: noon, syncs: [800, evening]), 6000);
  });

  for (final mode in Range.values) {
    test('区間の方式（${mode.name}）：使った後の 2,000 歩だけに効く', () {
      expect(
        boosted(lateWatch, usedAt: noon, syncs: [800, evening], range: mode),
        2000,
      );
    });

    test('区間の方式（${mode.name}）：区間の取得に失敗しても、次の同期で正しい値に追いつく', () {
      expect(
        boosted(
          lateWatch,
          usedAt: noon,
          syncs: [800, 1060, evening],
          range: mode,
          failedRange: {800, 1060},
        ),
        2000,
      );
    });

    test('区間の方式（${mode.name}）：同期の回数・順番で結果が変わらない', () {
      final r = Random(1);
      for (var i = 0; i < 300; i++) {
        final samples = <Sample>[
          for (var k = 0; k < 8; k++)
            () {
              final start = r.nextInt(1200);
              final end = start + 1 + r.nextInt(60);
              return (
                start: start,
                end: end,
                steps: r.nextInt(1500),
                arrives: end + r.nextInt(150),
              );
            }(),
        ];
        final many = {for (var k = 0; k < 10; k++) noon + r.nextInt(700)};
        final once = boosted(
          samples,
          usedAt: noon,
          syncs: const [1439],
          range: mode,
        );
        expect(
          boosted(
            samples,
            usedAt: noon,
            syncs: [...many.toList()..sort(), 1439],
            range: mode,
          ),
          once,
        );
      }
    });
  }

  test('残る誤差：使った時刻をまたぐまとまりは、OS によって数え方がちがう', () {
    // 11:30〜12:30 の 1 つのまとまり 3,000 歩（正午に使った。本当は約 1,500 歩）
    const straddle = <Sample>[
      (start: 690, end: 750, steps: 3000, arrives: 755),
    ];
    int run(Range? m) =>
        boosted(straddle, usedAt: noon, syncs: [evening], range: m);
    expect(run(null), 3000);
    expect(run(Range.strictStart), 0, reason: 'iOS：使った人に不利になる');
    expect(run(Range.prorate), 1500);
  });
}
