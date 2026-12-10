import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/models/pet.dart';
import '../../core/pet_stage_config.dart';
import '../../core/config/ad_config.dart';
import '../../domain/services/ad_service.dart';
import '../../domain/services/ads_bootstrap_service.dart';
import '../../domain/services/rewarded_ad_limiter.dart';
import '../../domain/services/rewarded_reward_flow.dart';
import '../providers/providers.dart';
import '../widgets/pet_display.dart';
import '../widgets/food_helpers.dart';
import '../../data/models/food.dart';

/// インベントリ画面
class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key});

  @override
  ConsumerState<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends ConsumerState<InventoryScreen> {
  final AdService _adService = AdService();

  @override
  void initState() {
    super.initState();
    _initAdsAndLoadRewarded();
  }

  /// 広告SDK初期化 → リワード読み込み
  Future<void> _initAdsAndLoadRewarded() async {
    await AdsBootstrapService.ensureInitialized(context);
    if (!mounted) return;
    _adService.loadRewarded();
  }

  // 画面を閉じた後に報酬の通知が届いても渡せるよう、使うものを先に取っておく
  late final RewardedRewardFlow _rewardFlow = () {
    final store = ref.read(gameStoreProvider);
    return RewardedRewardFlow(
      canWatch: () => ref.read(adRewardsRemainingProvider) > 0,
      // 視聴ごとの ID を、後から届く報酬の通知にも渡す（同じ視聴の報酬は 1 回だけ）
      showAd: (sessionId) => _adService.showRewarded(
          onLateReward: () => _onLateReward(sessionId)),
      grant: (sessionId, foodId) =>
          store.grantAdReward(sessionId: sessionId, foodId: foodId),
    );
  }();

  /// 「途中で閉じた」と判断した後に、最後まで見た通知が届いたとき
  Future<void> _onLateReward(String sessionId) async {
    final result = await _rewardFlow.grantLateReward(sessionId);
    if (!mounted) return;
    setState(() {});
    final message = rewardFlowMessage(result);
    if (message == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  /// 動画を見て食材をもらう（最後まで見たときだけ受け取れる・1日3回まで）
  Future<void> _watchRewardedAd() async {
    final result = await _rewardFlow.run();
    if (!mounted) return;
    setState(() {}); // 残り回数の表示を更新
    if (result.status == RewardFlowStatus.notReady) {
      _adService.loadRewarded(); // 未準備 → 再読み込みを試行
    }
    final message = rewardFlowMessage(result);
    if (message == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  @override
  void dispose() {
    _adService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inventory = ref.watch(inventoryProvider);
    final pet = ref.watch(petProvider);
    final gameActions = ref.read(gameActionsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('もちもの'),
      ),
      body: Column(
        children: [
          // リワード広告ボタン（1日3回まで。手順12）
          if (AdConfig.adsEnabled)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: RewardedAdButton(
                remaining: ref.watch(adRewardsRemainingProvider),
                onPressed: _watchRewardedAd,
              ),
            ),

          // 在庫リスト
          Expanded(
            child: inventory.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Text('📦', style: TextStyle(fontSize: 60)),
                        const SizedBox(height: 16),
                        const Text(
                          'まだ食材がありません',
                          style: TextStyle(fontSize: 18),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'おさんぽして食材をみつけよう！',
                          style: TextStyle(
                              fontSize: 14, color: Colors.grey.shade500),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: inventory.length,
                    itemBuilder: (context, index) {
                      final item = inventory[index];
                      final food = findFoodById(item.foodId);
                      if (food == null) return const SizedBox.shrink();

                      return _FoodItemTile(
                        food: food,
                        count: item.count,
                        petName: pet.name,
                        onFeed: () async {
                          final previousStage = ref.read(petProvider).stage;
                          final success =
                              await gameActions.feedPet(item.foodId);
                          if (!context.mounted) return;

                          if (success) {
                            final newPet = ref.read(petProvider);

                            // 変身アイテムの場合は専用ダイアログ
                            if (food.kind != FoodKind.normal && newPet.isTransformed) {
                              _showTransformDialog(context, newPet);
                            } else {
                              // 通常食材
                              final reaction = getTransformFeedingReaction(
                                  newPet.form, item.foodId);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Row(
                                    children: [
                                      Text(foodEmoji(item.foodId),
                                          style: const TextStyle(fontSize: 20)),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          '$reaction  EXP +${food.expValue}',
                                          style: const TextStyle(fontSize: 14),
                                        ),
                                      ),
                                    ],
                                  ),
                                  behavior: SnackBarBehavior.floating,
                                  duration: const Duration(seconds: 2),
                                ),
                              );

                              if (previousStage != newPet.stage) {
                                _showStageUpDialog(context, newPet);
                              }
                            }
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('食べさせられません'),
                                duration: Duration(seconds: 1),
                              ),
                            );
                          }
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  void _showStageUpDialog(BuildContext context, Pet pet) {
    final config = PetStageConfig.forStage(pet.stage);
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        title: const Text('🎉 成長しました！'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PetDisplay(pet: pet, size: 64),
            const SizedBox(height: 12),
            Text(
              '${pet.name}が ${config.label} になりました！',
              style: const TextStyle(fontSize: 16),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              config.description,
              style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('やったー！'),
          ),
        ],
      ),
    );
  }

  /// 変身成功ダイアログ
  void _showTransformDialog(BuildContext context, Pet pet) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        title: Row(
          children: [
            const Text('✨', style: TextStyle(fontSize: 28)),
            const SizedBox(width: 8),
            const Text('変身しました！'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PetDisplay(pet: pet, size: 80),
            const SizedBox(height: 16),
            Text(
              '${pet.name}が ${pet.formLabel} の姿になりました！',
              style: const TextStyle(fontSize: 16),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              '3日間、この姿です。',
              style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('すごい！', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
  }
}

/// 食材アイテムタイル
class _FoodItemTile extends StatelessWidget {
  final Food food;
  final int count;
  final String petName;
  final VoidCallback onFeed;

  const _FoodItemTile({
    required this.food,
    required this.count,
    required this.petName,
    required this.onFeed,
  });

  @override
  Widget build(BuildContext context) {
    final emoji = foodEmoji(food.id);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: food.kind == FoodKind.normal
                    ? Colors.grey.shade100
                    : Colors.purple.shade50,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(emoji, style: const TextStyle(fontSize: 36)),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    food.name,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (food.description.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      food.description,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.brown.shade300,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: food.kind == FoodKind.normal
                              ? Colors.green.shade50
                              : Colors.purple.shade50,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          food.kind == FoodKind.normal
                              ? 'EXP +${food.expValue}'
                              : '✨ 変身アイテム',
                          style: TextStyle(
                            fontSize: 12,
                            color: food.kind == FoodKind.normal
                                ? Colors.green.shade700
                                : Colors.purple.shade700,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '×$count',
                        style: TextStyle(
                          fontSize: 14,
                          color: Colors.grey.shade600,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            ElevatedButton(
              onPressed: count > 0 ? onFeed : null,
              style: ElevatedButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                backgroundColor: food.kind == FoodKind.normal
                    ? null
                    : Colors.purple.shade100,
              ),
              child: Text(
                food.kind == FoodKind.normal
                    ? '$petNameに\nあげる'
                    : '使ってみる',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 動画の結果ごとのメッセージ（二重タップのときは出さない）
String? rewardFlowMessage(RewardFlowResult result) {
  switch (result.status) {
    case RewardFlowStatus.granted:
      final id = result.foodId!;
      return '${foodEmoji(id)} ${findFoodById(id)?.name ?? id} をもらったよ！';
    case RewardFlowStatus.limitReached:
      return 'きょうの動画はここまで（1日${RewardedAdLimiter.dailyLimit}回）。またあしたね！';
    case RewardFlowStatus.notReady:
      return '動画を準備しています…少し待ってからもう一度お試しください';
    case RewardFlowStatus.cancelled:
      return '最後まで見ると食材がもらえます（回数は減っていません）';
    case RewardFlowStatus.failed:
      return '動画を表示できませんでした（回数は減っていません）';
    case RewardFlowStatus.busy:
    case RewardFlowStatus.alreadyGranted:
      return null;
  }
}

/// 「動画を見て食材をもらう」ボタン。今日の残り回数を表示する。
class RewardedAdButton extends StatelessWidget {
  final int remaining;
  final VoidCallback onPressed;

  const RewardedAdButton({
    super.key,
    required this.remaining,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final done = remaining <= 0;
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        // 上限でも押せるようにして、理由のメッセージを出す
        onPressed: onPressed,
        icon: const Icon(Icons.play_circle_outline),
        label: Text(
          done
              ? 'きょうの動画はおしまい（またあしたね）'
              : '🎬 動画を見て食材をもらう（あと$remaining回）',
          textAlign: TextAlign.center,
        ),
        style: ElevatedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          backgroundColor:
              done ? Colors.grey.shade400 : Colors.orange.shade400,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }
}
