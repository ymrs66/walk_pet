import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'data/datasources/local_datasource.dart';
import 'presentation/providers/providers.dart';
import 'presentation/screens/onboarding_screen.dart';
import 'presentation/screens/title_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 縦固定
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);

  final prefs = await SharedPreferences.getInstance();

  // アップデート前の保存データの控えを1回だけ作る（Phase 1a 手順4）。
  // 失敗しても起動は続ける。
  try {
    await LocalDatasource(prefs).ensureLegacyBackup();
  } catch (e) {
    debugPrint('[main] 保存データの控えの作成に失敗: $e');
  }

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
      child: const WalkPetApp(),
    ),
  );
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
      home: onboardingCompleted
          // 起動した時点で案内が済んでいれば（2回目以降）、タイトルから自動でホームへ（手順12）
          ? TitleScreen(
              autoAdvance: ref.read(onboardingCompletedAtLaunchProvider),
            )
          : const OnboardingScreen(),
    );
  }
}
