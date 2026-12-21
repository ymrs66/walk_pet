// ホーム画面のダイアログ（Phase 1a 手順7で home_screen.dart から分割）
import 'package:flutter/material.dart';
import '../sound_settings_sheet.dart';
import 'package:flutter/services.dart' show MaxLengthEnforcement;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../data/db/transfer_file.dart';
import '../../../data/models/food.dart';
import '../../../data/models/streak_state.dart';
import '../../../data/store/game_store.dart';
import '../../../domain/help/help_topics.dart';
import '../../../domain/items/special_items.dart';
import '../../../domain/services/ads_bootstrap_service.dart';
import '../../../domain/services/pet_name.dart';
import '../../../domain/services/streak_service.dart';
import '../../providers/ad_providers.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../screens/help/help_screen.dart';
import '../../screens/help/help_widgets.dart';
import '../food_helpers.dart';
import '../pet2/joy_pet.dart';

/// 初回導入ダイアログ (1回のみ)
void showIntroIfNeeded(
  BuildContext context,
  WidgetRef ref, {
  required bool Function() isMounted,
}) {
  if (_showTransferNoticeIfNeeded(context, ref, isMounted)) return;
  final introShown = ref.read(introShownProvider);
  if (introShown) {
    _showDailyStepsNoticeIfNeeded(context, ref, isMounted);
    return;
  }

  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!isMounted()) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        scrollable: true, // 大きい文字でも、最後まで読める
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Text('🥚', style: TextStyle(fontSize: 28)),
            SizedBox(width: 8),
            Expanded(child: Text('はじめまして！')),
          ],
        ),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'この子は「おさんぽエネルギー」で\n育つふしぎな生き物です。',
              style: TextStyle(fontSize: 15, height: 1.6),
            ),
            SizedBox(height: 12),
            Text(
              '🚶 歩いた歩数で育ちます\n🍽️ 食材をあげると、なかよしに\n🐣 たくさん歩いて育てよう！',
              style: TextStyle(fontSize: 14, height: 1.6),
            ),
            SizedBox(height: 12),
            Text(
              HelpTopics.todayOnly,
              style: TextStyle(fontSize: 14, height: 1.6),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              ref.read(introShownProvider.notifier).markShown();
              Navigator.of(context).pop();
            },
            child: const Text('わかった！', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
  });
}

/// 歩数のとどきかたが変わったことを、前から遊んでいる人に 1 回だけ知らせる（Phase 6-5）
Future<void> _showDailyStepsNoticeIfNeeded(
  BuildContext context,
  WidgetRef ref,
  bool Function() isMounted,
) async {
  const key = 'daily_steps_notice_shown';
  final prefs = ref.read(localDatasourceProvider).prefs;
  if (prefs.getBool(key) ?? false) return;
  if (!await ref.read(gameStoreProvider).playedBeforeDailyRule()) return;
  if (!context.mounted || !isMounted()) return;
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      key: const Key('daily-steps-notice'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text('歩数の とどきかたが かわりました'),
      content: const SingleChildScrollView(
        child: Text(
          '${HelpTopics.todayOnly}\n\n'
          '来られない日があっても、ペットは 弱ったりしません。'
          'これまでの成長・もちもの・記録も そのままです。',
          style: TextStyle(fontSize: 14, height: 1.6),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(c).pop(),
          child: const Text('わかった！', style: TextStyle(fontSize: 16)),
        ),
      ],
    ),
  );
  await prefs.setBool(key, true);
}

/// 機種変更・復元で引き継いだ直後に 1 回だけ（Phase 6a 案D）。「はじめまして」の代わりに出す
bool _showTransferNoticeIfNeeded(
  BuildContext context,
  WidgetRef ref,
  bool Function() isMounted,
) {
  final prefs = ref.read(localDatasourceProvider).prefs;
  if (prefs.getBool(TransferFile.noticeKey) != true) return false;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!isMounted()) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('おかえりなさい！'),
        content: const SingleChildScrollView(
          child: Text(
            'ペット・もちもの・図鑑・しまを引き継ぎました。\n\n'
            '歩数の記録は端末の外に保存しないため、合計歩数・連続記録・'
            'おやすみ券は新しく数えはじめます。育ちぐあいは少しだけ'
            '手前から始まることがあります。'
            'まだかえっていないたまごは、はじめからあたため直します。',
            style: TextStyle(fontSize: 14, height: 1.6),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              prefs.remove(TransferFile.noticeKey);
              ref.read(introShownProvider.notifier).markShown();
              Navigator.of(c).pop();
            },
            child: const Text('わかった！', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
  });
  return true;
}

/// おさんぽのおみやげ（Phase 1c）。自動で付与した食材をまとめて 1 回だけ表示する
/// （何日分あっても 1 つのダイアログ）。簡易的な表示（本格的な演出は Phase 2）。
Future<void> showSouvenirDialog(
  BuildContext context,
  Souvenirs souvenirs,
  StreakState streak,
) {
  final lead = souvenirs.days > 1
      ? '${souvenirs.days}日分の おさんぽから とどいたよ'
      : '歩いたぶんの おみやげが とどいたよ';
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true, // 大きい文字でも、最後まで読める
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Row(
        children: [
          Text('🎁', style: TextStyle(fontSize: 28)),
          SizedBox(width: 8),
          Expanded(child: Text('おさんぽのおみやげ')),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const JoyPet(),
          Text(lead, style: const TextStyle(fontSize: 14)),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Wrap(
              spacing: 16,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (final food in allFoods)
                  if ((souvenirs.items[food.id] ?? 0) > 0)
                    Text(
                      '${foodEmoji(food.id)} ${food.name} ×${souvenirs.items[food.id]}',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: Colors.brown.shade700,
                      ),
                    ),
              ],
            ),
          ),
          if (souvenirs.streakBonuses > 0) ...[
            const SizedBox(height: 8),
            Text(
              '🔥 連続おさんぽボーナス（きのみ ×${souvenirs.streakBonuses}）もふくむよ',
              style: TextStyle(fontSize: 13, color: Colors.orange.shade800),
              textAlign: TextAlign.center,
            ),
          ],
          if (streak.currentStreak >= 2) ...[
            const SizedBox(height: 8),
            Text(
              '${streak.currentStreak}日連続おさんぽ中！',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            'もちものに入れておいたよ',
            style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('やったー！', style: TextStyle(fontSize: 16)),
        ),
      ],
    ),
  );
}

/// streak ボーナス獲得ダイアログ
void showStreakBonusDialog(
  BuildContext context,
  WidgetRef ref,
  List<StreakBonus> bonuses,
) {
  final streak = ref.read(streakProvider);
  final emoji = bonuses.any((b) => b == StreakBonus.day7) ? '🎊' : '🎉';
  final title = bonuses
      .map((b) {
        switch (b) {
          case StreakBonus.day3:
            return '3日連続達成！';
          case StreakBonus.day7:
            return '7日連続達成！';
        }
      })
      .join(' & ');

  showDialog(
    context: context,
    builder: (_) => AlertDialog(
      scrollable: true, // 大きい文字でも、最後まで読める
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: [
          Text(emoji, style: const TextStyle(fontSize: 28)),
          const SizedBox(width: 8),
          Expanded(child: Text(title)),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '🔥 ${streak.currentStreak}日連続おさんぽ！',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(foodEmoji('kinomi'), style: const TextStyle(fontSize: 24)),
                const SizedBox(width: 8),
                Text(
                  'きのみ ×${bonuses.length} ゲット！',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.brown.shade700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'まいにち歩いてくれてありがとう！',
            style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('やったー！', style: TextStyle(fontSize: 16)),
        ),
      ],
    ),
  );
}

/// 設定ダイアログ
void showSettingsDialog(BuildContext context, WidgetRef ref) {
  showDialog(
    context: context,
    builder: (_) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Row(
        children: [
          Icon(Icons.settings, size: 24),
          SizedBox(width: 8),
          Text('設定'),
        ],
      ),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // サウンド（Phase 4c）
          ListTile(
            key: const Key('settings-sound'),
            leading: Icon(Icons.music_note, color: Colors.green.shade400),
            title: const Text('サウンド'),
            subtitle: Text(
              'BGM・効果音のオン・オフと音量',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            ),
            onTap: () {
              Navigator.of(context).pop();
              showSoundSettings(context);
            },
          ),
          const Divider(height: 1),
          // 遊び方（Phase 4l）
          ListTile(
            key: const Key('settings-help'),
            leading: Icon(Icons.help_outline, color: Colors.teal.shade400),
            title: const Text('遊び方・ヘルプ'),
            subtitle: Text(
              '育ち方・島・どうぐ・歩数がとどかないとき',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            ),
            onTap: () {
              Navigator.of(context).pop();
              openHelp(context);
            },
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(Icons.delete_forever, color: Colors.red.shade400),
            title: const Text('データを初期化'),
            subtitle: Text(
              'ペット・もちもの・報酬・歩数記録をリセット',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            ),
            onTap: () {
              Navigator.of(context).pop();
              _showResetConfirmation(context, ref);
            },
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(Icons.directions_walk, color: Colors.orange.shade400),
            title: const Text('歩数の記録を削除'),
            subtitle: Text(
              '日ごとの歩数・合計歩数だけを削除（ペットは残ります）',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            ),
            onTap: () {
              Navigator.of(context).pop();
              _showEraseStepsConfirmation(context, ref);
            },
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(
              Icons.privacy_tip_outlined,
              color: Colors.blue.shade400,
            ),
            title: const Text('プライバシーポリシー'),
            onTap: () {
              launchUrl(
                Uri.parse('https://walkpet.jp/privacy.html'),
                mode: LaunchMode.externalApplication,
              );
            },
          ),
          // 同意が必要な地域（EEA 等）だけ：広告の同意をいつでも変えられるようにする（UMP）
          if (AdsBootstrapService.privacyOptionsRequired) ...[
            const Divider(height: 1),
            ListTile(
              leading: Icon(
                Icons.ad_units_outlined,
                color: Colors.blue.shade400,
              ),
              title: const Text('広告のプライバシー設定'),
              onTap: () async {
                Navigator.of(context).pop();
                final rewarded = ref.read(rewardedShowerProvider);
                final interstitial = ref.read(interstitialShowerProvider);
                final allowed = await AdsBootstrapService.showPrivacyOptions();
                refreshAdsAfterConsentChange(rewarded, interstitial, allowed);
              },
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('閉じる'),
        ),
      ],
    ),
  );
}

/// データ初期化確認ダイアログ
void _showResetConfirmation(BuildContext context, WidgetRef ref) {
  showDialog(
    context: context,
    builder: (_) => AlertDialog(
      scrollable: true, // 大きい文字でも、最後まで読める
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: [
          Icon(
            Icons.warning_amber_rounded,
            color: Colors.red.shade400,
            size: 28,
          ),
          const SizedBox(width: 8),
          const Text('本当に初期化しますか？'),
        ],
      ),
      content: const Text(
        'ペット・もちもの・報酬・連続記録・'
        '歩数の累計がすべてリセットされます。\n\n'
        'この操作は取り消せません。',
        style: TextStyle(fontSize: 14, height: 1.6),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        TextButton(
          onPressed: () async {
            // await の前に取得しておく（画面が閉じても安全に使えるように）
            final messenger = ScaffoldMessenger.of(context);
            Navigator.of(context).pop();
            await ref.read(gameActionsProvider).resetAllData();
            messenger.showSnackBar(
              const SnackBar(
                content: Text('✓ データを初期化しました'),
                duration: Duration(seconds: 2),
              ),
            );
          },
          style: TextButton.styleFrom(foregroundColor: Colors.red),
          child: const Text(
            '初期化する',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ],
    ),
  );
}

/// 歩数の記録（健康データ）の削除の確認（Phase 1b）
void _showEraseStepsConfirmation(BuildContext context, WidgetRef ref) {
  showDialog(
    context: context,
    builder: (_) => AlertDialog(
      scrollable: true, // 大きい文字でも、最後まで読める
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text('歩数の記録を削除しますか？'),
      content: const Text(
        'このアプリに保存した日ごとの歩数と「これまでの合計」を削除します。\n'
        'ペットの成長（そだち）・もちもの・連続記録はそのまま残ります。\n\n'
        'ヘルスケア／ヘルスコネクトの歩数は消えません。\n'
        '今日の歩数がもうペットに届いているときは、同じ歩数を二重に数えないよう、'
        '明日の歩数から数え直します。',
        style: TextStyle(fontSize: 14, height: 1.6),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        TextButton(
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            Navigator.of(context).pop();
            await ref.read(gameActionsProvider).eraseHealthData();
            messenger.showSnackBar(
              const SnackBar(
                content: Text('✓ 歩数の記録を削除しました'),
                duration: Duration(seconds: 2),
              ),
            );
          },
          style: TextButton.styleFrom(foregroundColor: Colors.red),
          child: const Text('削除する'),
        ),
      ],
    ),
  );
}

/// ペットの名前を変えるダイアログ（手順9）
///
/// - 最大10文字（日本語・英語・絵文字）
/// - 空欄・空白だけなら「ぴよすけ」に戻す
/// - キャンセルしたら何も変えない
///
/// [petId]（Ver.2.1）：名前を変える子。開いた瞬間に決めた ID を、保存まで使う。null ならパートナー
Future<void> showRenamePetDialog(
  BuildContext context,
  WidgetRef ref, {
  String? petId,
}) async {
  final current = petId == null
      ? ref.read(petProvider).name
      : petById(ref.read(petsProvider), petId)?.name;
  if (current == null) return; // その子がいない（ほかの子の名前は変えない）
  final input = await showDialog<String>(
    context: context,
    builder: (_) => _RenamePetDialog(initialName: current),
  );
  if (input == null) return; // キャンセル
  final saved = await ref
      .read(gameActionsProvider)
      .renamePet(input, petId: petId);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(saved == null ? 'なまえを変えられませんでした' : 'なまえを「$saved」にしました'),
      duration: const Duration(seconds: 2),
    ),
  );
}

class _RenamePetDialog extends StatefulWidget {
  final String initialName;
  const _RenamePetDialog({required this.initialName});

  @override
  State<_RenamePetDialog> createState() => _RenamePetDialogState();
}

class _RenamePetDialogState extends State<_RenamePetDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true, // 大きい文字でも、最後まで読める
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text('なまえをかえる'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('rename_field'),
            controller: _controller,
            autofocus: true,
            maxLength: PetName.maxLength,
            // 日本語入力の変換中は切らず、確定してから10文字にする（Android と iOS で同じ動き）
            maxLengthEnforcement:
                MaxLengthEnforcement.truncateAfterCompositionEnds,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(hintText: PetName.defaultName),
          ),
          Text(
            '${PetName.maxLength}文字まで。空にすると「${PetName.defaultName}」にもどります。\n'
            'なまえを変えても、育ち方は変わりません。',
            style: TextStyle(
              fontSize: 12,
              color: Colors.grey.shade600,
              height: 1.5,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          key: const Key('rename_ok'),
          onPressed: _submit,
          child: const Text('けってい'),
        ),
      ],
    );
  }
}

/// 動画で食材をもらったとき（Phase 4）：パートナーが喜ぶ小さなダイアログ
Future<void> showFoodRewardDialog(BuildContext context, String foodId) {
  final name = findFoodById(foodId)?.name ?? foodId;
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true, // 大きい文字でも、最後まで読める
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const JoyPet(),
          const SizedBox(height: 4),
          Text(
            '${foodEmoji(foodId)} $name をもらったよ！',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: Colors.brown.shade700,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            'もちものに入れておいたよ',
            style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('やったー！', style: TextStyle(fontSize: 16)),
        ),
      ],
    ),
  );
}

/// 動画広告を見る前の確認（Phase 4）。「動画を見る」を押したときだけ true。
/// [item]：特殊アイテムを選んだとき（Phase 4k）。もらえる物と効果をはっきり出す
Future<bool> confirmRewardedAd(
  BuildContext context, {
  required int remaining,
  required String description,
  SpecialItem? item,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(item == null ? '動画を見て食材をもらう？' : '動画を見てどうぐをもらう？'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item == null
                ? '動画広告を最後まで見ると、食材を1つもらえます。'
                : '動画広告を最後まで見ると、${item.emoji} ${item.name} を1つもらえます。',
          ),
          const SizedBox(height: 6),
          Text(
            // 説明の頭（「最後まで見ると」）は上の文と重なるので省く
            item != null
                ? '効果：${item.description}'
                : description.replaceFirst(RegExp(r'^最後まで見ると\s*'), 'もらえるもの：'),
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 10),
          Text(
            'きょうの残り：$remaining回',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            '途中で閉じたときは、回数は減りません',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('rewarded-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          key: const Key('rewarded-watch'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('動画を見る'),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// おやすみ券の説明（Phase 4）。ホームの連続記録・きろくの「おやすみ券」から開く
Future<void> showRestTicketHelp(BuildContext context, {required int tickets}) {
  return showHelpTopic(
    context,
    HelpTopics.restTicket,
    footer: 'いま持っている券：$tickets枚',
  );
}
