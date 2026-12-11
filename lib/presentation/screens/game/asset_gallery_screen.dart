import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/asset_check.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../../domain/pets/species.dart';
import '../../widgets/pet2/pet_sprite.dart';

/// 開発用：素材の一覧（Phase 2a）。種族 × 段階 × 分岐を 48・128・200 の大きさで並べ、
/// 画像がそろっているか（ちょうど・表情だけ代わり・別の段階で代わり・なし）を見る。
///
/// 正式素材の差し替え（Phase 2）：画像ごとに大きさ・透過・足もと・余白を調べて ⚠ で知らせる。
/// 「目安の線」で、足もと（下から 12%）と最大の枠（幅 86%・高さ 80%）を重ねて見られる。
class AssetGalleryScreen extends ConsumerStatefulWidget {
  const AssetGalleryScreen({super.key});

  @override
  ConsumerState<AssetGalleryScreen> createState() => _AssetGalleryScreenState();
}

class _AssetGalleryScreenState extends ConsumerState<AssetGalleryScreen> {
  String _species = SpeciesCatalog.all.first.id;
  PetExpression _expression = PetExpression.normal;
  bool _dark = false;
  bool _guides = false;

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(petAssetCatalogProvider).valueOrNull;
    final s = SpeciesCatalog.byId(_species);
    final rows = <(GrowthStage, String?)>[
      (GrowthStage.egg, null),
      (GrowthStage.baby, null),
      (GrowthStage.child, null),
      for (final b in s.branches) (GrowthStage.adult, b.id),
      for (final b in s.branches) (GrowthStage.light, b.id),
    ];
    final exact = catalog == null
        ? 0
        : catalog.entries.where((e) => e.species == _species).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('素材の一覧'),
        actions: [
          IconButton(
            tooltip: '目安の線（足もと 12%・幅 86%・高さ 80%）',
            icon: Icon(_guides ? Icons.grid_on : Icons.grid_off),
            onPressed: () => setState(() => _guides = !_guides),
          ),
          IconButton(
            tooltip: '背景',
            icon: Icon(_dark ? Icons.dark_mode : Icons.light_mode),
            onPressed: () => setState(() => _dark = !_dark),
          ),
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                for (final sp in SpeciesCatalog.all)
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: ChoiceChip(
                      label: Text(sp.name),
                      selected: sp.id == _species,
                      onSelected: (_) => setState(() => _species = sp.id),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                for (final x in PetExpression.values)
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: ChoiceChip(
                      label: Text(x.name),
                      selected: x == _expression,
                      onSelected: (_) => setState(() => _expression = x),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              '${s.name}：画像 $exact 枚（manifest.json）。'
              '印：○ちょうど ／ △表情は normal で代用 ／ ▲別の段階で代用（準備中）／ ×なし（図形・絵文字）',
              style: const TextStyle(fontSize: 11),
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final (stage, branch) in rows)
                  _Row(
                    species: s,
                    stage: stage,
                    branch: branch,
                    expression: _expression,
                    image: catalog?.resolve(s.id, stage, branch, _expression),
                    dark: _dark,
                    guides: _guides,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.species,
    required this.stage,
    required this.branch,
    required this.expression,
    required this.image,
    required this.dark,
    required this.guides,
  });
  final SpeciesDef species;
  final GrowthStage stage;
  final String? branch;
  final PetExpression expression;
  final PetImage? image;
  final bool dark;
  final bool guides;

  @override
  Widget build(BuildContext context) {
    final m = image?.match ?? PetImageMatch.none;
    final mark = switch (m) {
      PetImageMatch.exact => '○',
      PetImageMatch.otherExpression => '△',
      PetImageMatch.substitute => '▲',
      PetImageMatch.none => '×',
    };
    return Container(
      color: dark ? const Color(0xFF2B3158) : const Color(0xFFF4F8EE),
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$mark ${species.formName(stage, branch)}　'
            '${PetAssetCatalog.fileName(species.id, stage, branch, expression)}'
            '${image?.path != null && m != PetImageMatch.exact ? '\n　→ ${image!.path!.split('/').last}' : ''}',
            style: TextStyle(
              fontSize: 11,
              color: dark ? Colors.white : Colors.black87,
            ),
          ),
          if (image?.path != null && m != PetImageMatch.none)
            _CheckLine(
              path: image!.path!,
              prototype: image!.prototype,
              dark: dark,
            ),
          const SizedBox(height: 4),
          // 実際の大きさで見るため縮めない（狭い画面では横にスクロール）
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final size in const [48.0, 128.0, 200.0])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Colors.red.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Stack(
                        children: [
                          PetSprite(
                            speciesId: species.id,
                            stage: stage,
                            branch: branch,
                            expression: expression,
                            size: size,
                          ),
                          if (guides)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(painter: _GuidePainter()),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 画像を読んで、大きさ・透過・足もと・余白を調べる（開発用の一覧だけ）
final assetCheckProvider = FutureProvider.family<AssetCheck, String>((
  ref,
  path,
) async {
  final data = await rootBundle.load(path);
  final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
  final image = (await codec.getNextFrame()).image;
  final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final r = AssetCheck.fromRgba(
    bytes!.buffer.asUint8List(),
    image.width,
    image.height,
  );
  image.dispose();
  return r;
});

/// 調べた結果（大きさ・透過・足もと・余白）と、仮か正式か
class _CheckLine extends ConsumerWidget {
  const _CheckLine({
    required this.path,
    required this.prototype,
    required this.dark,
  });
  final String path;
  final bool prototype;
  final bool dark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = ref.watch(assetCheckProvider(path));
    final base = TextStyle(
      fontSize: 11,
      color: dark ? Colors.white70 : Colors.black54,
    );
    return r.when(
      loading: () => Text('調べています…', style: base),
      error: (e, _) => Text('⚠ 読みこめない：$e', style: base),
      data: (c) {
        final w = c.warnings;
        return Text(
          '${prototype ? '仮' : '正式'}・${c.summary}'
          '${w.isEmpty ? '　✓ 決まりどおり' : '\n⚠ ${w.join('\n⚠ ')}'}',
          style: w.isEmpty ? base : base.copyWith(color: Colors.deepOrange),
        );
      },
    );
  }
}

/// 目安の線：足もと（下から 12%、赤）と、最大の枠（幅 86%・高さ 80%、足もとから上、青）
class _GuidePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final foot = s.height * (1 - AssetRules.foot);
    final w = s.width * AssetRules.maxWidth;
    final h = s.height * AssetRules.maxHeight;
    canvas.drawLine(
      Offset(0, foot),
      Offset(s.width, foot),
      Paint()
        ..color = Colors.red.withValues(alpha: 0.7)
        ..strokeWidth = 1,
    );
    canvas.drawRect(
      Rect.fromLTWH((s.width - w) / 2, foot - h, w, h),
      Paint()
        ..color = Colors.blue.withValues(alpha: 0.6)
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_GuidePainter old) => false;
}
