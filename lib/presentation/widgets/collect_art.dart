import 'package:flutter/material.dart';

import '../../domain/collection/collection.dart';

/// 思い出の品の絵（Ver.2.1）。正式画像（assets/items_final/）がなければ絵文字。
/// [silhouette]：まだ手に入れていない物の影
class CollectArt extends StatelessWidget {
  const CollectArt(
    this.item, {
    super.key,
    required this.size,
    this.silhouette = false,
  });
  final CollectItem item;
  final double size;
  final bool silhouette;

  @override
  Widget build(BuildContext context) {
    final px = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
    final Widget art = SizedBox.square(
      dimension: size,
      child: Image.asset(
        item.asset,
        // 小さく見せるときは、小さく読む（一覧でメモリを使いすぎない）
        cacheWidth: px < 384 ? px : null,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => Center(
          child: Text(
            item.emoji,
            textScaler: TextScaler.noScaling,
            style: TextStyle(fontSize: size * 0.68, height: 1.1),
          ),
        ),
      ),
    );
    return ExcludeSemantics(
      child: silhouette
          ? ColorFiltered(
              colorFilter: const ColorFilter.mode(
                Color(0xFFB9BDB4),
                BlendMode.srcIn,
              ),
              child: art,
            )
          : art,
    );
  }
}
