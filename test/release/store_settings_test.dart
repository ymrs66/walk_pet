// 正式公開の前に直した、OS の設定ファイルの中身（報告書 134）。
// ビルドは通ってしまうが、欠けると許可が求められない・ポリシーが開けない・言語が英語になる物だけ
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final manifest = File(
    'android/app/src/main/AndroidManifest.xml',
  ).readAsStringSync();

  String block(String tag, String name) => RegExp(
    '<$tag\\s[^>]*android:name="$name"[\\s\\S]*?</$tag>',
  ).firstMatch(manifest)!.group(0)!;

  test('Android 13 以前：Health Connect の許可に要る宣言が、開ける画面にある', () {
    final a = block('activity', r'\.PermissionsRationaleActivity');
    expect(a, contains('androidx.health.ACTION_SHOW_PERMISSIONS_RATIONALE'));
    expect(a, contains('android:exported="true"'));
  });

  test('Android 14 以降：同じ画面が開く。ほかのアプリからは呼べない', () {
    final a = block('activity-alias', 'ViewPermissionUsageActivity');
    expect(a, contains('android:targetActivity=".PermissionsRationaleActivity"'));
    expect(a, contains('android.permission.START_VIEW_PERMISSION_USAGE'));
    expect(a, contains('android.intent.action.VIEW_PERMISSION_USAGE'));
    expect(a, contains('android.intent.category.HEALTH_PERMISSIONS'));
  });

  test('開くポリシーは、アプリの設定から開く物と同じ', () {
    const url = 'https://walkpet.jp/privacy.html';
    for (final f in [
      'android/app/src/main/kotlin/com/ymdev/walk_pet/PermissionsRationaleActivity.kt',
      'lib/presentation/widgets/home/home_dialogs.dart',
    ]) {
      expect(File(f).readAsStringSync(), contains(url), reason: f);
    }
  });

  test('iOS：対応言語は日本語・アプリ名は「あるくペット」', () {
    final project = File(
      'ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    expect(project, contains('developmentRegion = ja;'));
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(
      plist,
      matches(
        RegExp(
          r'<key>CFBundleLocalizations</key>\s*<array>\s*<string>ja</string>\s*</array>',
        ),
      ),
    );
    expect(
      plist,
      matches(
        RegExp(r'<key>CFBundleDisplayName</key>\s*<string>あるくペット</string>'),
      ),
    );
  });
}
