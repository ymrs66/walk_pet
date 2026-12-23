import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/audio/audio_catalog.dart';
import '../../../domain/collection/collection.dart';
import '../../../domain/island/find_notice.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../providers/audio_providers.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../providers/tab_request.dart';
import '../../widgets/pet2/pet_sprite.dart';
import '../island/island_events_screen.dart';
import '../../widgets/big_text.dart';
import 'collection_reveal.dart';
import 'notice_gate.dart';

/// 島の発見のお知らせ（Phase 6-3d）。どのタブでも、画面の上に重ねて出す。
///
/// - 操作はじゃましない（お知らせの外は、そのまま押せる。しばらくすると自分で消える）
/// - 広告・進化・「最高の相棒」・島の演出・ダイアログ・ほかの画面のあいだは待って、終わってから出す
/// - 出したときに「お知らせずみ」を保存する。再起動・再同期でもう一度出さない。
///   **受け取りとは別**なので、閉じても島のできごとから受け取れる
/// - アプリの中だけ（OS の通知・バックグラウンドの処理は使わない）
class FindNoticeHost extends ConsumerStatefulWidget {
  const FindNoticeHost({super.key, required this.tab});
  final ShellTab tab;

  /// 出すまでの間（おみやげのまとめ・進化の演出を先に出すため）
  static const delay = Duration(milliseconds: 900);
  static const showFor = Duration(seconds: 6);
  static const showSpecialFor = Duration(seconds: 10);

  @override
  ConsumerState<FindNoticeHost> createState() => _FindNoticeHostState();
}

class _FindNoticeHostState extends ConsumerState<FindNoticeHost>
    with WidgetsBindingObserver {
  FindNotice? _notice;
  Timer? _wait;
  Timer? _close;

  /// 待つ理由になるもの（終わったら確かめなおす）
  late final List<ValueListenable<bool>> _busy = NoticeGate.fullScreen(ref);

  /// 出したあと、保存が終わるまでに同じ物をもう一度出さない
  final _shown = <Object>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    for (final b in _busy) {
      b.addListener(_busyChanged);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final b in _busy) {
      b.removeListener(_busyChanged);
    }
    _wait?.cancel();
    _close?.cancel();
    if (_notice != null) findNoticeShowing.value = false;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  /// 画面を閉じている途中に知らされることもあるので、次のフレームで確かめる
  void _busyChanged() {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _check())
      ..ensureVisualUpdate();
  }

  FindNotice? _pending() => FindNotice.of(
    finds: [
      for (final f in ref.read(islandFindsProvider))
        if (!_shown.contains((f.date, f.slot))) f,
    ],
    areas: [
      for (final id in ref.read(islandProvider).unannounced)
        if (!_shown.contains(id)) id,
    ],
    discoveries: ref.read(discoveriesProvider),
    treasures: {for (final r in ref.read(collectionProvider)) r.item.key},
  );

  bool get _clear {
    if (_busy.any((b) => b.value)) return false;
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return false;
    // ホームでは、これから始まる演出を先に
    if (widget.tab == ShellTab.home) {
      // パートナー以外の進化・最高の相棒の演出も、先に（Ver.2.1）
      if (NoticeGate.celebrationWaiting(ref.read(petsProvider))) return false;
      if (collectionWaiting(ref.read(collectionProvider))) return false;
    }
    // しまのタブでは、霧が晴れる演出がそのまま始まる
    if (widget.tab == ShellTab.island &&
        ref.read(islandProvider).unseen.isNotEmpty) {
      return false;
    }
    return true;
  }

  /// 出す物があれば、少し待ってから出す
  void _check() {
    if (!mounted || _notice != null || (_wait?.isActive ?? false)) return;
    if (!_clear || _pending() == null) return;
    _wait = Timer(FindNoticeHost.delay, () {
      if (!mounted || _notice != null || !_clear) return;
      final n = _pending();
      if (n != null) _show(n);
    });
  }

  void _show(FindNotice n) {
    _shown
      ..addAll(n.finds.map((f) => (f.date, f.slot)))
      ..addAll(n.areas);
    setState(() => _notice = n);
    findNoticeShowing.value = true;
    playSe(ref, SoundEffect.reward);
    ref
        .read(gameActionsProvider)
        .markFindsNotified(
          finds: [for (final f in n.finds) (f.date, f.slot)],
          areas: n.areas,
        );
    // 読み上げを使っているときは、自分で閉じるまで残す
    if (MediaQuery.of(context).accessibleNavigation) return;
    _close = Timer(
      n.level.index >= NoticeLevel.special.index
          ? FindNoticeHost.showSpecialFor
          : FindNoticeHost.showFor,
      _hide,
    );
  }

  void _hide() {
    _close?.cancel();
    if (!mounted || _notice == null) return;
    setState(() => _notice = null);
    findNoticeShowing.value = false;
  }

  @override
  Widget build(BuildContext context) {
    // 発見・演出待ちが変わったとき、ダイアログやほかの画面が閉じたときに確かめなおす
    ref.watch(islandFindsProvider);
    ref.watch(islandProvider);
    ref.watch(petsProvider.select(NoticeGate.celebrationWaiting));
    ref.watch(collectionProvider.select(collectionWaiting));
    ModalRoute.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
    final n = _notice;
    final still = MediaQuery.of(context).disableAnimations;
    return Align(
      alignment: Alignment.topCenter,
      child: SafeArea(
        bottom: false,
        child: AnimatedSwitcher(
          duration: Duration(milliseconds: still ? 0 : 280),
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: SlideTransition(
              position: Tween(
                begin: const Offset(0, -0.4),
                end: Offset.zero,
              ).animate(a),
              child: child,
            ),
          ),
          child: n == null
              ? const SizedBox.shrink()
              : FindNoticeCard(
                  key: ObjectKey(n),
                  notice: n,
                  onClose: _hide,
                  onFinds: n.finds.isEmpty
                      ? null
                      : () {
                          _hide();
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const IslandEventsScreen(),
                            ),
                          );
                        },
                  onArea: n.areas.isEmpty
                      ? null
                      : () {
                          _hide();
                          openShellTab(ref, ShellTab.island);
                        },
                ),
        ),
      ),
    );
  }
}

/// お知らせの見た目（強さで色・飾りを変える）
class FindNoticeCard extends ConsumerWidget {
  const FindNoticeCard({
    super.key,
    required this.notice,
    required this.onClose,
    this.onFinds,
    this.onArea,
  });
  final FindNotice notice;
  final VoidCallback onClose;
  final VoidCallback? onFinds;
  final VoidCallback? onArea;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = notice;
    final (bg, edge, label) = switch (n.level) {
      NoticeLevel.normal => (
        const Color(0xFFFFFDF5),
        const Color(0xFFE2D7B5),
        null,
      ),
      NoticeLevel.first => (
        const Color(0xFFFFF6D6),
        const Color(0xFFF2C94C),
        '🎉 はじめての発見！',
      ),
      NoticeLevel.special => (
        const Color(0xFFFFEFC2),
        const Color(0xFFF0A93B),
        '✨ 特別な発見！',
      ),
      NoticeLevel.area => (
        const Color(0xFFE5F5EA),
        const Color(0xFF6DB58A),
        '🌈 島に 変化が……',
      ),
    };
    final normal = n.level == NoticeLevel.normal;
    final finder = n.finder;
    final pet = finder == null
        ? null
        : ref
              .watch(petsProvider)
              .where((p) => p.id == finder.petId)
              .firstOrNull;
    const ink = Color(0xFF33402F);
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('find-notice'),
        margin: const EdgeInsets.fromLTRB(10, 6, 10, 10),
        constraints: const BoxConstraints(maxWidth: 480),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: normal ? Colors.black26 : edge.withValues(alpha: 0.65),
              blurRadius: normal ? 6 : 16,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: edge, width: 1.5),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 4, 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (finder != null) ...[
                  PetSprite(
                    speciesId: finder.speciesId,
                    stage: pet?.stage ?? GrowthStage.child,
                    branch: pet?.branch,
                    // たからものは、変身していた子の姿で（もう元に戻っていても）
                    form:
                        Collection.treasure(finder.treasureId)?.form ??
                        pet?.form ??
                        'normal',
                    expression: normal
                        ? PetExpression.happy
                        : PetExpression.delighted,
                    size: 52,
                    showBadge: false,
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (label != null)
                        Text(
                          label,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF8A5A00),
                          ),
                        ),
                      Text(
                        n.title,
                        maxLines: linesFor(context, 3),
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: ink,
                          height: 1.35,
                        ),
                      ),
                      if (n.items.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Wrap(
                            spacing: 10,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              for (final i in n.items)
                                Text.rich(
                                  TextSpan(
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: ink,
                                    ),
                                    children: [
                                      TextSpan(
                                        text: '${i.icon} ',
                                        style: const TextStyle(fontSize: 18),
                                      ),
                                      TextSpan(text: '${i.name} ×${i.count}'),
                                      if (i.isNew)
                                        const TextSpan(
                                          text: ' NEW',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w900,
                                            color: Color(0xFFC0392B),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              if (n.more > 0)
                                Text(
                                  'ほか ${n.more}種類',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: ink,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      Wrap(
                        children: [
                          if (onFinds != null)
                            TextButton(
                              key: const Key('find-notice-open'),
                              onPressed: onFinds,
                              child: const Text('おみやげを見る'),
                            ),
                          if (onArea != null)
                            TextButton(
                              key: const Key('find-notice-area'),
                              onPressed: onArea,
                              child: const Text('島を見にいく'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const Key('find-notice-close'),
                  tooltip: 'とじる',
                  icon: const Icon(Icons.close, size: 20, color: ink),
                  onPressed: onClose,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
