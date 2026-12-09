// ホーム画面の部品（Phase 1a 手順7で home_screen.dart から分割。表示・動作は変更なし）
import 'package:flutter/material.dart';
import '../../../data/models/inventory_item.dart';

// =============================================================
// Inventory Shortcut — もちもの導線
// =============================================================

class InventoryShortcut extends StatelessWidget {
  final List<InventoryItem> inventory;
  final VoidCallback onTap;

  const InventoryShortcut({
    super.key,
    required this.inventory,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // 在庫がなければ非表示
    final totalCount = inventory.fold<int>(0, (sum, item) => sum + item.count);
    if (totalCount <= 0) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: const Text('🍽️', style: TextStyle(fontSize: 18)),
        label: Text(
          'ごはんをあげる（もちもの $totalCount個）',
          style: const TextStyle(fontSize: 14),
        ),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          side: BorderSide(color: Colors.brown.shade200),
        ),
      ),
    );
  }
}
