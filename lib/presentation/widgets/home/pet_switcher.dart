import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/growth.dart';
import '../../providers/growth_providers.dart';
import '../pet2/pet_sprite.dart';

/// ホームのミニアイコン（Ver.2.1 Step 3。報告書 165 §2-1）。
///
/// - 育てている子が 2 匹以上のときだけ出す（1 匹なら何も出さない＝いままでの画面）
/// - 並びは**迎えた順で固定**（[switchablePetsProvider]）。相棒を替えても動かない
/// - 見ている子：太い緑の輪／おさんぽ相棒：左下に👣／進化などを待っている：右上に「！」
///   （色だけに頼らず、形と場所で分ける。読み上げはすべて言葉で）
/// - 押せる範囲は 48dp 四方以上。狭い画面では絵だけ 32dp に小さくする
/// - 6 匹以上は横に流せる。見ている子が、いつも見える位置に来る
class PetSwitcher extends ConsumerStatefulWidget {
  const PetSwitcher({
    super.key,
    required this.viewedId,
    required this.waiting,
    required this.onSelect,
    required this.onInfo,
    this.compact = false,
  });

  /// いま見ている子
  final String viewedId;

  /// 「！」を付ける子（成長先を選べる など）
  final Set<String> waiting;
  final void Function(PetGrowth pet) onSelect;

  /// ⓘ：おさんぽ相棒と切り替えの説明
  final VoidCallback onInfo;
  final bool compact;

  /// 押せる範囲（1 つ分）
  static const hit = 48.0;

  @override
  ConsumerState<PetSwitcher> createState() => _PetSwitcherState();
}

class _PetSwitcherState extends ConsumerState<PetSwitcher> {
  final _keys = <String, GlobalKey>{};
  String? _shown;

  /// 見ている子が画面の外にいたら、見える所まで流す（6 匹以上のとき）
  void _reveal() {
    if (_shown == widget.viewedId) return;
    _shown = widget.viewedId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keys[widget.viewedId]?.currentContext;
      if (ctx == null || !mounted) return;
      Scrollable.ensureVisible(
        ctx,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        duration: Duration.zero,
      );
      Scrollable.ensureVisible(
        ctx,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        duration: Duration.zero,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final pets = ref.watch(switchablePetsProvider);
    if (pets.length < 2) return const SizedBox.shrink();
    _reveal();
    final art = widget.compact ? 32.0 : 40.0;
    final px = (art * MediaQuery.devicePixelRatioOf(context)).round();
    return SizedBox(
      key: const Key('pet-switcher'),
      height: PetSwitcher.hit + 4,
      child: Row(
        children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final p in pets)
                      _Icon(
                        key: _keys.putIfAbsent(p.id, GlobalKey.new),
                        pet: p,
                        art: art,
                        decode: px,
                        viewed: p.id == widget.viewedId,
                        waiting: widget.waiting.contains(p.id),
                        onTap: () => widget.onSelect(p),
                      ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(
            width: PetSwitcher.hit,
            height: PetSwitcher.hit,
            child: IconButton(
              key: const Key('pet-switcher-info'),
              tooltip: 'おさんぽ相棒と なかまの説明',
              onPressed: widget.onInfo,
              icon: const Icon(Icons.info_outline, size: 22),
              color: Colors.black54,
            ),
          ),
        ],
      ),
    );
  }
}

class _Icon extends StatelessWidget {
  const _Icon({
    super.key,
    required this.pet,
    required this.art,
    required this.decode,
    required this.viewed,
    required this.waiting,
    required this.onTap,
  });

  final PetGrowth pet;
  final double art;
  final int decode;
  final bool viewed;
  final bool waiting;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = [
      pet.name,
      if (pet.isPartner) 'おさんぽ相棒',
      if (viewed) '表示中',
      if (waiting) '進化できます',
    ].join('、');
    const ring = Color(0xFF3FA34D);
    return Semantics(
      button: true,
      selected: viewed,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: InkResponse(
        key: Key('pet-icon-${pet.id}'),
        onTap: onTap,
        radius: PetSwitcher.hit / 2,
        // 5 匹で 240dp（＋ⓘ）。幅 320dp の画面に収まる
        child: SizedBox(
          width: PetSwitcher.hit,
          height: PetSwitcher.hit,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Container(
                width: art + 6,
                height: art + 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: viewed ? 0.95 : 0.7),
                  border: viewed
                      ? Border.all(color: ring, width: 3)
                      : Border.all(color: Colors.black12),
                ),
                alignment: Alignment.center,
                child: PetSprite(
                  speciesId: pet.speciesId,
                  stage: pet.stage,
                  branch: pet.branch,
                  form: pet.form,
                  size: art,
                  showBadge: false,
                  decodeWidth: decode,
                ),
              ),
              if (pet.isPartner)
                Positioned(
                  left: 0,
                  bottom: 0,
                  child: _Mark(
                    key: Key('pet-icon-partner-${pet.id}'),
                    child: const Text('👣', style: TextStyle(fontSize: 11)),
                  ),
                ),
              if (waiting)
                Positioned(
                  right: 0,
                  top: 0,
                  child: _Mark(
                    key: Key('pet-icon-waiting-${pet.id}'),
                    color: const Color(0xFFE5533D),
                    child: const Text(
                      '！',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 小さな丸い印（文字の大きさの設定では大きくしない：アイコンの外にはみ出さないように）
class _Mark extends StatelessWidget {
  const _Mark({super.key, required this.child, this.color = Colors.white});
  final Widget child;
  final Color color;

  @override
  Widget build(BuildContext context) => MediaQuery.withNoTextScaling(
    child: Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 2)],
      ),
      child: child,
    ),
  );
}
