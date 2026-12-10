import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/clock.dart';
import '../models/pet.dart';
import '../models/inventory_item.dart';
import '../models/daily_reward_state.dart';
import '../models/streak_state.dart';

/// SharedPreferencesを使ったローカルデータソース
///
/// ■ 安全な読み込み（Phase 1a 手順4）
/// - 保存形式（キー名・JSON の項目・enum の番号）は v1.0.3 のまま変えない。
/// - 正常なデータは、これまでと**まったく同じ**読み方をする（厳密な読み込みが成功すれば、その結果をそのまま使う）。
/// - 壊れている（JSON でない・型が違う・項目が欠けている）ときだけ:
///   1. 元の値を `corrupt_<キー>` に退避する（最初に見つけた元データを残すため、既にあれば上書きしない）
///   2. 読める項目はできるだけ残し、読めない項目だけ初期値にする
///   3. 例外を投げずに起動を続ける（[loadIssues] に記録し、ログに出す）
/// - 読み込みでは保存しない。直した値は、次にそのデータを保存したときに書き込まれる。
class LocalDatasource {
  static const _petKey = 'pet_data';
  static const _inventoryKey = 'inventory_data';
  static const _rewardStateKey = 'reward_state_data';
  static const _onboardingKey = 'onboarding_completed';
  static const _introShownKey = 'intro_shown';
  static const _lastFedAtKey = 'last_fed_at';
  static const _streakKey = 'streak_data';
  static const _lifetimeStepsKey = 'lifetime_steps_total';
  static const _snapshotDateKey = 'daily_step_snapshot_date';
  static const _snapshotValueKey = 'daily_step_snapshot_value';

  /// ゲームデータのキー（初期化・退避の対象）
  static const gameDataKeys = [
    _petKey,
    _inventoryKey,
    _rewardStateKey,
    _lastFedAtKey,
    _streakKey,
    _lifetimeStepsKey,
    _snapshotDateKey,
    _snapshotValueKey,
  ];

  /// 壊れていた元の値の退避先：`corrupt_<キー>`
  static const corruptPrefix = 'corrupt_';

  /// アップデート前のデータの控え：`backup_v1_<キー>`（1回だけ作る）
  static const legacyBackupPrefix = 'backup_v1_';

  /// 控えを作成した日時（作成済みの印。初期化しても消さない）
  static const legacyBackupDoneKey = 'backup_v1_created_at';

  final SharedPreferences _prefs;

  /// この起動中に見つかった破損（キー名）。同じキーは1回だけ記録する。
  final Set<String> _issues = {};

  LocalDatasource(this._prefs);

  /// 保存先（旧データの健康データのキーの削除などに使う）
  SharedPreferences get prefs => _prefs;

  /// この起動中に破損を検出したキー
  Set<String> get loadIssues => Set.unmodifiable(_issues);

  /// 破損を記録し、元の値を退避する（既に退避済みなら上書きしない）
  void _reportCorrupt(String key, Object? raw, Object error) {
    if (_issues.add(key)) {
      debugPrint('[LocalDatasource] 保存データの破損を検出: $key ($error)');
    }
    if (raw == null) return;
    final backupKey = '$corruptPrefix$key';
    if (_prefs.containsKey(backupKey)) return;
    final text = raw is String ? raw : jsonEncode(raw);
    // 読み込みは同期処理のため、保存の完了は待たない（メモリ上の値はすぐ反映される）
    unawaited(_prefs.setString(backupKey, text));
  }

  /// 型を確かめずに生の値を読む（getInt などは型が違うと例外になるため）
  Object? _raw(String key) => _prefs.get(key);

  /// 整数として読める値なら整数を返す（7.0 → 7、"7" → 7）。読めなければ null。
  static int? _asInt(Object? v) {
    if (v is int) return v;
    if (v is double && v.isFinite && v == v.roundToDouble()) return v.toInt();
    if (v is String) return int.tryParse(v.trim());
    return null;
  }

  static final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  static bool _isDateString(Object? v) =>
      v is String && _datePattern.hasMatch(v) && DateTime.tryParse(v) != null;

  /// JSON 文字列を読む。文字列でない・JSON でない場合は例外
  static Object? _decode(Object raw) {
    if (raw is! String) {
      throw FormatException('文字列ではありません (${raw.runtimeType})');
    }
    return jsonDecode(raw);
  }

  // --- 控え（アップデート前のデータ） ---

  /// アップデート前のゲームデータの控えを1回だけ作る。
  ///
  /// 既に作成済み（[legacyBackupDoneKey] がある）なら何もしない。
  /// 控えは値をそのままコピーする（壊れていてもそのまま）。
  Future<void> ensureLegacyBackup() async {
    if (_prefs.containsKey(legacyBackupDoneKey)) return;
    for (final key in gameDataKeys) {
      final v = _prefs.get(key);
      final backupKey = '$legacyBackupPrefix$key';
      if (v is String) {
        await _prefs.setString(backupKey, v);
      } else if (v is int) {
        await _prefs.setInt(backupKey, v);
      } else if (v is double) {
        await _prefs.setDouble(backupKey, v);
      } else if (v is bool) {
        await _prefs.setBool(backupKey, v);
      } else if (v is List) {
        await _prefs.setStringList(backupKey, v.map((e) => '$e').toList());
      }
    }
    // 控えを書き終えてから印を付ける（途中で終了したら次回やり直す）
    await _prefs.setString(
        legacyBackupDoneKey, AppClock.now().toIso8601String());
  }

  /// 退避されている壊れた元データ（キー → 元の文字列）。復旧・調査用。
  Map<String, String> loadCorruptBackups() => {
        for (final k in _prefs.getKeys())
          if (k.startsWith(corruptPrefix))
            k.substring(corruptPrefix.length): '${_prefs.get(k)}',
      };

  // --- Pet ---

  Future<void> savePet(Pet pet) async {
    await _prefs.setString(_petKey, jsonEncode(pet.toJson()));
  }

  Pet loadPet() {
    final raw = _raw(_petKey);
    if (raw == null) return Pet.defaultPet;
    Object? decoded;
    try {
      decoded = _decode(raw);
      return Pet.fromJson(decoded as Map<String, dynamic>);
    } catch (e) {
      _reportCorrupt(_petKey, raw, e);
      return decoded is Map ? _salvagePet(decoded) : Pet.defaultPet;
    }
  }

  /// 壊れたペットのデータから、読める項目だけを取り出す
  static Pet _salvagePet(Map<dynamic, dynamic> m) {
    final d = Pet.defaultPet;
    final id = m['id'];
    final name = m['name'];
    final exp = _asInt(m['exp']);
    final safeExp = (exp != null && exp >= 0) ? exp : 0;
    final stageIndex = _asInt(m['stage']);
    // 段階が読めなければ EXP から決める（成長が後退しないよう、読めた段階は尊重する）
    final stage = (stageIndex != null &&
            stageIndex >= 0 &&
            stageIndex < PetStage.values.length)
        ? PetStage.values[stageIndex]
        : Pet.stageFromExp(safeExp);
    final formIndex = _asInt(m['form']);
    var form = (formIndex != null &&
            formIndex >= 0 &&
            formIndex < PetForm.values.length)
        ? PetForm.values[formIndex]
        : PetForm.normal;
    final until = m['formUntilDate'];
    final validUntil =
        (until is String && DateTime.tryParse(until) != null) ? until : null;
    // 期限が読めない変身は、ずっと変身したままにならないよう通常の姿に戻す
    if (form != PetForm.normal && validUntil == null) form = PetForm.normal;
    return Pet(
      id: (id is String && id.isNotEmpty) ? id : d.id,
      name: (name is String && name.isNotEmpty) ? name : d.name,
      exp: safeExp,
      stage: stage,
      form: form,
      formUntilDate: form == PetForm.normal ? null : validUntil,
    );
  }

  // --- Inventory ---

  Future<void> saveInventory(List<InventoryItem> items) async {
    final jsonList = items.map((item) => item.toJson()).toList();
    await _prefs.setString(_inventoryKey, jsonEncode(jsonList));
  }

  List<InventoryItem> loadInventory() {
    final raw = _raw(_inventoryKey);
    if (raw == null) return [];
    Object? decoded;
    try {
      decoded = _decode(raw);
      final list = decoded as List;
      return list
          .map((e) => InventoryItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      _reportCorrupt(_inventoryKey, raw, e);
      if (decoded is! List) return [];
      // 読める食材だけ残す
      final items = <InventoryItem>[];
      for (final e in decoded) {
        if (e is! Map) continue;
        final foodId = e['foodId'];
        final count = _asInt(e['count']);
        if (foodId is String && foodId.isNotEmpty && count != null && count > 0) {
          items.add(InventoryItem(foodId: foodId, count: count));
        }
      }
      return items;
    }
  }

  // --- DailyRewardState ---

  Future<void> saveRewardState(DailyRewardState state) async {
    await _prefs.setString(_rewardStateKey, jsonEncode(state.toJson()));
  }

  DailyRewardState loadRewardState() {
    final raw = _raw(_rewardStateKey);
    if (raw == null) return DailyRewardState.today();
    DailyRewardState state;
    Object? decoded;
    try {
      decoded = _decode(raw);
      state = DailyRewardState.fromJson(decoded as Map<String, dynamic>);
    } catch (e) {
      _reportCorrupt(_rewardStateKey, raw, e);
      if (decoded is! Map || !_isDateString(decoded['date'])) {
        // 日付が読めなければ、今日はまだ何も受け取っていない扱い
        // （受け取り済みが消える＝もう一度受け取れる側に倒す。26 §9 の R1 と同じ考え方）
        return DailyRewardState.today();
      }
      final ids = decoded['claimedRewardIds'];
      state = DailyRewardState(
        date: decoded['date'] as String,
        claimedRewardIds:
            ids is List ? ids.whereType<String>().toList() : const [],
      );
    }
    // 日付が変わっていたらリセット
    if (!state.isToday) return DailyRewardState.today();
    return state;
  }

  // --- Onboarding ---

  Future<void> setOnboardingCompleted(bool completed) async {
    await _prefs.setBool(_onboardingKey, completed);
  }

  bool isOnboardingCompleted() {
    return _loadBool(_onboardingKey);
  }

  // --- Intro ---

  Future<void> setIntroShown(bool shown) async {
    await _prefs.setBool(_introShownKey, shown);
  }

  bool isIntroShown() {
    return _loadBool(_introShownKey);
  }

  // --- Last Fed At ---

  Future<void> saveLastFedAt(DateTime time) async {
    await _prefs.setString(_lastFedAtKey, time.toIso8601String());
  }

  DateTime? loadLastFedAt() {
    final raw = _raw(_lastFedAtKey);
    if (raw == null) return null;
    final parsed = raw is String ? DateTime.tryParse(raw) : null;
    if (parsed == null) {
      _reportCorrupt(_lastFedAtKey, raw, const FormatException('日時として読めません'));
    }
    return parsed;
  }

  // --- Streak ---

  Future<void> saveStreak(StreakState state) async {
    await _prefs.setString(_streakKey, jsonEncode(state.toJson()));
  }

  StreakState loadStreak() {
    final raw = _raw(_streakKey);
    if (raw == null) return const StreakState();
    Object? decoded;
    try {
      decoded = _decode(raw);
      return StreakState.fromJson(decoded as Map<String, dynamic>);
    } catch (e) {
      _reportCorrupt(_streakKey, raw, e);
      if (decoded is! Map) return const StreakState();
      final streak = _asInt(decoded['currentStreak']);
      final last = decoded['lastSuccessDate'];
      final b3 = decoded['bonusClaimed3'];
      final b7 = decoded['bonusClaimed7'];
      return StreakState(
        currentStreak: (streak != null && streak >= 0) ? streak : 0,
        lastSuccessDate: _isDateString(last) ? last as String : '',
        // ボーナスの受け取り状態が読めず、既に条件を満たしている日数なら
        // 「受け取り済み」として扱う（二重付与を防ぐ）
        bonusClaimed3: b3 is bool ? b3 : (streak ?? 0) >= 3,
        bonusClaimed7: b7 is bool ? b7 : (streak ?? 0) >= 7,
      );
    }
  }

  // --- Step Snapshot (総歩数) ---

  /// 総歩数を取得
  int loadLifetimeSteps() => _loadNonNegativeInt(_lifetimeStepsKey);

  /// 0 以上の整数を読む。型違いでも整数として読めれば使う（記録はする）。
  int _loadNonNegativeInt(String key) {
    final raw = _raw(key);
    if (raw == null) return 0;
    if (raw is int && raw >= 0) return raw;
    final v = _asInt(raw);
    _reportCorrupt(key, raw, FormatException('整数ではありません: $raw'));
    return (v != null && v >= 0) ? v : 0;
  }

  bool _loadBool(String key) {
    final raw = _raw(key);
    if (raw == null) return false;
    if (raw is bool) return raw;
    _reportCorrupt(key, raw, FormatException('真偽値ではありません: $raw'));
    return raw == 'true';
  }

  /// 総歩数を保存
  Future<void> saveLifetimeSteps(int total) async {
    await _prefs.setInt(_lifetimeStepsKey, total);
  }

  /// 日次スナップショットの日付 (yyyy-MM-dd)
  String? loadSnapshotDate() {
    final raw = _raw(_snapshotDateKey);
    if (raw == null) return null;
    if (_isDateString(raw)) return raw as String;
    _reportCorrupt(_snapshotDateKey, raw, FormatException('日付ではありません: $raw'));
    return null;
  }

  /// 日次スナップショットの歩数値
  int loadSnapshotValue() => _loadNonNegativeInt(_snapshotValueKey);

  /// 日次スナップショットを保存
  Future<void> saveSnapshot(String date, int steps) async {
    await _prefs.setString(_snapshotDateKey, date);
    await _prefs.setInt(_snapshotValueKey, steps);
  }

  // --- Reset ---

  /// ゲームデータを全初期化する。
  ///
  /// 以下は **残す**（再表示しない）:
  /// - オンボーディング完了フラグ (_onboardingKey)
  /// - イントロ表示済みフラグ (_introShownKey)
  /// - 広告ブートストラップフラグ (ads_bootstrap_done)
  /// - 控えの作成済みの印 ([legacyBackupDoneKey])：初期化後のデータで控えを作り直さないため
  ///
  /// 以下は **消す**（ユーザーが初期化を選んだため、古いゲームデータを端末に残さない）:
  /// - 壊れた元データの退避 (`corrupt_*`)
  /// - アップデート前の控え (`backup_v1_*`)
  Future<void> resetAll() async {
    for (final key in gameDataKeys) {
      await _prefs.remove(key);
    }
    final extra = _prefs
        .getKeys()
        .where((k) =>
            (k.startsWith(corruptPrefix) || k.startsWith(legacyBackupPrefix)) &&
            k != legacyBackupDoneKey)
        .toList();
    for (final key in extra) {
      await _prefs.remove(key);
    }
    _issues.clear();
  }
}
