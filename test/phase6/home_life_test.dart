// Phase 6-6：ホームの暮らしの決まり（種族・性格・なかよし度・時間帯・相性）。報告書123。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/home_life.dart';
import 'package:walk_pet/domain/pets/idle_talk.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_actor.dart';

Map<T, int> count<T>(T Function(Random r) f, {int n = 3000}) {
  final r = Random(1), out = <T, int>{};
  for (var i = 0; i < n; i++) {
    final x = f(r);
    out[x] = (out[x] ?? 0) + 1;
  }
  return out;
}

PetGrowth pet(
  String id, {
  GrowthStage stage = GrowthStage.child,
  bool partner = false,
  DateTime? free,
}) => PetGrowth(
  id: id,
  speciesId: 'ashipo',
  name: id,
  stage: stage,
  branch: null,
  energy: 0,
  affinity: 0,
  stageSeen: stage,
  isPartner: partner,
  form: 'normal',
  createdAt: '',
  freeSince: free,
);

void main() {
  test('間隔：しぐさ 5〜15 秒・移動 10〜30 秒。どの性格でも範囲を超えない。ひとことは 20〜60 秒', () {
    final r = Random(3);
    for (final p in Personality.values) {
      final g = HomeLife.temper(p).gap;
      for (var i = 0; i < 300; i++) {
        final a = HomeLife.gapFor(
          r,
          HomeLife.gestureMin,
          HomeLife.gestureMax,
          scale: g,
        );
        expect(a.inMilliseconds, inInclusiveRange(5000, 15000));
        final b = HomeLife.gapFor(
          r,
          HomeLife.moveMin,
          HomeLife.moveMax,
          scale: g,
        );
        expect(b.inMilliseconds, inInclusiveRange(10000, 30000));
      }
    }
    expect((IdleRules.minGap.inSeconds, IdleRules.maxGap.inSeconds), (20, 60));
  });

  test('性格：全員ぶんの決まりがあり、行動の出かたがちがう。同じことは続けない', () {
    for (final p in Personality.values) {
      for (final c in Closeness.values) {
        final r = Random(5);
        PetGesture? g;
        HomeMove? m;
        for (var i = 0; i < 200; i++) {
          final g2 = HomeLife.gesture(r, p, c, last: g);
          final m2 = HomeLife.move(r, p, c, last: m);
          expect(g2, isNot(g));
          expect(m2, isNot(m));
          g = g2;
          m = m2;
        }
      }
    }
    int of(Personality p, HomeMove m) =>
        count((r) => HomeLife.move(r, p, Closeness.friend))[m] ?? 0;
    expect(
      of(Personality.friendly, HomeMove.dash),
      greaterThan(of(Personality.easygoing, HomeMove.dash)),
    );
    expect(
      of(Personality.clingy, HomeMove.comeClose),
      greaterThan(of(Personality.wary, HomeMove.comeClose)),
    );
  });

  test('なかよし度：仲良くなるほど、そばへ来る。出会ったばかりは来ない', () {
    for (final p in Personality.values) {
      int close(Closeness c) =>
          count((r) => HomeLife.move(r, p, c))[HomeMove.comeClose] ?? 0;
      expect(close(Closeness.stranger), 0);
      expect(
        close(Closeness.bestFriend),
        greaterThan(close(Closeness.warming)),
        reason: p.name,
      );
    }
  });

  test('眠そうなとき：走らない・はねない', () {
    for (final p in Personality.values) {
      final m = count(
        (r) => HomeLife.move(r, p, Closeness.bestFriend, drowsy: true),
      );
      final g = count(
        (r) => HomeLife.gesture(r, p, Closeness.bestFriend, drowsy: true),
      );
      expect(m.containsKey(HomeMove.dash), isFalse);
      expect(g.containsKey(PetGesture.hop), isFalse);
    }
  });

  test('種族：歩く速さがちがう（あしぽ ＞ さんぽどり ＞ あるきのこ）', () {
    double v(String id) => HomeLife.speed(
      SpeciesCatalog.byId(id).idle,
      GrowthStage.child,
      Personalities.of(id),
    );
    expect(v('ashipo'), greaterThan(v('sanpodori')));
    expect(v('sanpodori'), greaterThan(v('arukinoko')));
  });

  test('地面のタップ：慣れない警戒心の強い子は とちゅうまで。なかよしは走ってくる', () {
    expect(
      HomeLife.call(Personality.wary, Closeness.stranger),
      CallResponse.halfway,
    );
    for (final p in Personality.values) {
      expect(HomeLife.call(p, Closeness.bestFriend), CallResponse.run);
    }
  });

  test('背景：時間帯・世界に合うものだけ。森では空の物を出さない', () {
    for (final w in HomeWorld.values) {
      Set<Critter> at(IdleTime t) =>
          count((r) => HomeLife.critter(r, t, w)).keys.toSet();
      expect(at(IdleTime.day), {Critter.butterfly, Critter.leaf});
      expect(at(IdleTime.evening), {Critter.leaf});
      expect(at(IdleTime.night), {
        Critter.firefly,
        if (w.sky) Critter.shootingStar,
      });
    }
    expect(HomeWorld.of('arukinoko').sky, isFalse);
    // 夜の生き物は追いかけない
    for (final p in Personality.values) {
      for (final c in [Critter.firefly, Critter.shootingStar]) {
        expect(
          count((r) => HomeLife.react(r, p, c)).keys,
          isNot(contains(CritterReaction.chase)),
        );
      }
    }
  });

  test('訪問：パートナー・たまごは来ない。育成中の子も島の子も来る。同じ子を続けない', () {
    final pets = [
      pet('a', partner: true),
      pet('b'),
      pet('c', free: DateTime(2026, 12)),
      pet('d', stage: GrowthStage.egg),
    ];
    expect(VisitRules.candidates('a', pets).map((p) => p.id), ['b', 'c']);
    final r = Random(1);
    for (var i = 0; i < 50; i++) {
      expect(VisitRules.pick(r, 'a', pets, last: 'b')!.id, 'c');
    }
    expect(
      VisitRules.pick(r, 'a', pets.sublist(0, 2), last: 'b')!.id,
      'b',
      reason: '1 匹しかいなければ、同じ子が来る',
    );
    expect(VisitRules.pick(r, 'a', [pets.first, pets.last]), isNull);
  });

  test('相性：でこぼこは距離を取る。なかよしは一緒に遊ぶことがふえる。寝ていれば一緒に眠る', () {
    Map<VisitPlay, int> p(
      IslandCompat? c, {
      Personality host = Personality.friendly,
      bool asleep = false,
      bool night = false,
    }) => count(
      (r) => VisitRules.play(
        r,
        host: host,
        guest: Personality.clingy,
        compat: c,
        asleep: asleep,
        night: night,
      ),
    );
    expect(p(IslandCompat.dekoboko).keys, [VisitPlay.keepDistance]);
    final good = p(IslandCompat.nakayoshi), plain = p(null);
    expect(good.containsKey(VisitPlay.keepDistance), isFalse);
    expect(
      good[VisitPlay.jumpTogether],
      greaterThan(plain[VisitPlay.jumpTogether]!),
    );
    expect(p(null, asleep: true).keys, [VisitPlay.napTogether]);
    final night = p(IslandCompat.nakayoshi, night: true);
    expect(night.containsKey(VisitPlay.tag), isFalse);
    expect(night.containsKey(VisitPlay.jumpTogether), isFalse);
    // 性格：のんびりな子とは、眺め合うことが多い
    expect(
      p(null, host: Personality.easygoing)[VisitPlay.gaze],
      greaterThan(plain[VisitPlay.gaze]!),
    );
  });

  test('訪問のひとこと：名前が入る。寝ているパートナーはしゃべらない', () {
    final r = Random(2);
    for (final play in VisitPlay.values) {
      for (final host in Personality.values) {
        for (var i = 0; i < 10; i++) {
          final a = VisitRules.plan(
            r,
            play: play,
            host: host,
            guestName: 'てくた',
          );
          expect(a.hostLine, isNotEmpty);
          expect(a.guestLine, isNotEmpty);
          expect('${a.hostLine}${a.guestLine}', isNot(contains('{')));
        }
      }
    }
    expect(
      VisitRules.plan(
        r,
        play: VisitPlay.napTogether,
        host: Personality.friendly,
        guestName: 'てくた',
        hostAsleep: true,
      ).hostLine,
      isEmpty,
    );
  });

  test('しぐさ：はじめと終わりは、もとの姿（急に飛ばない）', () {
    for (final g in PetGesture.values) {
      for (final v in [0.0, 1.0]) {
        final p = gesturePose(g, v, 1);
        expect((p.dx, p.dy, p.rot, p.sx, p.sy, p.face), (0, 0, 0, 1, 1, 1));
      }
      var old = gesturePose(g, 0, 1);
      for (var i = 1; i <= 200; i++) {
        final p = gesturePose(g, i / 200, 1);
        expect(p.dy, lessThanOrEqualTo(0));
        expect((p.rot - old.rot).abs(), lessThan(0.03), reason: g.name);
        expect((p.dy - old.dy).abs(), lessThan(0.02), reason: g.name);
        expect((p.sy - old.sy).abs(), lessThan(0.02), reason: g.name);
        old = p;
      }
    }
  });
}
