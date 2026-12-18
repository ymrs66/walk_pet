import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 下のタブ（ホームの土台 `GameHomeShell` の並び）
enum ShellTab { home, island, inventory, zukan, records }

/// もちものの中のタブ
enum InventoryTab { food, materials, tools }

/// ほかの画面から「このタブを開いて」と頼む（Phase 6-3。[seq] が変わるたびに 1 回）。
/// 開くのは土台の側で、下のナビを押したときと同じ道筋を通る
class TabRequest {
  const TabRequest(this.seq, this.tab, [this.inventory]);
  final int seq;
  final ShellTab tab;
  final InventoryTab? inventory;
}

final tabRequestProvider = StateProvider<TabRequest?>((ref) => null);

void openShellTab(WidgetRef ref, ShellTab tab, [InventoryTab? inventory]) => ref
    .read(tabRequestProvider.notifier)
    .update((r) => TabRequest((r?.seq ?? 0) + 1, tab, inventory));

void openInventoryTab(WidgetRef ref, InventoryTab tab) =>
    openShellTab(ref, ShellTab.inventory, tab);
