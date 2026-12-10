import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/app_startup.dart';
import 'package:walk_pet/data/db/storage_bootstrap.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../db/db_test_support.dart';

import 'fake_health_repository.dart';

/// テスト用の SharedPreferences を、指定した初期値で用意する。
Future<SharedPreferences> preparePrefs([
  Map<String, Object> values = const {},
]) async {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

/// 本番と同じ Provider 構成で、保存先とヘルスケアだけを差し替えたコンテナ。
ProviderContainer createContainer({
  required SharedPreferences prefs,
  required FakeHealthRepository health,
}) {
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      healthRepositoryProvider.overrideWithValue(health),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// SQLite で動くコンテナ（Phase 1b）。本番の起動処理（[AppStartup]）と同じく、
/// 旧データ（[prefs]）からの移行も行う。[locations] を同じにして呼び直すと「再起動」になる
/// （前のコンテナの DB は [closeDbContainer] で閉じておく）。
Future<ProviderContainer> createDbContainer({
  required SharedPreferences prefs,
  required FakeHealthRepository health,
  required StorageLocations locations,
  List<Override> overrides = const [],
}) async {
  final r = await AppStartup.run(
    prefs: prefs,
    factory: testDbFactory,
    locate: () async => locations,
  );
  expect(r.mode, StorageMode.database, reason: r.reason);
  final store = r.store! as DbGameStore;
  addTearDown(() async {
    try {
      await store.db.close();
    } catch (_) {}
  });
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      healthRepositoryProvider.overrideWithValue(health),
      gameStoreProvider.overrideWithValue(store),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// SQLite のコンテナを閉じる（アプリの終了・強制終了の後の再起動の前に）
Future<void> closeDbContainer(ProviderContainer c) async {
  final store = c.read(gameStoreProvider) as DbGameStore;
  c.dispose();
  await store.db.close();
}

/// 広告 SDK（google_mobile_ads）のプラットフォーム呼び出しを、
/// 何もしない成功応答に置き換える（ウィジェットテスト用）。
void mockAdsPlatformChannel() {
  const channelName = 'plugins.flutter.io/google_mobile_ads';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMessageHandler(
    channelName,
    (message) async => const StandardMethodCodec().encodeSuccessEnvelope(null),
  );
  addTearDown(() => messenger.setMockMessageHandler(channelName, null));
}
