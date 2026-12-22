/// SQLite のテーブル定義（Phase 1b、報告書57 §4・報告書62）。
///
/// 2 つのファイルに分ける（報告書61）：
/// - `main`（ゲーム用 DB）：OS のバックアップの対象外（引き継ぐ物は `TransferFile` だけ）
/// - `health`（健康データ用 DB、ATTACH 名）：OS のバックアップの対象外
///
/// 版はファイルごとに `PRAGMA user_version` で管理する。変更のルール（報告書26 §8）：
/// 1 つずつ順番に上げる・移行の処理は消さない・列の削除や名前の変更はしない。
class DbSchema {
  static const gameVersion = 15;
  static const healthVersion = 2;

  /// ATTACH したときの健康データ用 DB の名前
  static const healthAlias = 'health';

  /// ゲーム用 DB（版 1）
  static const gameV1 = <String>[
    '''
CREATE TABLE meta (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  pair_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  migration_state TEXT NOT NULL DEFAULT 'none'
    CHECK (migration_state IN ('none', 'done')),
  migrated_from TEXT,
  migrated_at TEXT,
  rules_version INTEGER NOT NULL DEFAULT 1,
  revision INTEGER NOT NULL DEFAULT 0,
  max_seen_date TEXT,
  last_sync_at TEXT,
  ledger_synced_through TEXT
)''',
    '''
CREATE TABLE pets (
  id TEXT PRIMARY KEY,
  species_id TEXT NOT NULL,
  nickname TEXT NOT NULL,
  stage TEXT NOT NULL CHECK (stage IN ('stage1', 'stage2', 'stage3')),
  exp INTEGER NOT NULL DEFAULT 0 CHECK (exp >= 0),
  form TEXT NOT NULL DEFAULT 'normal'
    CHECK (form IN ('normal', 'fairy', 'werewolf', 'dwarf')),
  form_until TEXT,
  last_fed_at TEXT,
  is_partner INTEGER NOT NULL DEFAULT 1 CHECK (is_partner IN (0, 1)),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
)''',
    '''
CREATE TABLE inventory (
  item_id TEXT PRIMARY KEY,
  count INTEGER NOT NULL CHECK (count >= 0)
)''',
    '''
CREATE TABLE grants (
  grant_id TEXT PRIMARY KEY,
  kind TEXT NOT NULL CHECK (kind IN ('reward', 'streak', 'ad', 'legacy')),
  item_id TEXT,
  amount INTEGER NOT NULL DEFAULT 1 CHECK (amount >= 0),
  local_date TEXT,
  created_at TEXT NOT NULL
)''',
    '''
CREATE TABLE streak (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  run_id INTEGER NOT NULL DEFAULT 1 CHECK (run_id >= 1),
  current_streak INTEGER NOT NULL DEFAULT 0 CHECK (current_streak >= 0),
  last_success_date TEXT NOT NULL DEFAULT ''
)''',
    '''
CREATE TABLE ad_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT,
  format TEXT NOT NULL,
  placement TEXT NOT NULL,
  event TEXT NOT NULL,
  local_date TEXT NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE (session_id, event)
)''',
    'CREATE INDEX ad_events_by_day ON ad_events (local_date, format, event)',
  ];

  /// ゲーム用 DB（版 2、Phase 1c）：やさしい連続記録・おやすみ券・おみやげの表示。
  /// 列を足すだけ（既存のデータはそのまま）。値は最初の同期で入れる（NULL = まだ）。
  static const gameV2 = <String>[
    'ALTER TABLE streak ADD COLUMN best_streak INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE streak ADD COLUMN rest_tickets INTEGER NOT NULL DEFAULT 0',
    // 連続記録を台帳で数え始める点（この日までは判定済み）
    'ALTER TABLE streak ADD COLUMN anchor_date TEXT',
    'ALTER TABLE streak ADD COLUMN anchor_streak INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE streak ADD COLUMN anchor_run_start TEXT',
    // おみやげ：この rowid までの付与記録は表示済み
    'ALTER TABLE meta ADD COLUMN souvenir_seen_rowid INTEGER',
  ];

  /// ゲーム用 DB（版 3、Phase 2a・2b）：成長段階・分岐・育成エネルギー・なかよし度・図鑑。
  /// 列を足すだけ。旧 `stage`（stage1〜3）・`exp` は残す（旧ホームの比較表示と、戻せるように）。
  /// `growth_stage` が NULL の行は「まだ新しい育成に移していない」印（[GrowthMigration]）。
  static const gameV3 = <String>[
    'ALTER TABLE pets ADD COLUMN growth_stage TEXT',
    'ALTER TABLE pets ADD COLUMN branch TEXT',
    // ペットに反映済みの育成エネルギー（健康データ用 DB を失っても成長は残る）
    'ALTER TABLE pets ADD COLUMN energy INTEGER NOT NULL DEFAULT 0 CHECK (energy >= 0)',
    'ALTER TABLE pets ADD COLUMN affinity INTEGER NOT NULL DEFAULT 0 CHECK (affinity >= 0)',
    // 進化の演出を見せた段階（growth_stage と違えば演出がまだ）
    'ALTER TABLE pets ADD COLUMN stage_seen TEXT',
    'ALTER TABLE pets ADD COLUMN touch_date TEXT',
    'ALTER TABLE pets ADD COLUMN touch_count INTEGER NOT NULL DEFAULT 0',
    '''
CREATE TABLE discoveries (
  key TEXT PRIMARY KEY,
  first_at TEXT NOT NULL
)''',
  ];

  /// ゲーム用 DB（版 4、Phase 3 簡易版）：あしあと島。
  /// 探索ポイントは島全体で 1 つ（ペットの育成エネルギーとは別）。実際に歩いた分だけで増える。
  /// 開いたエリアは行を消さない（一度開いたら隠れない）。最初のエリア（0 ポイント）は行を持たない。
  static const gameV4 = <String>[
    'ALTER TABLE meta ADD COLUMN island_points INTEGER NOT NULL DEFAULT 0',
    '''
CREATE TABLE island_areas (
  area_id TEXT PRIMARY KEY,
  unlocked_at TEXT NOT NULL,
  seen INTEGER NOT NULL DEFAULT 0
)''',
  ];

  /// ゲーム用 DB（版 5、Phase 3-2・3-3）：探索の結果と探索素材。
  /// - `island_finds`：1 日の何回目か（日付・回数）を主キーにして、同じ回を二重に作らない。
  ///   担当・エリア・素材・できごとは作ったときに決め、あとから変えない。
  ///   `claimed_at` が NULL の行はまだ受け取っていない（受け取りで素材を足すのと同じトランザクションで印を付ける）。
  /// - `island_items`：探索素材の数。食材（`inventory`）とは別の表・別の ID。
  /// どちらもゲーム用 DB。健康データを消しても残り、同じ回は作り直さない。
  static const gameV5 = <String>[
    '''
CREATE TABLE island_finds (
  local_date TEXT NOT NULL,
  slot INTEGER NOT NULL CHECK (slot >= 0),
  area_id TEXT NOT NULL,
  pet_id TEXT NOT NULL,
  pet_name TEXT NOT NULL,
  species_id TEXT NOT NULL,
  mate_id TEXT,
  mate_name TEXT,
  event_kind TEXT,
  material_id TEXT NOT NULL,
  count INTEGER NOT NULL CHECK (count >= 1),
  ability INTEGER NOT NULL DEFAULT 0,
  story TEXT NOT NULL,
  created_at TEXT NOT NULL,
  claimed_at TEXT,
  PRIMARY KEY (local_date, slot)
)''',
    '''
CREATE TABLE island_items (
  item_id TEXT PRIMARY KEY,
  count INTEGER NOT NULL CHECK (count >= 0)
)''',
  ];

  /// ゲーム用 DB（版 6、Phase 4d）：特殊アイテム・ブースト。表と列を足すだけ。
  /// - `special_items`：持っている特殊アイテムの数（食材・探索素材とは別）。
  /// - `item_boosts`：使った効果。同じ種類（effect）は同時に 1 つだけ（終わっていない行は 1 行）。
  ///   `used` は効いた歩数・回数。`start_date` より前の日の歩数には効かない。
  /// - `boost_grants`：ブーストで追加した分の記録（実際に歩いた分・補填・開発用とは別）。
  /// - `island_finds.boost`：その回の結果に効いたアイテム（表示用。作った結果はあとから変えない）。
  static const gameV6 = <String>[
    '''
CREATE TABLE special_items (
  item_id TEXT PRIMARY KEY,
  count INTEGER NOT NULL CHECK (count >= 0)
)''',
    '''
CREATE TABLE item_boosts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  item_id TEXT NOT NULL,
  effect TEXT NOT NULL,
  pet_id TEXT,
  start_date TEXT NOT NULL,
  total INTEGER NOT NULL CHECK (total > 0),
  used INTEGER NOT NULL DEFAULT 0,
  rate INTEGER NOT NULL,
  started_at TEXT NOT NULL,
  ended_at TEXT,
  end_seen INTEGER NOT NULL DEFAULT 0,
  CHECK (used >= 0 AND used <= total)
)''',
    'CREATE UNIQUE INDEX item_boosts_one_active ON item_boosts (effect) '
        'WHERE ended_at IS NULL',
    '''
CREATE TABLE boost_grants (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  boost_id INTEGER NOT NULL,
  target TEXT NOT NULL CHECK (target IN ('energy', 'island_points', 'island_find')),
  pet_id TEXT,
  local_date TEXT,
  base INTEGER NOT NULL CHECK (base >= 0),
  extra INTEGER NOT NULL CHECK (extra >= 0),
  created_at TEXT NOT NULL
)''',
    'ALTER TABLE island_finds ADD COLUMN boost TEXT',
  ];

  /// ゲーム用 DB（版 7、Phase 4e）：なでたときの機嫌。pets に列を足すだけ。
  /// - `pat_streak`・`pat_at`：続けてなでた回数と、最後になでた時刻（時間をあけると機嫌がなおる）
  /// - `sulk_date`：なかよし度が下がった日（1 日 1 回まで。再起動・パートナー交代では消えない）
  static const gameV7 = <String>[
    'ALTER TABLE pets ADD COLUMN pat_streak INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE pets ADD COLUMN pat_at TEXT',
    'ALTER TABLE pets ADD COLUMN sulk_date TEXT',
  ];

  /// ゲーム用 DB（版 8、Phase 4f）：達成記録・探索の特別な発見。表と列を足すだけ。
  /// - `achievements`：達成した記録。ID が主キーなので 1 つの達成は 1 行だけ。
  ///   この行を初めて書けたときだけ `reward_item` のアイテムを足す（二重にもらわない）
  /// - `island_finds.gift_item`：その回の特別な発見（受け取るときに 1 回だけ足す）
  static const gameV8 = <String>[
    '''
CREATE TABLE achievements (
  id TEXT PRIMARY KEY,
  achieved_at TEXT NOT NULL,
  reward_item TEXT,
  seen INTEGER NOT NULL DEFAULT 0
)''',
    'ALTER TABLE island_finds ADD COLUMN gift_item TEXT',
  ];

  /// ゲーム用 DB（版 9、Phase 4m・4n）：満腹度と、島で自由に暮らす仲間。pets に列を足すだけ。
  /// - `satiety`・`satiety_at`：最後に食べた（または数えはじめた）ときの満腹度と時刻（UTC）。
  ///   時間で減った値は保存しない（見るときに計算する）。NULL は、まだ数えていない
  /// - `free_since`：島へ送り出した時刻（UTC）。NULL は育成中（前からいる子は、みんな育成中のまま）
  /// - 使用中の効果は「同じ種類は 1 つ」→「同じ種類・同じペットに 1 つ」。島へ送り出した子の
  ///   効果は止めたまま残すので、そのあいだも別の子に使えるように
  static const gameV9 = <String>[
    'ALTER TABLE pets ADD COLUMN satiety REAL',
    'ALTER TABLE pets ADD COLUMN satiety_at TEXT',
    'ALTER TABLE pets ADD COLUMN free_since TEXT',
    'DROP INDEX IF EXISTS item_boosts_one_active',
    'CREATE UNIQUE INDEX item_boosts_one_active ON item_boosts '
        "(effect, IFNULL(pet_id, '')) WHERE ended_at IS NULL",
  ];

  /// ゲーム用 DB（版 10、Phase 4o）：寝起きと、満腹のときの食べかた。pets に列を足すだけ。
  /// 歩数・健康データではない。機種変更の引き継ぎ（`TransferFile`）には入れない（一時的な状態）
  /// - `woke_at`：なでて起こした時刻／`awake_at`：起きて相手をした時刻（どちらも UTC）
  /// - `full_tries`・`full_at`：満腹のときにごはんを出された回数と、その時刻（UTC）
  static const gameV10 = <String>[
    'ALTER TABLE pets ADD COLUMN woke_at TEXT',
    'ALTER TABLE pets ADD COLUMN awake_at TEXT',
    'ALTER TABLE pets ADD COLUMN full_tries INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE pets ADD COLUMN full_at TEXT',
  ];

  /// ゲーム用 DB（版 11、Phase 6-3）：発見なしの探索・発見のお知らせ・なかよし度最大の演出。
  /// 列を足すだけ（作ってある探索の結果・持ち物・なかよし度は変えない）
  /// - `island_finds.found`：素材が見つかったか。0 の行も「探索ずみ」として残す（作り直さない）。
  ///   0 の行の `material_id` は空、`count` は使わない（表の制約のため 1 を入れる）
  /// - `island_finds.notified`・`island_areas.notified`：発見を画面の上で知らせたか（受け取りとは別）。
  ///   前からある分は、あとから知らせない
  /// - `pets.bond_max`：なかよし度が最大になったことがあるか（NULL まだ・1 演出がまだ・2 演出ずみ）。
  ///   一度付いたら、なかよし度が下がっても消さない
  static const gameV11 = <String>[
    'ALTER TABLE island_finds ADD COLUMN found INTEGER NOT NULL DEFAULT 1',
    'ALTER TABLE island_finds ADD COLUMN notified INTEGER NOT NULL DEFAULT 0',
    'UPDATE island_finds SET notified = 1',
    'ALTER TABLE island_areas ADD COLUMN notified INTEGER NOT NULL DEFAULT 0',
    'UPDATE island_areas SET notified = 1',
    'ALTER TABLE pets ADD COLUMN bond_max INTEGER',
  ];

  /// ゲーム用 DB（版 12、Phase 6-5）：当日に確認した歩数だけを反映する決まり。
  /// 列と表を足すだけ（切り替えは `DailyRule`。前の記録は変えない）
  /// - `meta.daily_rule_from`：新しい決まりを始めた日（NULL は、まだ切り替えていない）
  /// - `streak.anchor_tickets`：`anchor_date` の時点で持っていたおやすみ券
  /// - `rest_days`：おやすみ券を使った日（カレンダーの表示用。歩数は入れない）
  static const gameV12 = <String>[
    'ALTER TABLE meta ADD COLUMN daily_rule_from TEXT',
    'ALTER TABLE streak ADD COLUMN anchor_tickets INTEGER NOT NULL DEFAULT 0',
    'CREATE TABLE rest_days (local_date TEXT PRIMARY KEY)',
  ];

  /// ゲーム用 DB（版 13、Ver.2.1）：ごはんで少し育つ。1 匹 1 日の上限を数える。
  /// 列を足すだけ（なでた回数 `touch_date`・`touch_count` と同じ作り）。今のデータは書きかえない。
  /// 引き継ぎファイルには書かない（失っても、その日の上限が数えなおしになるだけ。報告書 172）
  static const gameV13 = <String>[
    'ALTER TABLE pets ADD COLUMN food_growth_date TEXT',
    'ALTER TABLE pets ADD COLUMN food_growth_today INTEGER NOT NULL DEFAULT 0',
  ];

  /// ゲーム用 DB（版 14、Ver.2.1）：たまごのお世話。あたためた日（1 匹 1 日 1 回）。
  /// 列を足すだけ。なでた回数・きょう入った量は、今ある列を使う（報告書 174 §6）。
  /// 引き継ぎファイルには書かない（たまごの進みと同じ）
  static const gameV14 = <String>['ALTER TABLE pets ADD COLUMN warm_date TEXT'];

  /// ゲーム用 DB（版 15、Ver.2.1）：ゆめのちから・たからもの・きねんひん（報告書 178・180）。
  /// 表と列を足すだけ。今のデータは書きかえない（はじめの登録は `CollectionOps.start`）
  /// - `collectibles`：思い出の品。1 種類につき 1 行。`item_id` は `treasure:…`・`keepsake:…`。
  ///   日付・ペットは、分からなければ NULL（想像で入れない）。知らない `item_id` の行も消さない
  /// - `pets.dream_left`・`dream_miss`：その子の「ゆめのちから」の残りの回数・続けて見つからなかった回数。
  ///   `dream_from` は変身を始めた時刻（UTC）。`dream_form`・`dream_until` は、元に戻した変身の記録
  ///   （変身中に歩いた分を、期限のあとに開いても数えるため）
  /// - `island_finds.treasure_id`：その回に見つけたたからもの（作ったあとは変えない）
  /// - `meta.dream_settled_at`：最後に歩数を数えた時刻（UTC）。`collection_from`：はじめの登録をした時刻
  static const gameV15 = <String>[
    '''
CREATE TABLE collectibles (
  item_id TEXT PRIMARY KEY,
  kind TEXT NOT NULL,
  count INTEGER NOT NULL DEFAULT 1 CHECK (count >= 1),
  first_date TEXT,
  pet_id TEXT,
  pet_name TEXT,
  species_id TEXT,
  form TEXT,
  area_id TEXT,
  source TEXT NOT NULL,
  seen INTEGER NOT NULL DEFAULT 0
)''',
    'ALTER TABLE pets ADD COLUMN dream_form TEXT',
    'ALTER TABLE pets ADD COLUMN dream_from TEXT',
    'ALTER TABLE pets ADD COLUMN dream_until TEXT',
    'ALTER TABLE pets ADD COLUMN dream_left INTEGER',
    'ALTER TABLE pets ADD COLUMN dream_miss INTEGER',
    'ALTER TABLE island_finds ADD COLUMN treasure_id TEXT',
    'ALTER TABLE meta ADD COLUMN dream_settled_at TEXT',
    'ALTER TABLE meta ADD COLUMN collection_from TEXT',
  ];

  /// 健康データ用 DB（版 1）。`health.` を付けて ATTACH 先に作る。
  static const healthV1 = <String>[
    '''
CREATE TABLE health.health_meta (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  pair_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  ledger_start_date TEXT NOT NULL,
  legacy_lifetime_steps INTEGER NOT NULL DEFAULT 0 CHECK (legacy_lifetime_steps >= 0),
  reset_reason TEXT
)''',
    '''
CREATE TABLE health.step_days (
  local_date TEXT PRIMARY KEY,
  steps INTEGER CHECK (steps IS NULL OR steps >= 0),
  max_steps INTEGER NOT NULL DEFAULT 0 CHECK (max_steps >= 0),
  counted_steps INTEGER NOT NULL DEFAULT 0 CHECK (counted_steps >= 0),
  energy_applied INTEGER NOT NULL DEFAULT 0 CHECK (energy_applied >= 0),
  status TEXT NOT NULL CHECK (status IN ('open', 'failed', 'no_data', 'frozen')),
  origin TEXT NOT NULL DEFAULT 'fetched' CHECK (origin IN ('fetched', 'legacy')),
  fetch_count INTEGER NOT NULL DEFAULT 0,
  last_fetched_at TEXT,
  utc_offset_min INTEGER,
  frozen_at TEXT
)''',
    '''
CREATE TABLE health.step_windows (
  local_date TEXT PRIMARY KEY,
  start_utc TEXT NOT NULL,
  end_utc TEXT NOT NULL
)''',
    '''
CREATE TABLE health.energy_grants (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  pet_id TEXT NOT NULL,
  local_date TEXT,
  source TEXT NOT NULL CHECK (source IN ('measured', 'legacy', 'compensation', 'bonus')),
  amount INTEGER NOT NULL CHECK (amount >= 0),
  created_at TEXT NOT NULL
)''',
  ];

  /// 健康データ用 DB（版 2、Phase 2a）：エネルギーの記録をペットに反映したかの印。
  /// 反映済みの記録は、同期のたびに二重に足さない。
  static const healthV2 = <String>[
    'ALTER TABLE health.energy_grants ADD COLUMN applied INTEGER NOT NULL DEFAULT 0',
  ];

  /// ゲーム用 DB のテーブル（データのリセット・移行のやり直しで空にする順）
  static const gameDataTables = [
    'pets',
    'inventory',
    'grants',
    'streak',
    'discoveries',
    'island_areas',
    'island_finds',
    'island_items',
    'special_items',
    'item_boosts',
    'boost_grants',
    'achievements',
    'rest_days',
    'collectibles',
  ];
}
