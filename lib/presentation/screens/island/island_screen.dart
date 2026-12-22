import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/help/help_topics.dart';
import '../../../domain/island/island.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../../domain/pets/species.dart';
import '../../../domain/audio/audio_catalog.dart';
import '../../providers/audio_providers.dart';
import '../../providers/growth_providers.dart';
import '../../providers/hint_provider.dart';
import '../../providers/providers.dart';
import '../../widgets/pet2/pet_sprite.dart';
import '../game/home_tab.dart' show fmtNumber;
import '../help/help_widgets.dart';
import 'island_events_screen.dart';
import 'island_items.dart';
import 'island_map.dart';

/// 島の発見の演出中（この間は全画面広告を出さない）
final islandRevealShowing = ValueNotifier<bool>(false);

/// あしあと島（Phase 3 簡易版）：固定のマップ・霧・エリア・住人。
///
/// - 最初は「はじまりの草原」だけ。ほかは霧で覆い、名前・景色・素材・住人は出さない（「？」だけ）。
/// - 歩いた分の探索ポイントで霧が晴れる。開いたエリアは隠れない。
/// - パートナー以外のペットは、好きな場所（開いていなければ草原）に住人として暮らす。
class IslandScreen extends ConsumerStatefulWidget {
  const IslandScreen({super.key, required this.active});

  /// このタブが前に出ている（発見の演出はこのときだけ始める）
  final bool active;

  @override
  ConsumerState<IslandScreen> createState() => _IslandScreenState();
}

class _IslandScreenState extends ConsumerState<IslandScreen>
    with TickerProviderStateMixin {
  late final _drift = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 8),
  )..repeat();
  late final _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );

  /// 演出中のエリア（開いた順）。null なら演出なし
  List<String>? _revealing;
  bool _revealDone = false;

  @override
  void dispose() {
    _drift.dispose();
    _reveal.dispose();
    islandRevealShowing.value = false;
    super.dispose();
  }

  /// この画面で演出を見せたエリア（記録の書き込みが遅れても、2 回続けて見せない）
  final _shown = <String>{};

  void _maybeStartReveal(IslandState island) {
    final pending = island.unseen.where((id) => !_shown.contains(id)).toList();
    if (!widget.active || _revealing != null || pending.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _revealing != null) return;
      setState(() {
        _revealing = pending;
        _shown.addAll(pending);
        _revealDone = false;
      });
      islandRevealShowing.value = true;
      playSe(ref, SoundEffect.areaOpen);
      if (MediaQuery.of(context).disableAnimations) {
        _reveal.value = 1;
      } else {
        await _reveal.forward(from: 0);
      }
      if (mounted) setState(() => _revealDone = true);
    });
  }

  Future<void> _closeReveal() async {
    setState(() => _revealing = null);
    islandRevealShowing.value = false;
    await ref.read(gameActionsProvider).markIslandSeen();
  }

  @override
  Widget build(BuildContext context) {
    final island = ref.watch(islandProvider);
    final pets = ref.watch(petsProvider);
    _maybeStartReveal(island);
    final residents = pets.where((p) => !p.isPartner).toList();
    final partner = pets.where((p) => p.isPartner).firstOrNull;
    final revealing = _revealing ?? const <String>[];
    // 演出中のエリアは、晴れ終わるまで霧の層に残す
    final visible = {
      for (final id in island.unlocked)
        if (!revealing.contains(id)) id,
    };

    return Scaffold(
      backgroundColor: const Color(0xFFEAF6FB),
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Column(
              children: [
                _Header(island: island, partner: partner),
                _EventsBar(
                  finds: ref.watch(islandFindsProvider),
                  onOpen: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const IslandEventsScreen(),
                    ),
                  ),
                ),
                // はじめてのときは島の説明、そのあとは住人の案内（重ねて出さない）
                if (ref.watch(hintsProvider).contains(HelpTopics.island.id))
                  if (residents.isEmpty)
                    const _ResidentHint()
                  else
                    const SizedBox.shrink()
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                    child: FirstHint(topic: HelpTopics.island),
                  ),
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 0.8,
                      // 霧が毎コマ動くのは、この中だけ（画面全体の描き直しにしない）
                      child: RepaintBoundary(
                        child: LayoutBuilder(
                          builder: (context, box) => _Map(
                            size: box.biggest,
                            unlocked: island.unlocked,
                            visible: visible,
                            revealing: revealing,
                            reveal: _reveal,
                            drift: _drift,
                            residents: residents,
                            onResident: (p) =>
                                showResidentSheet(context, ref, p),
                            onArea: (a) =>
                                _showArea(context, a, island, residents),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (_revealing != null)
              Positioned.fill(
                child: _RevealOverlay(
                  areas: _revealing!,
                  partner: partner,
                  animation: _reveal,
                  done: _revealDone,
                  onClose: _closeReveal,
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showArea(
    BuildContext context,
    IslandArea a,
    IslandState island,
    List<PetGrowth> residents,
  ) {
    final open =
        island.unlocked.contains(a.id) &&
        !(_revealing?.contains(a.id) ?? false);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      // 自由に暮らす仲間がふえても、はみ出さずスクロールできる（Phase 4n）
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: open
              ? _AreaDetail(
                  area: a,
                  residents: [
                    for (final p in residents)
                      if (IslandRules.homeArea(p.speciesId, island.unlocked) ==
                          a.id)
                        p,
                  ],
                  onResident: (p) {
                    Navigator.of(c).pop();
                    showResidentSheet(context, ref, p);
                  },
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('？？？', style: TextStyle(fontSize: 20)),
                    const SizedBox(height: 8),
                    Text(
                      'まだ霧につつまれています。\nたくさん歩くと、霧が晴れるかも。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey.shade700),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.island, required this.partner});
  final IslandState island;
  final PetGrowth? partner;

  @override
  Widget build(BuildContext context) {
    final next = island.next;
    final prev = IslandCatalog.areas
        .where((a) => island.unlocked.contains(a.id))
        .fold<int>(0, (m, a) => a.points > m ? a.points : m);
    final ratio = next == null
        ? 1.0
        : ((island.points - prev) / (next.points - prev)).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'あしあと島',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              Text(
                '見つけた場所 ${island.foundCount}／${island.totalCount}',
                style: const TextStyle(fontSize: 13),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 8,
              backgroundColor: Colors.white,
              color: const Color(0xFF7CC4A0),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            next == null
                ? '島をぜんぶ見つけた！（たんけん ${fmtNumber(island.points)} ポイント）'
                : '次の発見まで あと${fmtNumber(island.toNext!)}ポイント'
                      '（これまで ${fmtNumber(island.points)}）',
            style: const TextStyle(fontSize: 13),
          ),
          if (partner != null)
            Text(
              '${partner!.name}はあなたといっしょにおさんぽ中。歩いた分だけ島の霧が晴れていきます',
              style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
            ),
        ],
      ),
    );
  }
}

/// 島のできごとへの入口（受け取っていない分があれば目立たせる）
class _EventsBar extends StatelessWidget {
  const _EventsBar({required this.finds, required this.onOpen});
  final List<IslandFindRecord> finds;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final open = finds.where((f) => f.claimable).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Material(
        color: open > 0 ? const Color(0xFFFFF3C4) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: const Key('island-events'),
          borderRadius: BorderRadius.circular(12),
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                const Text('📖', style: TextStyle(fontSize: 18)),
                const SizedBox(width: 8),
                const Text(
                  '島のできごと',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    open > 0
                        ? 'おみやげ $open件 受け取れます'
                        : finds.isEmpty
                        ? '歩くと、なかまが島を探索します'
                        : 'さいきんの探索 ${finds.length}回',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: open > 0
                          ? Colors.brown.shade700
                          : Colors.grey.shade700,
                    ),
                  ),
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Map extends StatelessWidget {
  const _Map({
    required this.size,
    required this.unlocked,
    required this.visible,
    required this.revealing,
    required this.reveal,
    required this.drift,
    required this.residents,
    required this.onResident,
    required this.onArea,
  });
  final Size size;
  final Set<String> unlocked;
  final Set<String> visible;
  final List<String> revealing;
  final Animation<double> reveal;
  final Animation<double> drift;
  final List<PetGrowth> residents;
  final void Function(PetGrowth) onResident;
  final void Function(IslandArea) onArea;

  @override
  Widget build(BuildContext context) {
    final w = size.width;
    final h = size.height;
    final covered = {
      for (final a in IslandCatalog.areas)
        if (!visible.contains(a.id)) a.id,
    };
    // 住人をエリアごとに（多いときは 3 体まで表示し、ほかは「+n」）
    final byArea = <String, List<PetGrowth>>{};
    for (final p in residents) {
      byArea
          .putIfAbsent(IslandRules.homeArea(p.speciesId, visible), () => [])
          .add(p);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: Stack(
        children: [
          // 1. 景色（開いたエリアだけ。演出中のエリアは霧の下で描いておく）
          Positioned.fill(
            child: CustomPaint(painter: IslandBasePainter(unlocked: unlocked)),
          ),
          // 2. 住人
          for (final e in byArea.entries)
            for (final (i, p) in e.value.take(3).indexed)
              _at(
                IslandCatalog.area(e.key),
                dx: (i - 1) * 0.08,
                dy: 0.03,
                child: GestureDetector(
                  key: Key('resident-${p.id}'),
                  onTap: () => onResident(p),
                  child: PetSprite(
                    speciesId: p.speciesId,
                    stage: p.stage,
                    branch: p.branch,
                    form: p.form,
                    size: w * 0.13,
                    showBadge: false,
                  ),
                ),
                w: w,
                h: h,
              ),
          // 3. 霧（別の層）
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: Listenable.merge([reveal, drift]),
                builder: (context, _) => CustomPaint(
                  painter: IslandFogPainter(
                    covered: covered,
                    clearing: revealing.toSet(),
                    progress: ((reveal.value - 0.2) / 0.5).clamp(0.0, 1.0),
                    drift: drift.value,
                  ),
                ),
              ),
            ),
          ),
          // 4. 名前・「？」（タップで詳しく）
          for (final a in IslandCatalog.areas)
            _at(
              a,
              dy: -a.radius * 0.55,
              w: w,
              h: h,
              child: GestureDetector(
                onTap: () => onArea(a),
                // 演出中のエリアは、霧が晴れたところで名前に替わる
                child: AnimatedBuilder(
                  animation: reveal,
                  builder: (context, _) =>
                      visible.contains(a.id) ||
                          (revealing.contains(a.id) && reveal.value >= 0.7)
                      ? _Label(text: a.name)
                      : const _Label(text: '？', fog: true),
                ),
              ),
            ),
          for (final e in byArea.entries)
            if (e.value.length > 3)
              _at(
                IslandCatalog.area(e.key),
                dx: 0.16,
                dy: 0.05,
                w: w,
                h: h,
                child: _Label(text: '+${e.value.length - 3}'),
              ),
        ],
      ),
    );
  }

  /// エリアの中心から（幅に対する割合で）ずらした位置に置く
  Widget _at(
    IslandArea a, {
    double dx = 0,
    double dy = 0,
    required double w,
    required double h,
    required Widget child,
  }) => Positioned(
    left: (a.center.dx + dx) * w,
    top: a.center.dy * h + dy * w,
    child: FractionalTranslation(
      translation: const Offset(-0.5, -0.5),
      child: child,
    ),
  );
}

class _Label extends StatelessWidget {
  const _Label({required this.text, this.fog = false});
  final String text;
  final bool fog;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(horizontal: fog ? 12 : 8, vertical: 3),
    decoration: BoxDecoration(
      color: fog ? const Color(0xCCFFFFFF) : const Color(0xE6FFFFFF),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(
        color: fog ? const Color(0xFFC9C3E6) : const Color(0xFF9CC9A8),
      ),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: fog ? 16 : 12,
        fontWeight: FontWeight.bold,
        color: fog ? const Color(0xFF8E86B8) : const Color(0xFF3D5A45),
      ),
    ),
  );
}

class _AreaDetail extends StatelessWidget {
  const _AreaDetail({
    required this.area,
    required this.residents,
    required this.onResident,
  });
  final IslandArea area;
  final List<PetGrowth> residents;

  /// 会いに行く（地図に出しきれない子も、ここから）
  final void Function(PetGrowth) onResident;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        area.name,
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
      ),
      Text(area.description, style: TextStyle(color: Colors.grey.shade700)),
      const SizedBox(height: 12),
      const Text('見つかる物', style: TextStyle(fontWeight: FontWeight.bold)),
      Wrap(
        spacing: 8,
        children: [
          for (final id in area.materials)
            Chip(
              avatar: Text(IslandCatalog.material(id).icon),
              label: Text(
                IslandCatalog.material(id).rare
                    ? '${IslandCatalog.material(id).name}（めずらしい）'
                    : IslandCatalog.material(id).name,
                style: const TextStyle(fontSize: 12),
              ),
            ),
        ],
      ),
      const SizedBox(height: 8),
      const Text('すんでいる子', style: TextStyle(fontWeight: FontWeight.bold)),
      if (residents.isEmpty)
        Text(
          'まだ住人はいません。\n'
          '島の住人は自動で増えます（配置の操作はいりません）。'
          'ここが好きな子が、これから暮らすようになります。',
          style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
        )
      else
        for (final p in residents)
          InkWell(
            key: Key('area-resident-${p.id}'),
            onTap: () => onResident(p),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${p.isFree ? '🏝️ ' : ''}'
                      '${p.name}（${SpeciesCatalog.byId(p.speciesId).name}）'
                      '${IslandCatalog.abilities[p.speciesId] == null ? '' : '　とくい：${IslandCatalog.abilities[p.speciesId]!.name}'}',
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ),
            ),
          ),
    ],
  );
}

/// 発見の演出：パートナーが気づく → 霧が晴れる → 名前 → よろこぶ → 新しい素材。
/// いくつ開いても 1 回にまとめる（約 2.6 秒＋タップで閉じる）。
class _RevealOverlay extends StatelessWidget {
  const _RevealOverlay({
    required this.areas,
    required this.partner,
    required this.animation,
    required this.done,
    required this.onClose,
  });
  final List<String> areas;
  final PetGrowth? partner;
  final Animation<double> animation;
  final bool done;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final defs = areas.map(IslandCatalog.area).toList();
    final title = defs.length == 1
        ? '${defs.first.name}を見つけた！'
        : '${defs.length}つの場所を見つけた！';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: done ? onClose : null,
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) {
          final t = animation.value;
          final notice = (t / 0.2).clamp(0.0, 1.0);
          final banner = ((t - 0.6) / 0.25).clamp(0.0, 1.0);
          final hop = t > 0.6 ? (1 - ((t * 6) % 1 - 0.5).abs() * 2) * 12 : 0.0;
          return Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.white.withValues(alpha: 0.15 * notice),
                ),
              ),
              if (partner != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 24 + hop,
                  child: Opacity(
                    opacity: notice,
                    child: Column(
                      children: [
                        Text(
                          t < 0.6 ? '！' : '♪',
                          style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFFE2884B),
                          ),
                        ),
                        PetSprite(
                          speciesId: partner!.speciesId,
                          stage: partner!.stage,
                          branch: partner!.branch,
                          form: partner!.form,
                          expression: t < 0.6
                              ? PetExpression.surprised
                              : PetExpression.happy,
                          size: 96,
                          showBadge: false,
                        ),
                      ],
                    ),
                  ),
                ),
              Align(
                alignment: const Alignment(0, -0.35),
                child: Opacity(
                  opacity: banner,
                  child: Transform.scale(
                    scale: 0.9 + banner * 0.1,
                    child: Card(
                      color: const Color(0xFFFFFBEF),
                      margin: const EdgeInsets.symmetric(horizontal: 32),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (defs.length > 1)
                              Text(defs.map((a) => a.name).join('・')),
                            const SizedBox(height: 8),
                            Text(
                              '新しく見つかるもの：'
                              '${defs.expand((a) => a.materials.take(3)).map((m) => IslandCatalog.material(m).icon).join(' ')}',
                              style: const TextStyle(fontSize: 13),
                            ),
                            // 新しい種族を迎えられる（名前は出さない。Phase 4i）
                            if (SpeciesCatalog.unlockedBy(
                              areas,
                              includeCandidates: DevTools.showCandidates,
                            ).isNotEmpty) ...[
                              const SizedBox(height: 6),
                              const Text(
                                '🥚 新しい種族のたまごを\nむかえられるようになったよ！',
                                key: Key('reveal-new-species'),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                            if (done) ...[
                              const SizedBox(height: 8),
                              Text(
                                'タップでとじる',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey.shade600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 住人がまだいないときの案内（Phase 4）：住人は自動で増えることを伝える
class _ResidentHint extends StatelessWidget {
  const _ResidentHint();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
    child: Material(
      color: Colors.white.withValues(alpha: 0.85),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: const Key('resident-hint'),
        borderRadius: BorderRadius.circular(14),
        onTap: () => showResidentHelp(context),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Text('🏠', style: TextStyle(fontSize: 18)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'まだ住人はいません\n'
                  'おとなになったペットが、これから島で暮らすようになります',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              Icon(Icons.info_outline, size: 18),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 島の住人のしくみ（必要最小限）
Future<void> showResidentHelp(BuildContext context) =>
    showHelpTopic(context, HelpTopics.residents);
