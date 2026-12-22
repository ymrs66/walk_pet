import 'package:sqflite/sqflite.dart';

import '../../domain/achievements/achievements.dart';
import '../../domain/collection/collection.dart';
import '../../domain/island/island.dart';
import '../../domain/pets/bond.dart';
import '../../domain/pets/growth.dart';
import '../db/db_schema.dart';
import '../db/game_database.dart';
import 'achievement_ops.dart';

/// ゆめのちから・たからもの・きねんひん（Ver.2.1。報告書 178・180）の DB 操作。
/// すべてトランザクションの中で呼ぶ。
///
/// ■ 二重にしないしくみ
/// - たからものは、探索の結果を**新しく作るとき**だけ抽選し、結果（`island_finds.treasure_id`）と
///   減らした回数を同じトランザクションで書く。作った回は作り直さない
/// - 図鑑への登録は「うけとる」のとき（素材と同じ。`claimed_at` で 1 回だけ）
/// - きねんひんは `item_id` が主キー。何度呼んでも 1 つ
///
/// ■ 歩数・育成には触れない
/// 健康データ用 DB は「きょうの歩数がだれに入ったか」（`pet_id`）を読むだけ。何も書かない。
class CollectionOps {
  static const _h = DbSchema.healthAlias;

  // ---------------------------------------------------------------------------
  // 変身

  /// 木の実で変身した：ゆめのちからを満タンにする（足し算はしない）。
  /// 続けて見つからなかった回数（`dream_miss`）は、そのまま引き継ぐ。
  /// [wasActive]：もう変身中だった（変身を始めた時刻は変えない）
  static Future<void> charge(
    Transaction t,
    String petId, {
    required bool wasActive,
    required DateTime now,
  }) => t.rawUpdate(
    'UPDATE pets SET dream_left = ?, dream_miss = COALESCE(dream_miss, 0), '
    'dream_from = ${wasActive ? 'dream_from' : '?'} WHERE id = ?',
    [DreamPower.charge, if (!wasActive) _utc(now), petId],
  );

  /// 元のすがたに戻す直前に、変身の記録を残す（変身中に歩いた分を、あとから数えるため）。
  /// 変身していなければ何もしない
  static Future<void> keepLastForm(Transaction t, String petId) => t.rawUpdate(
    'UPDATE pets SET dream_form = form, dream_until = form_until '
    "WHERE id = ? AND form != 'normal'",
    [petId],
  );

  static String _utc(DateTime d) => d.toUtc().toIso8601String();

  // ---------------------------------------------------------------------------
  // はじめの登録（アップデート・機種変更のあとに 1 回だけ）

  static Future<bool> started(DatabaseExecutor t) async =>
      (await t.query(
        'meta',
        columns: ['collection_from'],
      )).firstOrNull?['collection_from'] !=
      null;

  /// 前から遊んでいる人の分を 1 回だけ登録する。
  /// - 達成ずみの目標から、きねんひん（日付は達成した日。ペットは記録がないので空にする。
  ///   もう条件を満たしているのに、まだ認定していない目標の分も入れる。その日付は分からないので空）
  /// - いま変身中の子に、ゆめのちから（もう値のある子＝木の実を食べた・引き継いだ子には足さない）
  static Future<void> start(Transaction t, DateTime now) async {
    if (await started(t)) return;
    final done = {
      for (final r in await t.query('achievements'))
        r['id'] as String: r['achieved_at'] as String?,
    };
    final met = Achievements.metIds(await AchievementOps.facts(t)).toSet();
    for (final k in Collection.keepsakes) {
      if (!done.containsKey(k.achievement) && !met.contains(k.achievement)) {
        continue;
      }
      final at = done[k.achievement];
      await _insert(
        t,
        k,
        source: CollectRecord.retro,
        date: at == null || at.length < 10 ? null : at.substring(0, 10),
      );
    }
    for (final r in await t.query(
      'pets',
      columns: ['id', 'form_until'],
      where: "form != 'normal' AND dream_left IS NULL",
    )) {
      final until = DateTime.tryParse(r['form_until'] as String? ?? '');
      if (until == null || !until.isAfter(now)) continue;
      await charge(t, r['id'] as String, wasActive: false, now: now);
    }
    await t.update('meta', {'collection_from': _utc(now)});
  }

  // ---------------------------------------------------------------------------
  // きねんひん

  /// 目標を新しく達成した：対応するきねんひんを登録する（目標の認定と同じトランザクション）。
  /// 条件に合う子が 1 匹だけなら、その子との思い出にする（分からなければ空）
  static Future<void> award(
    Transaction t,
    Iterable<String> achieved,
    DateTime now,
  ) async {
    for (final k in Collection.keepsakes) {
      if (!achieved.contains(k.achievement)) continue;
      await _insert(
        t,
        k,
        source: CollectRecord.achieved,
        date: GameDatabase.dateString(now),
        pet: await _petOf(t, k.achievement!),
      );
    }
  }

  static Future<Map<String, Object?>?> _petOf(
    Transaction t,
    String achievement,
  ) async {
    final rows = await t.query(
      'pets',
      columns: [
        'id', 'nickname', 'species_id', 'growth_stage', 'form', //
        'affinity', 'is_partner',
      ],
      where: 'growth_stage IS NOT NULL',
    );
    bool grown(Map<String, Object?> r, GrowthStage s) =>
        GrowthStage.values.byName(r['growth_stage'] as String).index >= s.index;
    final hits = [
      for (final r in rows)
        if (switch (achievement) {
          'hatch' => grown(r, GrowthStage.baby),
          'grow_adult' => grown(r, GrowthStage.adult),
          'grow_light' => grown(r, GrowthStage.light),
          'dream_form' => r['form'] != 'normal',
          'affinity_max' => (r['affinity'] as int) >= BondLevel.maxAffinity,
          'area_forest' => r['is_partner'] == 1,
          _ => false,
        })
          r,
    ];
    return hits.length == 1 ? hits.single : null;
  }

  static Future<void> _insert(
    Transaction t,
    CollectItem item, {
    required String source,
    String? date,
    Map<String, Object?>? pet,
  }) => t.rawInsert(
    'INSERT OR IGNORE INTO collectibles (item_id, kind, count, first_date, '
    'pet_id, pet_name, species_id, form, source) VALUES (?, ?, 1, ?, ?, ?, ?, ?, ?)',
    [
      item.key,
      item.kind.name,
      date,
      pet?['id'],
      pet?['nickname'],
      pet?['species_id'],
      pet == null || pet['form'] == 'normal' ? null : pet['form'],
      source,
    ],
  );

  // ---------------------------------------------------------------------------
  // たからもの

  /// 見つけたたからものを図鑑に登録する（「うけとる」のとき）。[rows] は `island_finds` の行（古い順）。
  /// 返り値：出会った回数・はじめての物
  static Future<({Map<String, int> all, List<String> fresh})> claim(
    Transaction t,
    List<Map<String, Object?>> rows,
  ) async {
    final all = <String, int>{};
    final fresh = <String>[];
    for (final r in rows) {
      final id = r['treasure_id'] as String?;
      if (id == null) continue;
      all[id] = (all[id] ?? 0) + 1;
      final key = '${CollectKind.treasure.name}:$id';
      final n = await t.rawUpdate(
        'UPDATE collectibles SET count = count + 1 WHERE item_id = ?',
        [key],
      );
      if (n > 0) continue;
      fresh.add(id);
      await t.insert('collectibles', {
        'item_id': key,
        'kind': CollectKind.treasure.name,
        'first_date': r['local_date'],
        'pet_id': r['pet_id'],
        'pet_name': r['pet_name'],
        'species_id': r['species_id'],
        'form': Collection.treasure(id)?.form,
        'area_id': r['area_id'],
        'source': CollectRecord.find,
      });
    }
    return (all: all, fresh: fresh);
  }

  /// 手に入れた思い出の品（一覧にない古い・新しい ID の行は出さない。行は消さない）
  static Future<List<CollectRecord>> read(DatabaseExecutor t) async => [
    for (final r in await t.query('collectibles', orderBy: 'rowid'))
      if (Collection.byKey(r['item_id'] as String) case final item?)
        CollectRecord(
          item: item,
          count: r['count'] as int,
          source: r['source'] as String,
          seen: r['seen'] == 1,
          firstDate: r['first_date'] as String?,
          petId: r['pet_id'] as String?,
          petName: r['pet_name'] as String?,
          speciesId: r['species_id'] as String?,
          form: r['form'] as String?,
          areaId: r['area_id'] as String?,
        ),
  ];

  /// 演出・お知らせを見せた
  static Future<void> markSeen(Transaction t, Iterable<String> keys) async {
    for (final k in keys) {
      await t.update(
        'collectibles',
        {'seen': 1},
        where: 'item_id = ?',
        whereArgs: [k],
      );
    }
  }
}

/// 探索の結果を作るときの、ゆめのちからの抽選（[IslandOps.settleFinds] が使う）。
///
/// だれの歩数か：**その日の歩数が最後に入った子**（育成エネルギーと同じ子）。その子が、
/// まだ数えていなかった時間に変身していれば抽選する。相棒の交代の前には同期するので、
/// 前の相棒が歩いた分は、交代の前に前の相棒の回として作り終わっている。
class DreamDraws {
  DreamDraws._(
    this._pets,
    this._names,
    this._partner,
    this._seedBase,
    this._settledAt,
    this._now,
    this._owned,
    this._anyFound,
  );

  final Map<String, _Dreamer> _pets;
  final Map<String, (String, String)> _names;
  final String? _partner;
  final String _seedBase;
  final DateTime? _settledAt;
  final DateTime _now;

  /// 持っている・見つけて受け取る前の物
  final Set<String> _owned;
  bool _anyFound;

  /// 変身の記録が 1 つもなければ null（何も調べない）
  static Future<DreamDraws?> load(Transaction t, DateTime now) async {
    final rows = await t.query(
      'pets',
      columns: [
        'id', 'nickname', 'species_id', 'form', 'form_until', 'is_partner', //
        'dream_form', 'dream_from', 'dream_until', 'dream_left', 'dream_miss',
      ],
    );
    final pets = <String, _Dreamer>{};
    for (final r in rows) {
      final active = r['form'] != 'normal';
      final form = (active ? r['form'] : r['dream_form']) as String?;
      if (form == null) continue;
      pets[r['id'] as String] = _Dreamer(
        form: form,
        from: DateTime.tryParse(r['dream_from'] as String? ?? ''),
        until: DateTime.tryParse(
          (active ? r['form_until'] : r['dream_until']) as String? ?? '',
        ),
        left: r['dream_left'] as int? ?? 0,
        miss: r['dream_miss'] as int? ?? 0,
      );
    }
    if (pets.values.every((p) => p.left <= 0)) return null;
    final meta = (await t.query(
      'meta',
      columns: ['pair_id', 'dream_settled_at'],
    )).first;
    final got = [
      for (final r in await t.query(
        'collectibles',
        columns: ['item_id'],
        where: 'kind = ?',
        whereArgs: [CollectKind.treasure.name],
      ))
        r['item_id'] as String,
      for (final r in await t.query(
        'island_finds',
        columns: ['treasure_id'],
        where: 'treasure_id IS NOT NULL AND claimed_at IS NULL',
      ))
        '${CollectKind.treasure.name}:${r['treasure_id']}',
    ];
    return DreamDraws._(
      pets,
      {
        for (final r in rows)
          r['id'] as String: (
            r['nickname'] as String,
            r['species_id'] as String,
          ),
      },
      rows.where((r) => r['is_partner'] == 1).firstOrNull?['id'] as String?,
      meta['pair_id'] as String,
      DateTime.tryParse(meta['dream_settled_at'] as String? ?? ''),
      now,
      got.toSet(),
      got.isNotEmpty,
    );
  }

  /// その日（[date]）の抽選を始める。対象の子がいなければ null
  Future<DreamDay?> day(Transaction t, String date) async {
    final who = await _walker(t, date);
    final pet = _pets[who];
    if (who == null || pet == null || pet.left <= 0) return null;
    final d = DateTime.parse(date);
    final open = DateTime(d.year, d.month, d.day);
    final close = DateTime(d.year, d.month, d.day + 1);
    final past = !close.isAfter(_now);
    var start = open;
    // きょうの分：前に数えたあとの時間だけ（もう数えた時間の変身では抽選しない）
    if (!past && _settledAt != null && _settledAt.isAfter(open)) {
      start = _settledAt.isAfter(_now) ? _now : _settledAt;
    }
    if (!DreamPower.overlaps(
      start: start,
      end: past ? close : _now,
      from: pet.from,
      until: pet.until,
    )) {
      return null;
    }
    // 1 日に全体で 1 つまで（どの子が見つけても）
    final had = await t.query(
      'island_finds',
      columns: ['slot'],
      where: 'local_date = ? AND treasure_id IS NOT NULL',
      whereArgs: [date],
      limit: 1,
    );
    return had.isEmpty ? DreamDay._(this, who, pet, date) : null;
  }

  /// その日の歩数が最後に入った子。記録がなければ、いまの相棒
  Future<String?> _walker(Transaction t, String date) async {
    final rows = await t.query(
      '${CollectionOps._h}.energy_grants',
      columns: ['pet_id'],
      where: "local_date = ? AND source = 'measured' AND amount > 0",
      whereArgs: [date],
      orderBy: 'id DESC',
      limit: 1,
    );
    return rows.firstOrNull?['pet_id'] as String? ?? _partner;
  }

  /// 減った回数を保存する（探索の結果と同じトランザクション）
  Future<void> save(Transaction t) async {
    for (final e in _pets.entries) {
      if (!e.value.changed) continue;
      await t.update(
        'pets',
        {'dream_left': e.value.left, 'dream_miss': e.value.miss},
        where: 'id = ?',
        whereArgs: [e.key],
      );
    }
  }
}

class _Dreamer {
  _Dreamer({
    required this.form,
    required this.from,
    required this.until,
    required this.left,
    required this.miss,
  });
  final String form;
  final DateTime? from;
  final DateTime? until;
  int left;
  int miss;
  bool changed = false;
}

/// ある日の抽選（見つかったら、その日は終わり）
class DreamDay {
  DreamDay._(this._all, this.petId, this._pet, this._date);
  final DreamDraws _all;
  final String petId;
  final _Dreamer _pet;
  final String _date;
  bool _done = false;

  String get petName => _all._names[petId]!.$1;
  String get speciesId => _all._names[petId]!.$2;

  /// 何も見つからなかった回の抽選。見つかったら、残す内容を返す
  ({CollectItem item, IslandMaterial? souvenir, String story})? tryFind(
    int slot,
    String areaId,
  ) {
    if (_done) return null;
    final seed = '${_all._seedBase}#$_date#$slot';
    final r = DreamPower.draw(
      seed: seed,
      form: _pet.form,
      left: _pet.left,
      miss: _pet.miss,
      missTotal: _all._pets.values.fold(0, (n, p) => n + p.miss),
      anyFound: _all._anyFound,
      owned: _all._owned,
    );
    if (r == null) return null;
    _pet
      ..left = r.left
      ..miss = r.miss
      ..changed = true;
    final item = r.item;
    if (item == null) return null;
    _done = true;
    _all._anyFound = true;
    final souvenir = _all._owned.add(item.key)
        ? null
        : DreamPower.souvenir(_pet.form, areaId, seed);
    return (
      item: item,
      souvenir: souvenir,
      story: DreamPower.story(
        petName: petName,
        areaId: areaId,
        item: item,
        souvenir: souvenir,
      ),
    );
  }
}
