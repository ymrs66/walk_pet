import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'app_startup.dart';
import 'core/config/build_flags.dart';
import 'data/datasources/local_datasource.dart';
import 'data/db/dev_sandbox.dart';
import 'data/db/storage_bootstrap.dart';
import 'data/db/storage_locations.dart';
import 'data/db/transfer_file.dart';
import 'data/store/db_game_store.dart';
import 'data/store/legacy_game_store.dart';
import 'presentation/providers/ad_providers.dart';
import 'presentation/providers/providers.dart';
import 'presentation/screens/onboarding_screen.dart';
import 'presentation/screens/recovery_screen.dart';
import 'presentation/screens/title_screen.dart';
import 'presentation/widgets/reduced_motion.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 縦固定
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  final prefs = await SharedPreferences.getInstance();

  // アップデート前の保存データの控えを1回だけ作る（Phase 1a 手順4）。
  // 失敗しても起動は続ける。
  try {
    await LocalDatasource(prefs).ensureLegacyBackup();
  } catch (e) {
    debugPrint('[main] 保存データの控えの作成に失敗: $e');
  }

  runApp(AppRoot(prefs: prefs, startup: await _startStorage(prefs)));
}

/// 保存先（SQLite）の準備。Phase 1b
Future<StartupResult> _startStorage(SharedPreferences prefs) async {
  final r = await AppStartup.run(
    prefs: prefs,
    factory: databaseFactory,
    locate: _locateStorage,
  );
  debugPrint('[main] 保存先: ${r.mode}（${r.reason}）${r.elapsed.inMilliseconds}ms');
  return r;
}

/// 保存先を決める。iOS は、DB を開く前にゲーム用 DB のフォルダごと
/// バックアップの対象外にする（できなければ DB を使わない：[GameDataBackup]）
Future<StorageLocations> _locateStorage() async {
  final loc = await PlatformStorageLocations.resolve();
  return GameDataBackup.requireGameDirExcluded(loc);
}

/// 保存先の準備の結果で、ゲームか復旧の画面を出す
class AppRoot extends StatefulWidget {
  const AppRoot({super.key, required this.prefs, required this.startup});

  final SharedPreferences prefs;
  final StartupResult startup;

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> with WidgetsBindingObserver {
  late StartupResult _startup = widget.startup;
  int _generation = 0;

  /// 開発用データの保存先（デバッグビルドの開発メニューから切り替えたときだけ）
  DbGameStore? _sandbox;

  @override
  void initState() {
    super.initState();
    DevSandbox.active.addListener(_onSandboxChanged);
    WidgetsBinding.instance.addObserver(this);
    _exportTransfer();
  }

  @override
  void dispose() {
    DevSandbox.active.removeListener(_onSandboxChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 機種変更の引き継ぎ用のファイル（案D）を、アプリを離れるときに書き出す。
  /// 開発用データは入れない（いつも、ふだんの保存データから作る）
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _exportTransfer();
  }

  TransferFile? _transfer;

  void _exportTransfer() {
    final path = _startup.locations?.transferPath;
    final store = _startup.store;
    if (path == null || store is! DbGameStore) return;
    (_transfer ??= TransferFile(path)).export(store.db);
  }

  Future<void> _onSandboxChanged() async {
    final on = DevSandbox.active.value;
    final loc = _startup.locations;
    if (!BuildFlags.devTools || loc == null) return;
    if (on && _sandbox == null) {
      final store = await DevSandbox.open(databaseFactory, loc);
      // 開発用データ（仮想の歩数など）もバックアップしない。内部テスト版では
      // 親のフォルダごと対象外になっているが、ここでも確かめ、できなければ使わない
      // iOS だけ（Android にはこの属性がない。exclude は常に false を返すため、
      // ここで確かめると Android の内部テスト版で開発用データが開けなくなる）
      if (BuildFlags.internalTest && Platform.isIOS) {
        final ok = await GameDataBackup.exclude([
          p.dirname(DevSandbox.locationsFor(loc).gameDbPath),
        ]);
        if (!ok) {
          debugPrint('[main] 開発用データをバックアップの対象外にできない → 使わない');
          await store.db.close();
          DevSandbox.active.value = false;
          return;
        }
      }
      if (!mounted) return;
      setState(() {
        _sandbox = store;
        _generation++;
      });
    } else if (!on && _sandbox != null) {
      final old = _sandbox!;
      setState(() {
        _sandbox = null;
        _generation++;
      });
      await old.db.close();
    }
  }

  Future<void> _retry() async {
    final r = await _startStorage(widget.prefs);
    if (mounted) {
      setState(() {
        _startup = r;
        _generation++;
      });
      _exportTransfer();
    }
  }

  Future<void> _restartFromLegacy() async {
    await StorageBootstrap.restartFromLegacy(
      locations: _startup.locations!,
      prefs: widget.prefs,
    );
    await _retry();
  }

  @override
  Widget build(BuildContext context) {
    if (_startup.mode == StorageMode.recovery) {
      return MaterialApp(
        title: 'あるくペット',
        debugShowCheckedModeBanner: false,
        home: RecoveryScreen(
          onRetry: _retry,
          hasLegacyData: _startup.hasLegacyData,
          onRestartFromLegacy: _startup.canRestartFromLegacy
              ? _restartFromLegacy
              : null,
        ),
      );
    }
    return ProviderScope(
      key: ValueKey(_generation),
      overrides: [
        sharedPreferencesProvider.overrideWithValue(widget.prefs),
        if (_sandbox != null)
          gameStoreProvider.overrideWithValue(_sandbox!)
        else if (_startup.store != null)
          gameStoreProvider.overrideWithValue(_startup.store!)
        else
          // 旧データのまま動く：新しい歩数はバックアップ対象の場所に保存しない
          gameStoreProvider.overrideWith(
            (ref) => LegacyGameStore(
              ref.watch(localDatasourceProvider),
              ref.watch(rewardedAdLimiterProvider),
              repository: ref.watch(gameRepositoryProvider),
              storesStepHistory: false,
            ),
          ),
      ],
      child: const WalkPetApp(),
    );
  }
}

class WalkPetApp extends ConsumerWidget {
  const WalkPetApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onboardingCompleted = ref.watch(onboardingCompletedProvider);

    return MaterialApp(
      title: 'あるくペット',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF66BB6A),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFFE8F5E9),
          foregroundColor: Color(0xFF2E7D32),
          elevation: 0,
        ),
        scaffoldBackgroundColor: const Color(0xFFFAFFF5),
        cardTheme: CardThemeData(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      // 操作時間（全画面広告の条件）を数える。触れた場所や内容は見ない
      builder: (context, child) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => ref.read(adUsageTrackerProvider).touch(),
        child: ReducedMotionScope(child: child!),
      ),
      home: onboardingCompleted
          // 起動した時点で案内が済んでいれば（2回目以降）、タイトルから自動でホームへ（手順12）
          ? TitleScreen(
              autoAdvance: ref.read(onboardingCompletedAtLaunchProvider),
            )
          : const OnboardingScreen(),
    );
  }
}
