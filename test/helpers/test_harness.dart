import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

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
