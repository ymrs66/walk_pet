// ホーム画面の部品（Phase 1a 手順7で home_screen.dart から分割。表示・動作は変更なし）
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../data/models/health_permission_status.dart';
import '../../providers/providers.dart';

// =============================================================
// Permission Request Section — 歩数データの許可を促す
// =============================================================

class PermissionRequestSection extends ConsumerWidget {
  final HealthPermissionStatus status;
  final bool isRequesting;
  final VoidCallback onRequest;
  final VoidCallback onSkip;

  const PermissionRequestSection({
    super.key,
    required this.status,
    required this.isRequesting,
    required this.onRequest,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // リクエスト中 → ローディング表示
    if (isRequesting) {
      return Card(
        elevation: 2,
        color: const Color(0xFFFFF8E1),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const SizedBox(
                width: 32,
                height: 32,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
              const SizedBox(height: 16),
              Text(
                '権限を確認しています…',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Colors.brown.shade600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '表示されるダイアログで許可してください',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade500),
              ),
            ],
          ),
        ),
      );
    }

    // unavailable (Health Connect 未導入等)
    if (status == HealthPermissionStatus.unavailable) {
      // Android: Health Connect インストール / 起動導線
      if (Platform.isAndroid) {
        return Card(
          elevation: 2,
          color: Colors.orange.shade50,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                const Icon(
                  Icons.health_and_safety,
                  size: 36,
                  color: Colors.orange,
                ),
                const SizedBox(height: 10),
                const Text(
                  'この端末では Health Connect の\n設定が必要です',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Text(
                  'Health Connect をインストールして、\n歩数へのアクセスを許可してください。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.grey.shade600,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  onPressed: () {
                    ref
                        .read(healthPermissionProvider.notifier)
                        .installHealthConnect();
                  },
                  icon: const Icon(Icons.download, size: 18),
                  label: const Text('Health Connect をインストール'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    ref
                        .read(healthPermissionProvider.notifier)
                        .openHealthConnect();
                  },
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Health Connect を開く'),
                ),
                const SizedBox(height: 8),
                Text(
                  'インストール後、このアプリに戻って\n「許可する」を押してください',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade400),
                ),
              ],
            ),
          ),
        );
      }
      // iOS: 既存の非対応端末メッセージ
      return Card(
        elevation: 2,
        color: Colors.orange.shade50,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              const Icon(Icons.phone_android, size: 36, color: Colors.orange),
              const SizedBox(height: 10),
              const Text(
                '健康データを利用できません',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                '歩数機能が使えない端末の可能性があります。\n歩数なしでもアプリは遊べます。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
      );
    }

    // updateRequired (Health Connect 更新が必要)
    if (status == HealthPermissionStatus.updateRequired) {
      return Card(
        elevation: 2,
        color: Colors.blue.shade50,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              const Icon(Icons.system_update, size: 36, color: Colors.blue),
              const SizedBox(height: 10),
              const Text(
                'Health Connect の更新が必要です',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                'Google Play Store から Health Connect を\n最新版に更新してください。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.grey.shade600,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: () {
                  ref
                      .read(healthPermissionProvider.notifier)
                      .installHealthConnect();
                },
                icon: const Icon(Icons.update, size: 18),
                label: const Text('Play Store で更新'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '更新後、このアプリに戻って\n「許可する」を押してください',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: Colors.grey.shade400),
              ),
            ],
          ),
        ),
      );
    }

    // permanentlyDenied (Android: 権限ダイアログ再表示不可)
    if (status == HealthPermissionStatus.permanentlyDenied) {
      return Card(
        elevation: 2,
        color: Colors.red.shade50,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Icon(Icons.block, size: 36, color: Colors.red.shade400),
              const SizedBox(height: 10),
              const Text(
                '権限ダイアログが再表示されません',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                'この端末では権限ダイアログが\n再表示されない設定になっています。\n'
                'アプリ設定または Health Connect から\n歩数の許可を行ってください。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.grey.shade600,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: () {
                  ref.read(healthPermissionProvider.notifier).openAppSettings();
                },
                icon: const Icon(Icons.settings, size: 18),
                label: const Text('アプリ設定を開く'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.deepOrange,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  ref
                      .read(healthPermissionProvider.notifier)
                      .openHealthConnect();
                },
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('Health Connect を開く'),
              ),
              const SizedBox(height: 8),
              Text(
                '設定後、このアプリに戻ると\n自動的に反映されます',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: Colors.grey.shade400),
              ),
            ],
          ),
        ),
      );
    }

    // error
    if (status == HealthPermissionStatus.error) {
      return Card(
        elevation: 2,
        color: Colors.grey.shade50,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Icon(Icons.cloud_off, size: 36, color: Colors.grey.shade400),
              const SizedBox(height: 10),
              const Text(
                '歩数データを取得できませんでした',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                'しばらくしてからもう一度お試しください。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: onRequest,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('もう一度許可する'),
              ),
              // Android: Health Connect を開くボタンを追加
              if (Platform.isAndroid) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    ref
                        .read(healthPermissionProvider.notifier)
                        .openHealthConnect();
                  },
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Health Connect を開く'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    // denied / unknown 以外 → 許可を促す
    return Card(
      elevation: 2,
      color: const Color(0xFFFFF8E1), // あたたかいイエロー
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            const Text('🚶', style: TextStyle(fontSize: 36)),
            const SizedBox(height: 10),
            const Text(
              '歩数データを使うと、\nペットが成長します',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              '端末の歩数データを使って、散歩量に\n応じてペットの状態が変化します。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: Colors.brown.shade400,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: onRequest,
              icon: const Icon(Icons.favorite, size: 18),
              label: const Text('許可する'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
              ),
            ),
            // Android denied: Health Connect を開く追加ボタン
            if (Platform.isAndroid &&
                status == HealthPermissionStatus.denied) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  ref
                      .read(healthPermissionProvider.notifier)
                      .openHealthConnect();
                },
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('Health Connect を開く'),
              ),
            ],
            const SizedBox(height: 8),
            TextButton(
              onPressed: onSkip,
              child: Text(
                'あとで',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade500),
              ),
            ),
            Text(
              Platform.isAndroid
                  ? 'Health Connect で歩数の権限を\n許可すると歩数が反映されます'
                  : 'ヘルスケアの権限が有効になると\n歩数が反映されます',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade400),
            ),
          ],
        ),
      ),
    );
  }
}

/// 許可の結果ごとのお知らせ（文言は v1.0.3 のまま）
({String text, Duration duration})? permissionResultMessage(
  HealthPermissionStatus result,
) {
  switch (result) {
    case HealthPermissionStatus.granted:
      return (text: '✓ 歩数データの利用が許可されました', duration: const Duration(seconds: 2));
    case HealthPermissionStatus.denied:
      return (
        text: '権限が許可されませんでした。再度お試しください',
        duration: const Duration(seconds: 3),
      );
    case HealthPermissionStatus.permanentlyDenied:
      return (
        text:
            'この端末では権限ダイアログが再表示されません。\n'
            'アプリ設定または Health Connect 側で許可してください',
        duration: const Duration(seconds: 5),
      );
    case HealthPermissionStatus.unavailable:
      return (
        text: 'Health Connect の利用準備が必要です',
        duration: const Duration(seconds: 3),
      );
    case HealthPermissionStatus.updateRequired:
      return (
        text: 'Health Connect の更新が必要です',
        duration: const Duration(seconds: 3),
      );
    case HealthPermissionStatus.error:
      return (text: '権限確認中にエラーが発生しました', duration: const Duration(seconds: 3));
    case HealthPermissionStatus.requested:
      // iOS：許可されたかはアプリからは分からないため「許可されました」とは言わない
      return (text: '✓ ヘルスケアの設定が完了しました', duration: const Duration(seconds: 2));
    case HealthPermissionStatus.unknown:
    case HealthPermissionStatus.notDetermined:
      return null;
  }
}
