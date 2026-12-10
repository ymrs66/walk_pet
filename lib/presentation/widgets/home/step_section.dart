// ホーム画面の部品（Phase 1a 手順7で home_screen.dart から分割。表示・動作は変更なし）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../data/models/health_permission_status.dart';
import '../../../data/models/step_state.dart' as models;
import '../../../data/models/streak_state.dart';
import '../../../domain/services/step_sync_coordinator.dart';
import '../../providers/providers.dart';

// =============================================================
// Step Section
// =============================================================

/// iOS で0歩のときの案内（許可の状態をアプリから判定できないため）
const iosZeroStepsHint =
    '歩いても0歩のままのときは、ヘルスケアアプリで'
    '「あるくペット」の「歩数」の読み取りが'
    'オンになっているか確認してください';

/// iOS：許可をもう一度求め、読めそうなら歩数を取り直す（総合レビューで追加）
Future<void> retryIosPermission(WidgetRef ref) async {
  try {
    final result =
        await ref.read(healthPermissionProvider.notifier).request();
    if (result.canReadSteps) {
      await ref.read(gameActionsProvider).sync(SyncReason.manual);
    }
  } catch (e) {
    debugPrint('[HomeScreen] 許可の再確認に失敗: $e');
  }
}

class StepSection extends ConsumerWidget {
  final AsyncValue<models.StepState> stepAsync;
  final StreakState streak;
  final int totalSteps;

  /// 合計歩数を数え直した日（機種変更・復元、歩数の記録の削除の後。報告書61 H1）
  final String? totalSince;

  const StepSection({
    super.key,
    required this.stepAsync,
    required this.streak,
    required this.totalSteps,
    this.totalSince,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      elevation: 2,
      color: const Color(0xFFE8F5E9),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: const BoxDecoration(
                    color: Color(0xFFC8E6C9),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.directions_walk,
                    size: 28,
                    color: Colors.green.shade700,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'きょうのおさんぽ',
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.green.shade700,
                        ),
                      ),
                      stepAsync.when(
                        data: (stepState) {
                          if (stepState.loadFailed) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '歩数を取得できませんでした',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.orange.shade800,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'ヘルスケア連携や設定状況を\nご確認ください',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey.shade600,
                                    height: 1.4,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                OutlinedButton.icon(
                                  onPressed: () {
                                    // 手動更新も同期の共通の入口を通す（Phase 1a 手順5）
                                    ref
                                        .read(gameActionsProvider)
                                        .sync(SyncReason.manual)
                                        .catchError((Object e) {
                                          debugPrint('[HomeScreen] 同期に失敗: $e');
                                          return const HomeSyncResult(
                                            skipped: true,
                                          );
                                        });
                                  },
                                  icon: const Icon(Icons.refresh, size: 16),
                                  label: const Text(
                                    'もう一度確認',
                                    style: TextStyle(fontSize: 13),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }
                          final stepsText = Text(
                            '${stepState.steps} 歩',
                            style: TextStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.bold,
                              color: Colors.green.shade900,
                            ),
                          );
                          // iOS：許可されたかを判定できないため、0歩のときだけ
                          // 「実際に0歩」か「読み取りがオフ」かを確かめる案内を小さく出す（手順8）
                          final permission = ref.watch(
                            healthPermissionProvider,
                          );
                          if (permission == HealthPermissionStatus.requested &&
                              stepState.steps == 0) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                stepsText,
                                const SizedBox(height: 4),
                                Text(
                                  iosZeroStepsHint,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.grey.shade600,
                                    height: 1.4,
                                  ),
                                ),
                                // 許可の画面が一度も出なかった（要求の失敗など）ときの再試行。
                                // iOS は、すでに答えた後は画面を出さないため、押しても害はない。
                                TextButton(
                                  key: const Key('ios_permission_retry'),
                                  onPressed: () =>
                                      retryIosPermission(ref),
                                  style: TextButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  child: const Text(
                                    'ヘルスケアの許可をもう一度確認',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ),
                              ],
                            );
                          }
                          return stepsText;
                        },
                        loading: () => const Text('読み込み中...'),
                        error: (e, _) => const Text(
                          '歩数を取得できませんでした',
                          style: TextStyle(color: Colors.red),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            // streak バッジ
            if (streak.currentStreak >= 1) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.orange.shade200),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('🔥', style: TextStyle(fontSize: 16)),
                    const SizedBox(width: 4),
                    Text(
                      '連続 ${streak.currentStreak}日',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: Colors.orange.shade800,
                      ),
                    ),
                    // おやすみ券（歩けない日に連続記録を自動で守る。Phase 1c）
                    if (streak.restTickets > 0) ...[
                      const SizedBox(width: 8),
                      Text(
                        '🛌 おやすみ券 ${streak.restTickets}枚',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.orange.shade700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            // さいこう記録（途切れても残る）
            if (streak.bestStreak >= 2 &&
                streak.bestStreak > streak.currentStreak) ...[
              const SizedBox(height: 4),
              Text(
                'さいこう記録 ${streak.bestStreak}日',
                style: TextStyle(fontSize: 12, color: Colors.orange.shade700),
              ),
            ],
            // これまでの合計
            if (totalSteps > 0) ...[
              const SizedBox(height: 8),
              Text(
                'これまでの合計 $totalSteps 歩',
                style: TextStyle(fontSize: 12, color: Colors.green.shade600),
              ),
            ],
            // 機種変更などで数え直した場合は、いつから数えているかを書く（ペットは引き継がれている）
            if (totalSince != null)
              Text(
                '（合計は ${sinceLabel(totalSince!)} から数えています）',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
          ],
        ),
      ),
    );
  }
}

/// yyyy-MM-dd → 「12月10日」
String sinceLabel(String date) {
  final d = DateTime.tryParse(date);
  return d == null ? date : '${d.month}月${d.day}日';
}
