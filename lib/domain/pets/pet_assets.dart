import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'growth.dart';

/// 表情（素材のファイル名の 4 番目）
///
/// Phase 4e で delighted（大喜び）・troubled（困り）・angry（怒り）・shy（照れ・戸惑い）を追加。
/// 命名はこれまでと同じ `種族__段階__分岐__表情.webp`。画像がないあいだは
/// [fallbacks] の表情 → normal の順で代わりに出し、記号・動きで気持ちを補う
enum PetExpression {
  normal,
  happy,
  hungry,
  sleep,
  surprised,
  blink,
  eat,
  delighted,
  troubled,
  angry,
  shy,

  /// 眠そう・寝起き（Phase 4o）
  sleepy,

  /// 満腹・満足（Phase 4o）
  satisfied,

  /// 横向きの歩き 2 枚（右向き。左へは左右を返す）と、座ってくつろぐ姿（Phase 6-6d・報告書124）。
  /// 気持ちではなく体の形。画像があるすがただけが使う（なければ、これまでの動きのまま）
  walk,
  walk2,
  sit,

  /// 取り込みのときに、ほかの絵の顔を移して作る絵（Phase 6-7 段階2・報告書127）。
  /// 体の形 × 顔。使う所は [PetPose.wearing] で選ぶ
  yawn,
  walkhappy,
  walk2happy,
  walkblink,
  walk2blink,
  sithappy,
  sitblink,
  sityawn,

  /// 眠い顔・困り顔の歩き・座り、困ったままのまばたき（段階3・報告書128）
  walksleepy,
  walk2sleepy,
  sitsleepy,
  walktroubled,
  walk2troubled,
  sittroubled,
  troubledblink,
  sittroubledblink,

  /// 不満・すねる（Phase 6-8・報告書130）
  sulky,

  /// にこにこ（口を閉じた、おだやかな笑顔）と、歩き・座りに合わせた絵（報告書129・130）
  smile,
  walksmile,
  walk2smile,
  sitsmile,
  sitdelighted,
  walksulky,
  walk2sulky,
  sitsulky,
  sulkyblink,
  sitsulkyblink,
  walkangry,
  walk2angry,
  sitangry;

  /// 画像がないときに代わりに使う表情（近い気持ちの順）
  List<PetExpression> get fallbacks => switch (this) {
    delighted => const [happy],
    // 「おなかすいた」顔は、眉の下がった困り顔と同じ気持ち
    troubled => const [hungry],
    hungry => const [troubled],
    // 怒り顔の絵がないすがたは、困り顔（笑った口の ふつうの顔にしない）
    angry => const [troubled, hungry],
    troubledblink => const [troubled],
    shy => const [happy],
    smile => const [happy],
    // 不満の絵がないすがたは、困り顔（怒り顔より、やわらかいほう）
    sulky => const [troubled, hungry],
    sulkyblink => const [sulky],
    satisfied => const [happy],
    // 目を閉じているほうが、ぱっちりした目より近い
    yawn => const [sleep],
    walkhappy ||
    walkblink ||
    walksleepy ||
    walktroubled ||
    walksmile ||
    walksulky ||
    walkangry => const [walk],
    walk2happy ||
    walk2blink ||
    walk2sleepy ||
    walk2troubled ||
    walk2smile ||
    walk2sulky ||
    walk2angry => const [walk2],
    sithappy ||
    sitblink ||
    sityawn ||
    sitsleepy ||
    sittroubled ||
    sittroubledblink ||
    sitsmile ||
    sitdelighted ||
    sitsulky ||
    sitsulkyblink ||
    sitangry => const [sit],
    _ => const [],
  };
}

/// 体の形（歩き・座り）。顔とは別に決める
enum PetPose {
  walk(PetExpression.walk, {
    PetExpression.happy: PetExpression.walkhappy,
    PetExpression.blink: PetExpression.walkblink,
    PetExpression.sleepy: PetExpression.walksleepy,
    PetExpression.troubled: PetExpression.walktroubled,
    PetExpression.smile: PetExpression.walksmile,
    PetExpression.sulky: PetExpression.walksulky,
    PetExpression.angry: PetExpression.walkangry,
  }),
  walk2(PetExpression.walk2, {
    PetExpression.happy: PetExpression.walk2happy,
    PetExpression.blink: PetExpression.walk2blink,
    PetExpression.sleepy: PetExpression.walk2sleepy,
    PetExpression.troubled: PetExpression.walk2troubled,
    PetExpression.smile: PetExpression.walk2smile,
    PetExpression.sulky: PetExpression.walk2sulky,
    PetExpression.angry: PetExpression.walk2angry,
  }),
  sit(PetExpression.sit, {
    PetExpression.happy: PetExpression.sithappy,
    PetExpression.blink: PetExpression.sitblink,
    PetExpression.sleep: PetExpression.sitblink,
    PetExpression.yawn: PetExpression.sityawn,
    PetExpression.sleepy: PetExpression.sitsleepy,
    PetExpression.troubled: PetExpression.sittroubled,
    PetExpression.troubledblink: PetExpression.sittroubledblink,
    PetExpression.smile: PetExpression.sitsmile,
    PetExpression.delighted: PetExpression.sitdelighted,
    PetExpression.sulky: PetExpression.sitsulky,
    PetExpression.sulkyblink: PetExpression.sitsulkyblink,
    PetExpression.angry: PetExpression.sitangry,
  });

  const PetPose(this.plain, this._faces);

  /// ふつうの顔の絵
  final PetExpression plain;
  final Map<PetExpression, PetExpression> _faces;

  /// この形で [face] の気持ちを出す絵。[has]：その絵があるか。
  /// ぴったりの絵がなければ近い気持ち（[PetExpression.fallbacks]）の絵。それもなければ null
  PetExpression? wearing(PetExpression face, bool Function(PetExpression) has) {
    if (!has(plain)) return null;
    if (face == PetExpression.normal) return plain;
    for (final f in [face, ...face.fallbacks]) {
      final x = _faces[f];
      if (x != null && has(x)) return x;
    }
    return null;
  }
}

/// 画像がどのくらい合っているか
enum PetImageMatch {
  /// その段階・分岐・表情の画像
  exact,

  /// その段階・分岐の画像だが、表情は normal（表情は動きと記号で出す）
  otherExpression,

  /// 別の段階の画像を代わりに出している（「準備中」の印を付ける。
  /// 別の分岐の画像は使わない＝選んでいない進化先を完成済みのように見せない）
  substitute,

  /// 画像がない（たまごは図形で描く・それ以外は絵文字）
  none,
}

@immutable
class PetImage {
  const PetImage(
    this.path,
    this.match, {
    this.prototype = true,
    this.aura = false,
  });
  const PetImage.none()
    : path = null,
      match = PetImageMatch.none,
      prototype = false,
      aura = false;

  final String? path;
  final PetImageMatch match;

  /// 仮素材（manifest の status = prototype）
  final bool prototype;

  /// おとなの画像を「ひかり」として出している（光の演出を重ねる。Phase 5）
  final bool aura;

  bool get isSubstitute => match == PetImageMatch.substitute;
}

/// manifest.json の 1 行
@immutable
class PetAssetEntry {
  const PetAssetEntry({
    required this.file,
    required this.expression,
    required this.status,
    this.species,
    this.stage,
    this.branch,
    this.form,
    this.source,
    this.note,
  });

  factory PetAssetEntry.fromJson(Map<String, dynamic> j) => PetAssetEntry(
    file: j['file'] as String,
    expression: j['expression'] as String,
    status: j['status'] as String? ?? 'prototype',
    species: j['species'] as String?,
    stage: j['stage'] as String?,
    branch: j['branch'] as String?,
    form: j['form'] as String?,
    source: j['source'] as String?,
    note: j['note'] as String?,
  );

  final String file;
  final String expression;

  /// prototype / final
  final String status;
  final String? species;
  final String? stage;
  final String? branch;

  /// 一時変身（fairy / werewolf / dwarf）の画像なら変身の ID
  final String? form;

  /// 同じすがた（形態 1 つ）の目印。表情だけが違う画像は同じになる
  String get look => form ?? '$species/$stage/$branch';
  bool get isFinal => status == 'final';
  final String? source;
  final String? note;
}

/// 素材の一覧（`assets/pets/manifest.json`）から、表示する画像を決める（報告書72 §3）。
///
/// ファイル名：`{species}__{stage}__{branch}__{expression}.webp`（分岐のない段階は `base`）。
///
/// ■ 正式素材（Phase 5。報告書 113）
/// - 正式素材は公開リポジトリに入れず、[finalDir] に置く（`tool/pet_art.py import`）
/// - **すがた（段階・分岐）ごとに、normal が届いたら仮素材と丸ごと入れ替える**。
///   仮と正式の絵が、表情が変わるたびに混ざらないようにするため。
///   まだ正式の絵がない表情は、仮素材ではなく、正式の近い表情（[PetExpression.fallbacks]）で出す
class PetAssetCatalog {
  /// [base]：仮素材の一覧。[finals]：正式素材の一覧（なければ空）
  factory PetAssetCatalog.merged(
    List<PetAssetEntry> base,
    List<PetAssetEntry> finals,
  ) {
    final ready = {
      for (final e in finals)
        if (e.expression == PetExpression.normal.name) e.look,
    };
    // ゆめのすがたの「目を閉じた絵」だけは、正式の sleep か blink が届くまで仮の絵を残す
    // （ふつうの絵と同じ人物・同じ姿勢。眠っているのに、目を開けた絵にしない。Ver.2.1）
    final eyes = {
      for (final e in finals)
        if (e.expression == PetExpression.sleep.name ||
            e.expression == PetExpression.blink.name)
          e.look,
    };
    return PetAssetCatalog(
      [
        for (final e in base)
          if (!ready.contains(e.look) ||
              e.form != null &&
                  e.expression == PetExpression.sleep.name &&
                  !eyes.contains(e.look))
            e,
        for (final e in finals)
          if (ready.contains(e.look)) e,
      ],
      waiting: [
        for (final e in finals)
          if (!ready.contains(e.look)) e,
      ],
    );
  }

  PetAssetCatalog(this.entries, {this.waiting = const []}) {
    for (final e in entries) {
      if (e.form != null) {
        _forms['${e.form}/${e.expression}'] = e;
      } else {
        _byKey['${e.species}/${e.stage}/${e.branch}/${e.expression}'] = e;
      }
    }
  }

  static const manifestPath = 'assets/pets/manifest.json';

  /// 正式素材の置き場所（中身は .gitignore。空でも動く）
  static const finalDir = 'assets/pets_final/';

  static List<PetAssetEntry> parse(String manifest) => [
    for (final e in (jsonDecode(manifest) as Map)['images'] as List)
      PetAssetEntry.fromJson(e as Map<String, dynamic>),
  ];

  static Future<PetAssetCatalog> load(AssetBundle bundle) async {
    final base = parse(await bundle.loadString(manifestPath));
    var finals = const <PetAssetEntry>[];
    try {
      finals = parse(await bundle.loadString('${finalDir}manifest.json'));
    } catch (_) {
      // 正式素材がまだない・一覧が壊れている：仮素材だけで動かす
    }
    return PetAssetCatalog.merged(base, finals);
  }

  /// 届いているが、同じすがたの normal がまだないので使っていない正式素材
  final List<PetAssetEntry> waiting;

  final List<PetAssetEntry> entries;
  final _byKey = <String, PetAssetEntry>{};
  final _forms = <String, PetAssetEntry>{};

  static String branchKey(GrowthStage stage, String? branch) =>
      stage.index >= GrowthStage.adult.index ? (branch ?? 'base') : 'base';

  PetImage _img(PetAssetEntry e, PetImageMatch m, {bool aura = false}) =>
      PetImage(e.file, m, prototype: !e.isFinal, aura: aura);

  /// 使う画像の段階。「ひかり」は、専用の画像（normal）があればそれを、
  /// なければ**同じ分岐のおとな**の画像を使う（ほかの分岐・種族の画像は使わない）
  GrowthStage _artStage(String species, GrowthStage stage, String b) =>
      stage == GrowthStage.light &&
          !_byKey.containsKey('$species/light/$b/normal')
      ? GrowthStage.adult
      : stage;

  /// その表情の画像があるか（まばたき・食べるなど、画像があるときだけ出す表情のため）
  bool has(
    String species,
    GrowthStage stage,
    String? branch,
    PetExpression x, {
    String form = 'normal',
  }) {
    if (form != 'normal') {
      return _formArt(form, x) != null;
    }
    final b = branchKey(stage, branch);
    return _byKey.containsKey(
      '$species/${_artStage(species, stage, b).name}/$b/${x.name}',
    );
  }

  PetImage resolve(
    String species,
    GrowthStage stage,
    String? branch,
    PetExpression expression,
  ) {
    final b = branchKey(stage, branch);
    final art = _artStage(species, stage, b);
    final aura = art != stage;
    for (final x in [
      expression,
      ...expression.fallbacks,
      PetExpression.normal,
    ]) {
      final e = _byKey['$species/${art.name}/$b/${x.name}'];
      if (e != null) {
        return _img(
          e,
          x == expression ? PetImageMatch.exact : PetImageMatch.otherExpression,
          aura: aura,
        );
      }
    }
    // たまごは図形で描く（別の段階の絵をたまごに使わない）
    if (stage == GrowthStage.egg) return const PetImage.none();
    // 代わりの画像：同じ種族の、分岐のない段階か同じ分岐の画像だけ。近い段階（同じ距離なら前の段階）
    PetAssetEntry? best;
    var bestScore = 1 << 30;
    for (final e in entries) {
      if (e.species != species || e.form != null) continue;
      if (e.branch != 'base' && e.branch != b) continue;
      final s = GrowthStage.values.byName(e.stage!);
      if (s == GrowthStage.egg) continue;
      final d = (s.index - stage.index).abs();
      final near = expression.fallbacks.indexWhere(
        (f) => f.name == e.expression,
      );
      final score =
          d * 20 +
          (s.index > stage.index ? 10 : 0) +
          // 頼まれた表情 → 近い表情 → normal の順（ほかの段階の絵でも、閉じた目などを使えるように）
          (e.expression == expression.name
              ? 0
              : near >= 0
              ? 1 + near
              : e.expression == 'normal'
              ? 4
              : 5);
      if (score < bestScore) {
        bestScore = score;
        best = e;
      }
    }
    return best == null
        ? const PetImage.none()
        : _img(best, PetImageMatch.substitute, aura: aura);
  }

  /// 変身中に使ってよい**仮素材**の絵。うれしい顔・おなかすいた顔の絵は、ふつうの絵と別の人物に
  /// 見えるため使わない（報告書 134）。sleep は、ふつうの絵の目を閉じたもの。
  /// 気持ちは、動き・記号・セリフで伝わる。
  /// 正式素材は、同じ人物でそろえて作るので、どの表情も使う（Ver.2.1。報告書 175・177）
  static const _formFaces = {PetExpression.normal, PetExpression.sleep};

  /// 変身中に、その表情でそのまま出してよい絵（なければ null）
  PetAssetEntry? _formArt(String form, PetExpression x) {
    final e = _forms['$form/${x.name}'];
    return e != null && (e.isFinal || _formFaces.contains(x)) ? e : null;
  }

  /// 一時変身（ゆめのすがた）の画像。表情が変わっても、同じ人物の絵だけを出す。
  /// その表情の絵がまだなければ、近い表情（[PetExpression.fallbacks]）→ ふつうの絵
  PetImage resolveForm(String form, PetExpression expression) {
    for (final x in [
      expression,
      ...expression.fallbacks,
      // 眠りの絵だけがまだないとき：まばたきの絵（目を閉じている）
      if (expression == PetExpression.sleep) PetExpression.blink,
      PetExpression.normal,
    ]) {
      if (_formArt(form, x) case final e?) {
        return _img(
          e,
          x == expression ? PetImageMatch.exact : PetImageMatch.otherExpression,
        );
      }
    }
    return const PetImage.none();
  }

  /// 期待するファイル名（素材の一覧・不足の確認用）
  static String fileName(
    String species,
    GrowthStage stage,
    String? branch,
    PetExpression x,
  ) => '${species}__${stage.name}__${branchKey(stage, branch)}__${x.name}.webp';
}
