import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/models/pet.dart';
import '../../core/pet_stage_config.dart';
import '../../core/clock.dart';
import '../../core/config/ad_config.dart';
import '../../domain/items/special_items.dart';
import '../../domain/pets/food_growth.dart';
import '../../domain/services/rewarded_ad_limiter.dart';
import '../../domain/services/rewarded_reward_flow.dart';
import '../providers/ad_providers.dart';
import '../providers/growth_providers.dart';
import '../providers/providers.dart';
import '../providers/tab_request.dart';
import '../../domain/pets/appetite.dart';
import 'game/feed_flow.dart';
import 'island/island_items.dart';
import 'items/special_items_view.dart';
import '../widgets/pet_display.dart';
import '../widgets/food_helpers.dart';
import '../../data/models/food.dart';
import '../widgets/home/home_dialogs.dart';
import '../widgets/pet2/pet_sprite.dart';
import '../widgets/pet2/pet_status.dart';
import '../../domain/pets/growth.dart';
import '../../domain/pets/species.dart';

/// インベントリ画面
class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key});

  @override
  ConsumerState<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends ConsumerState<InventoryScreen> {
  /// この画面で対象の操作（ごはん・変身）をしたか
  bool _didAction = false;

  /// 進化・変身の演出（ダイアログ）を出した。演出の後はインタースティシャルを出さない
  bool _celebrated = false;

  /// 動画を見て食材をもらう（最後まで見たときだけ受け取れる・1日3回まで。ホームと共有）
  Future<void> _watchRewardedAd() async {
    // 見る前に確認する（Phase 4。押してすぐ広告が流れないように）
    final remaining = ref.read(adRewardsRemainingProvider);
    final go = await confirmRewardedAd(
      context,
      remaining: remaining,
      description: rewardedRewardDescription(),
    );
    if (!go || !mounted) return;
    final controller = ref.read(adRewardControllerProvider);
    controller.onLateResult = _showRewardMessage;
    final result = await controller.watch('inventory');
    _showRewardMessage(result);
  }

  void _showRewardMessage(RewardFlowResult result) {
    if (!mounted) return;
    // もらえたときは、パートナーが喜ぶダイアログ（ホームに戻るとホームのペットも喜ぶ）
    if (result.status == RewardFlowStatus.granted && result.foodId != null) {
      final id = result.foodId!;
      showFoodRewardDialog(context, id).then((_) {
        if (!mounted) return;
        cheerPet(
          ref.read(petJoyProvider.notifier),
          '${findFoodById(id)?.name ?? '食材'}をもらった！ やったー！',
        );
      });
      return;
    }
    final message = rewardFlowMessage(result);
    if (message == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  /// ホームに戻るとき：条件を満たし、読み込み済みならインタースティシャル（待たずに戻る）
  void _onLeave() {
    if (!_didAction) return;
    final controller = ref.read(interstitialControllerProvider);
    // 画面の切り替えを待たせない（結果は待たない）
    controller.maybeShow(
      placement: 'inventory_to_home',
      screenBusy: _celebrated,
      canStillShow: () =>
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
    );
  }

  @override
  Widget build(BuildContext context) {
    final inventory = ref.watch(inventoryProvider);
    final pet = ref.watch(petProvider);
    final islandTab = ref.watch(growthSupportedProvider);
    // ごはんをあげる子＝ホームで見ている子（Ver.2.1。旧データでは、いままでどおり 1 匹）
    final target = islandTab ? ref.watch(homePetProvider) : null;
    final targetName = target?.name ?? pet.name;
    // たまごは食べない（Ver.2.1）：あげるボタンを止め、お世話の仕方を案内する
    final egg = target?.stage == GrowthStage.egg;

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _onLeave();
      },
      child: DefaultTabController(
        length: islandTab ? 3 : 1,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('もちもの'),
            // 島の素材（Phase 3-3）は食材とは別のタブ・別の ID
            bottom: islandTab
                ? const TabBar(
                    tabs: [
                      Tab(text: '食材'),
                      Tab(text: '島の素材'),
                      // 特殊アイテム（Phase 4d）
                      Tab(text: 'どうぐ'),
                    ],
                  )
                : null,
          ),
          body: _withIslandTab(
            islandTab,
            Column(
              children: [
                // リワード広告ボタン（1日3回まで。手順12）
                if (AdConfig.adsEnabled)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Column(
                      children: [
                        RewardedAdButton(
                          remaining: ref.watch(adRewardsRemainingProvider),
                          onPressed: _watchRewardedAd,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          rewardedRewardDescription(),
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade600,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),

                if (target != null)
                  _FeedTargetCard(
                    pet: target,
                    canSwitch: ref.watch(switchablePetsProvider).length >= 2,
                  ),
                if (target != null) AppetiteNotice(pet: target),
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
                                  fontSize: 14,
                                  color: Colors.grey.shade500,
                                ),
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
                              petName: targetName,
                              enabled: !egg,
                              // ごはんで育つ量（Ver.2.1）：あげる前に、実際に入る量を出す
                              growth: target == null || egg
                                  ? null
                                  : FoodGrowth.label(
                                      FoodGrowth.forPet(
                                        target,
                                        food.id,
                                        AppClock.now(),
                                      ),
                                    ),
                              onFeed: () async {
                                // あげる子＝ホームで見ている子。押した瞬間に決め、確認・保存・
                                // 結果の表示まで同じ子を使う（Ver.2.1）
                                final petId = ref.read(homePetProvider).id;
                                final name = ref.read(homePetProvider).name;
                                final toPartner =
                                    petId == ref.read(growthProvider).id;
                                final previousStage = ref
                                    .read(petProvider)
                                    .stage;
                                final r = await giveFood(
                                  context,
                                  ref,
                                  food,
                                  petId: petId,
                                );
                                if (r == null || !context.mounted) return;
                                void snack(String text) =>
                                    ScaffoldMessenger.of(context)
                                      ..hideCurrentSnackBar()
                                      ..showSnackBar(
                                        SnackBar(
                                          content: Text(text),
                                          behavior: SnackBarBehavior.floating,
                                          duration: const Duration(seconds: 3),
                                        ),
                                      );
                                // おなかいっぱいで断った（食材は減らない。広告の条件の操作にも数えない）
                                if (r.status == FeedStatus.refused) {
                                  return snack(
                                    '$name「${r.line}」\n'
                                    '${Appetite.guide}（食材は へっていません）',
                                  );
                                }
                                if (r.status != FeedStatus.fed) {
                                  return snack('食べさせられません（食材は へっていません）');
                                }
                                // 全画面広告の条件に数えるのは、パートナーへのごはんだけ
                                // （ほかの子へのごはんで広告を増やさない。報告書 165 §1・10）
                                if (toPartner) {
                                  _didAction = true;
                                  ref
                                      .read(interstitialControllerProvider)
                                      .recordAction();
                                }
                                final newPet = ref.read(petProvider);
                                // おさんぽ相棒ではない子が変身した：その子の絵とすがたで知らせる
                                final fed = petById(
                                  ref.read(petsProvider),
                                  petId,
                                );
                                if (!toPartner &&
                                    food.kind != FoodKind.normal &&
                                    fed != null &&
                                    fed.form != 'normal') {
                                  _celebrated = true;
                                  _showDreamDialog(context, fed);
                                  return;
                                }
                                // 変身アイテムの場合は専用ダイアログ
                                // 変身・段階のお祝いは、パートナーのとき（ほかの子にパートナーの絵を出さない）
                                if (toPartner &&
                                    food.kind != FoodKind.normal &&
                                    newPet.isTransformed) {
                                  _celebrated = true;
                                  _showTransformDialog(context, newPet);
                                  return;
                                }
                                snack(
                                  [
                                    '${foodEmoji(item.foodId)} ${r.line}',
                                    if (r.gains.isNotEmpty) r.gains,
                                  ].join('\n'),
                                );
                                if (toPartner &&
                                    previousStage != newPet.stage) {
                                  _celebrated = true;
                                  _showStageUpDialog(context, newPet);
                                }
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _withIslandTab(bool on, Widget foods) => on
      ? _TabJump(
          child: TabBarView(
            children: [
              foods,
              const IslandItemsView(),
              const SpecialItemsView(),
            ],
          ),
        )
      : foods;

  void _showStageUpDialog(BuildContext context, Pet pet) {
    final config = PetStageConfig.forStage(pet.stage);
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true, // 大きい文字でも、最後まで読める
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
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

  /// 変身のお知らせ（おさんぽ相棒ではない子。Ver.2.1）：ホームと同じ絵で出す
  void _showDreamDialog(BuildContext context, PetGrowth pet) {
    final form = DreamForm.all.where((f) => f.id == pet.form).firstOrNull;
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('dream-dialog'),
        scrollable: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Text('✨', style: TextStyle(fontSize: 28)),
            SizedBox(width: 8),
            Text('変身しました！'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PetSprite(
              speciesId: pet.speciesId,
              stage: pet.stage,
              branch: pet.branch,
              form: pet.form,
              size: 96,
            ),
            const SizedBox(height: 16),
            Text(
              '${pet.name}が ${form?.name ?? 'ゆめのすがた'} の姿になりました！',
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

  /// 変身成功ダイアログ
  void _showTransformDialog(BuildContext context, Pet pet) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true, // 大きい文字でも、最後まで読める
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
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

  /// false：あげられない（たまご）
  final bool enabled;

  /// 「そだち +120」など（Ver.2.1）。null なら出さない
  final String? growth;

  const _FoodItemTile({
    required this.food,
    required this.count,
    required this.petName,
    required this.onFeed,
    this.enabled = true,
    this.growth,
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
                  // 小さい画面・大きい文字では折り返す（Phase 2a の確認で修正）
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: food.kind == FoodKind.normal
                              ? Colors.green.shade50
                              : Colors.purple.shade50,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          food.kind == FoodKind.normal
                              ? 'なかよし +${food.expValue}'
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
                      if (growth case final g?)
                        Text(
                          g,
                          key: Key('food-growth-${food.id}'),
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.green.shade800,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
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
              onPressed: enabled && count > 0 ? onFeed : null,
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                backgroundColor: food.kind == FoodKind.normal
                    ? null
                    : Colors.purple.shade100,
              ),
              child: Text(
                food.kind == FoodKind.normal ? '$petNameに\nあげる' : '使ってみる',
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
      final item = result.specialItemId == null
          ? null
          : SpecialItems.byId(result.specialItemId!);
      if (item != null) return '${item.emoji} ${item.name} をもらったよ！';
      final id = result.foodId!;
      return '${foodEmoji(id)} ${findFoodById(id)?.name ?? id} をもらったよ！';
    case RewardFlowStatus.limitReached:
      return 'きょうの動画はここまで（1日${RewardedAdLimiter.dailyLimit}回）。またあしたね！';
    case RewardFlowStatus.notReady:
      return 'いまは動画を見られません。少し待ってからもう一度お試しください';
    case RewardFlowStatus.cancelled:
      return '最後まで見ると食材がもらえます（回数は減っていません）';
    case RewardFlowStatus.failed:
      return '動画を表示できませんでした（回数は減っていません）';
    case RewardFlowStatus.busy:
    case RewardFlowStatus.alreadyGranted:
      return null;
  }
}

/// 動画でもらえるものの説明（視聴の前に出す。ランダムなので確率も出す）
String rewardedRewardDescription() {
  final names = RewardedRewardFlow.rewardFoods
      .map((id) => findFoodById(id)?.name ?? id)
      .join('・');
  final n = RewardedRewardFlow.rewardFoods.length;
  return '最後まで見ると $names のどれか1つ（それぞれ1/$n の確率）';
}

/// ホームの「動画を見て食材をもらう」（見るかどうかは自由。もちものの画面と回数を共有）
class HomeRewardedCard extends StatelessWidget {
  const HomeRewardedCard({
    super.key,
    required this.remaining,
    required this.onPressed,
  });

  final int remaining;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: Column(
          children: [
            RewardedAdButton(remaining: remaining, onPressed: onPressed),
            const SizedBox(height: 6),
            Text(
              rewardedRewardDescription(),
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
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
          done ? 'きょうの動画はおしまい（またあしたね）' : '🎬 動画を見て食材をもらう（あと$remaining回）',
          textAlign: TextAlign.center,
        ),
        style: ElevatedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          backgroundColor: done ? Colors.grey.shade400 : Colors.orange.shade400,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }
}

/// 図鑑・ホームの案内から「島の素材」「どうぐ」のタブを開く（Phase 6-3）
class _TabJump extends ConsumerWidget {
  const _TabJump({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(tabRequestProvider, (_, r) {
      if (r?.inventory case final tab?) {
        DefaultTabController.of(context).animateTo(tab.index);
      }
    });
    return child;
  }
}

/// ごはんをあげる子（Ver.2.1）：名前と顔を大きく出す。おさんぽ相棒なら👣。
/// 相手を替えるときは、ホームで切り替える
class _FeedTargetCard extends StatelessWidget {
  const _FeedTargetCard({required this.pet, required this.canSwitch});
  final PetGrowth pet;

  /// 育てている子が 2 匹以上（ホームで切り替えられる）
  final bool canSwitch;

  @override
  Widget build(BuildContext context) => Padding(
    key: const Key('feed-target'),
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Card(
      elevation: 0,
      color: const Color(0xFFF3F8EE),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            PetSprite(
              speciesId: pet.speciesId,
              stage: pet.stage,
              branch: pet.branch,
              form: pet.form,
              size: 56,
              showBadge: false,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    pet.stage == GrowthStage.egg
                        ? '${pet.name}は まだ たまご'
                        : '${pet.name}に あげる',
                    key: const Key('feed-target-name'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (pet.isPartner)
                    const Text('👣 いっしょにおさんぽ中', style: TextStyle(fontSize: 12)),
                  if (pet.stage == GrowthStage.egg)
                    const Text(
                      'たまごは ごはんを 食べません。ホームで なでたり あたためたりしてね',
                      key: Key('feed-target-egg'),
                      style: TextStyle(fontSize: 12),
                    ),
                  if (pet.satiety != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: HomePetStatusRow(pet: pet, compact: true),
                    ),
                  if (canSwitch)
                    Text(
                      'あげる子は、ホームで切り替えられます',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade700,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
