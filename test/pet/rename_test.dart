// Phase 1a 手順9：ペットの名前の変更
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/models/health_permission_status.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/domain/services/pet_name.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/screens/home_screen.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  late FakeClock clock;
  setUp(() => clock = FakeClock(DateTime(2026, 12, 9, 10))..install());
  tearDown(() => clock.uninstall());

  group('名前のルール（PetName.normalize）', () {
    test('日本語・英語・絵文字はそのまま', () {
      expect(PetName.normalize('もちこ'), 'もちこ');
      expect(PetName.normalize('Mochi'), 'Mochi');
      expect(PetName.normalize('🐥ぴーちゃん'), '🐥ぴーちゃん');
    });

    test('前後の空白（全角を含む）・改行を取り除く', () {
      expect(PetName.normalize('  もちこ　'), 'もちこ');
      expect(PetName.normalize('もち\nこ'), 'もち こ');
    });

    test('空欄・空白だけ → デフォルト名「ぴよすけ」', () {
      expect(PetName.normalize(''), 'ぴよすけ');
      expect(PetName.normalize('   '), 'ぴよすけ');
      expect(PetName.normalize('　　'), 'ぴよすけ');
      expect(PetName.normalize('\n'), 'ぴよすけ');
    });

    test('10文字までは残し、11文字目以降は切る（見た目の文字数で数える）', () {
      expect(PetName.normalize('あいうえおかきくけこ'), 'あいうえおかきくけこ');
      expect(PetName.normalize('あいうえおかきくけこさ'), 'あいうえおかきくけこ');
      // 結合絵文字（家族）と国旗は、それぞれ1文字
      const family = '👨‍👩‍👧';
      final ten = List.filled(10, family).join();
      expect(PetName.lengthOf(ten), 10);
      expect(PetName.normalize('$ten🇯🇵'), ten);
    });
  });

  group('名前の変更と保存', () {
    late FakeHealthRepository health;
    late SharedPreferences prefs;
    late ProviderContainer c;

    Future<void> launch([Map<String, Object> values = const {}]) async {
      prefs = await preparePrefs(values);
      c = createContainer(prefs: prefs, health: health);
    }

    void relaunch() => c = createContainer(prefs: prefs, health: health);

    setUp(() async {
      health = FakeHealthRepository(steps: 0);
      await launch({
        'pet_data': jsonEncode({
          'id': 'pet_001',
          'name': 'ぴよすけ',
          'exp': 7,
          'stage': 1,
          'form': 1,
          'formUntilDate': '2026-12-11T09:00:00.000',
        }),
        'inventory_data': jsonEncode([
          {'foodId': 'kinomi', 'count': 2},
        ]),
      });
    });

    test('名前だけが変わり、EXP・段階・変身・期限・在庫は変わらない', () async {
      await c.read(gameActionsProvider).renamePet('もちこ');
      final pet = c.read(petProvider);
      expect(pet.name, 'もちこ');
      expect(pet.exp, 7);
      expect(pet.stage, PetStage.stage2);
      expect(pet.form, PetForm.fairy);
      expect(pet.formUntilDate, '2026-12-11T09:00:00.000');
      expect(c.read(inventoryProvider).single.count, 2);
    });

    test('保存済みの段階が EXP と合わない古いデータでも、段階を変えない', () async {
      await launch({
        'pet_data': jsonEncode({
          'id': 'pet_001',
          'name': 'ぴよすけ',
          'exp': 2,
          'stage': 2,
        }),
      });
      await c.read(gameActionsProvider).renamePet('もちこ');
      expect(c.read(petProvider).stage, PetStage.stage3);
    });

    test('再起動しても名前が残る（既存の pet_data.name に保存、形式は同じ）', () async {
      await c.read(gameActionsProvider).renamePet('Mochi🍡');
      relaunch();
      expect(c.read(petProvider).name, 'Mochi🍡');
      final json = jsonDecode(prefs.getString('pet_data')!) as Map;
      expect(json.keys.toSet(), {
        'id',
        'name',
        'exp',
        'stage',
        'form',
        'formUntilDate',
      });
      expect(json['name'], 'Mochi🍡');
    });

    test('何度でも変えられる。空にするとデフォルト名に戻る', () async {
      final a = c.read(gameActionsProvider);
      await a.renamePet('いち');
      await a.renamePet('に');
      await a.renamePet('さん');
      expect(c.read(petProvider).name, 'さん');
      expect(await a.renamePet('  '), 'ぴよすけ');
      expect(c.read(petProvider).name, 'ぴよすけ');
    });

    group('ほかの更新との重なり', () {
      test('ごはんと名前の変更を同時に行っても、両方が残る', () async {
        await Future.wait([
          c.read(gameActionsProvider).feedPet('kinomi'),
          c.read(gameActionsProvider).renamePet('もちこ'),
        ]);
        relaunch();
        final pet = c.read(petProvider);
        expect(pet.name, 'もちこ');
        expect(pet.exp, 8);
        expect(c.read(inventoryProvider).single.count, 1);
      });

      test('名前の変更を先に始めても、ごはんの EXP が失われない', () async {
        await Future.wait([
          c.read(gameActionsProvider).renamePet('もちこ'),
          c.read(gameActionsProvider).feedPet('kinomi'),
          c.read(gameActionsProvider).feedPet('kinomi'),
        ]);
        relaunch();
        expect(c.read(petProvider).name, 'もちこ');
        expect(c.read(petProvider).exp, 9);
      });

      test('ふしぎな木の実の変身と同時でも、名前と変身の両方が残る', () async {
        await launch({
          'pet_data': jsonEncode({
            'id': 'pet_001',
            'name': 'ぴよすけ',
            'exp': 3,
            'stage': 0,
          }),
          'inventory_data': jsonEncode([
            {'foodId': 'mystery_berry', 'count': 1},
          ]),
        });
        await Future.wait([
          c.read(gameActionsProvider).feedPet('mystery_berry'),
          c.read(gameActionsProvider).renamePet('もちこ'),
        ]);
        relaunch();
        expect(c.read(petProvider).name, 'もちこ');
        expect(c.read(petProvider).isTransformed, isTrue);
        expect(c.read(petProvider).exp, 3);
      });

      test('同期（変身の期限切れで元に戻る）と同時でも、名前が残る', () async {
        clock.setTo(DateTime(2026, 12, 12)); // 期限切れ
        health.permissionStatus = HealthPermissionStatus.granted;
        await Future.wait([
          c.read(gameActionsProvider).sync(SyncReason.launch),
          c.read(gameActionsProvider).renamePet('もちこ'),
        ]);
        relaunch();
        expect(c.read(petProvider).name, 'もちこ');
        expect(c.read(petProvider).isTransformed, isFalse);
        expect(c.read(petProvider).exp, 7);
      });
    });
  });

  group('ホーム画面の操作', () {
    Future<SharedPreferences> pumpHome(
      WidgetTester tester, {
      Size size = const Size(430, 2400),
      double textScale = 1.0,
    }) async {
      mockAdsPlatformChannel();
      final prefs = await preparePrefs({
        'onboarding_completed': true,
        'intro_shown': true,
        'pet_data': jsonEncode({
          'id': 'pet_001',
          'name': 'ぴよすけ',
          'exp': 6,
          'stage': 1,
        }),
      });
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            // Phase 2a：ホームは新しいゲーム画面になった。この試験は旧ホーム
            // （比較用に残す画面）の表示と操作を確かめる（新しいホームは test/phase2）
            useOldHomeProvider.overrideWith((ref) => true),
            healthRepositoryProvider.overrideWithValue(
              FakeHealthRepository(steps: 1200),
            ),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: const HomeScreen(),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      // Phase 1c：1,200 歩のおみやげが自動で届き、ダイアログが出る → 閉じてから操作する
      if (find.text('やったー！').evaluate().isNotEmpty) {
        await tester.tap(find.text('やったー！'));
        await tester.pump(const Duration(milliseconds: 300));
      }
      return prefs;
    }

    Future<void> openDialog(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('pet_name_button')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('なまえをかえる'), findsOneWidget);
    }

    testWidgets('名前の横に鉛筆アイコンがあり、タップで変更できる', (tester) async {
      final prefs = await pumpHome(tester);
      expect(find.byIcon(Icons.edit), findsOneWidget);
      await openDialog(tester);
      await tester.enterText(find.byKey(const Key('rename_field')), 'もちこ');
      await tester.tap(find.byKey(const Key('rename_ok')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('もちこ'), findsOneWidget);
      expect(find.text('なまえを「もちこ」にしました'), findsOneWidget);
      expect(jsonDecode(prefs.getString('pet_data')!)['name'], 'もちこ');
      expect(jsonDecode(prefs.getString('pet_data')!)['exp'], 6);
    });

    testWidgets('キャンセルすると変わらない', (tester) async {
      final prefs = await pumpHome(tester);
      await openDialog(tester);
      await tester.enterText(find.byKey(const Key('rename_field')), 'もちこ');
      await tester.tap(find.text('キャンセル'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('ぴよすけ'), findsOneWidget);
      expect(jsonDecode(prefs.getString('pet_data')!)['name'], 'ぴよすけ');
    });

    testWidgets('空にして決定するとデフォルト名に戻る', (tester) async {
      await pumpHome(tester);
      await openDialog(tester);
      await tester.enterText(find.byKey(const Key('rename_field')), '   ');
      await tester.tap(find.byKey(const Key('rename_ok')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('ぴよすけ'), findsOneWidget);
    });

    testWidgets('入力欄は10文字までしか入らない', (tester) async {
      await pumpHome(tester);
      await openDialog(tester);
      await tester.enterText(
        find.byKey(const Key('rename_field')),
        'あいうえおかきくけこさしす',
      );
      await tester.pump();
      final field = tester.widget<TextField>(
        find.byKey(const Key('rename_field')),
      );
      expect(field.controller!.text, 'あいうえおかきくけこ');
    });

    testWidgets('小さい画面・大きい文字でも、10文字の名前ではみ出さない', (tester) async {
      await pumpHome(tester, size: const Size(320, 2400), textScale: 1.5);
      await openDialog(tester);
      await tester.enterText(
        find.byKey(const Key('rename_field')),
        'ＷＷＷＷＷＷＷＷＷＷ',
      );
      await tester.tap(find.byKey(const Key('rename_ok')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('ＷＷＷＷＷＷＷＷＷＷ'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
