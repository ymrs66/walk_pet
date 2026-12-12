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
  satisfied;

  /// 画像がないときに代わりに使う表情（近い気持ちの順）
  List<PetExpression> get fallbacks => switch (this) {
    delighted => const [happy],
    // いまの「おなかすいた」顔は、眉の下がった困り顔
    troubled => const [hungry],
    shy => const [happy],
    satisfied => const [happy],
    _ => const [],
  };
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
  const PetImage(this.path, this.match, {this.prototype = true});
  const PetImage.none()
    : path = null,
      match = PetImageMatch.none,
      prototype = false;

  final String? path;
  final PetImageMatch match;

  /// 仮素材（manifest の status = prototype）
  final bool prototype;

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
  final String? source;
  final String? note;
}

/// 素材の一覧（`assets/pets/manifest.json`）から、表示する画像を決める（報告書72 §3）。
///
/// ファイル名：`{species}__{stage}__{branch}__{expression}.webp`（分岐のない段階は `base`）。
/// 正式素材は同じ名前で置き換え、manifest の status を `final` にするだけで差し替わる。
class PetAssetCatalog {
  PetAssetCatalog(this.entries) {
    for (final e in entries) {
      if (e.form != null) {
        _forms['${e.form}/${e.expression}'] = e;
      } else {
        _byKey['${e.species}/${e.stage}/${e.branch}/${e.expression}'] = e;
      }
    }
  }

  static const manifestPath = 'assets/pets/manifest.json';

  static Future<PetAssetCatalog> load(AssetBundle bundle) async {
    final json = jsonDecode(await bundle.loadString(manifestPath)) as Map;
    return PetAssetCatalog([
      for (final e in json['images'] as List)
        PetAssetEntry.fromJson(e as Map<String, dynamic>),
    ]);
  }

  final List<PetAssetEntry> entries;
  final _byKey = <String, PetAssetEntry>{};
  final _forms = <String, PetAssetEntry>{};

  static String branchKey(GrowthStage stage, String? branch) =>
      stage.index >= GrowthStage.adult.index ? (branch ?? 'base') : 'base';

  PetImage _img(PetAssetEntry e, PetImageMatch m) =>
      PetImage(e.file, m, prototype: e.status != 'final');

  /// その表情の画像があるか（まばたき・ねむりの画像があるときだけ差し替えるため）
  bool has(
    String species,
    GrowthStage stage,
    String? branch,
    PetExpression x,
  ) => _byKey.containsKey(
    '$species/${stage.name}/${branchKey(stage, branch)}/${x.name}',
  );

  PetImage resolve(
    String species,
    GrowthStage stage,
    String? branch,
    PetExpression expression,
  ) {
    final b = branchKey(stage, branch);
    final exact = _byKey['$species/${stage.name}/$b/${expression.name}'];
    if (exact != null) return _img(exact, PetImageMatch.exact);
    for (final f in expression.fallbacks) {
      final e = _byKey['$species/${stage.name}/$b/${f.name}'];
      if (e != null) return _img(e, PetImageMatch.otherExpression);
    }
    final normal = _byKey['$species/${stage.name}/$b/normal'];
    if (normal != null) return _img(normal, PetImageMatch.otherExpression);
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
      final score =
          d * 20 +
          (s.index > stage.index ? 10 : 0) +
          // 頼まれた表情の画像があれば、それを先に（閉じた目の絵を、ほかの段階でも使えるように）
          (e.expression == expression.name
              ? 0
              : e.expression == 'normal'
              ? 1
              : 5);
      if (score < bestScore) {
        bestScore = score;
        best = e;
      }
    }
    return best == null
        ? const PetImage.none()
        : _img(best, PetImageMatch.substitute);
  }

  /// 一時変身（ゆめのすがた）の画像
  PetImage resolveForm(String form, PetExpression expression) {
    final e = _forms['$form/${expression.name}'];
    if (e != null) return _img(e, PetImageMatch.exact);
    for (final f in expression.fallbacks) {
      final x = _forms['$form/${f.name}'];
      if (x != null) return _img(x, PetImageMatch.otherExpression);
    }
    final n = _forms['$form/normal'];
    if (n != null) return _img(n, PetImageMatch.otherExpression);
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
