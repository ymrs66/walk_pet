import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/pet_assets.dart';
import '../../providers/growth_providers.dart';
import 'lively_pet.dart';

/// ごほうびのダイアログに出す、大よろこびのパートナー（Phase 4）。
/// 表示したら 1 回だけ喜ぶ（うれしい顔・ジャンプ・ハート・キラキラ・うしろの光）。
/// 新しい育成が使えないとき（旧データで動いているとき）は何も出さない。
class JoyPet extends ConsumerStatefulWidget {
  const JoyPet({super.key, this.size = 96});
  final double size;

  @override
  ConsumerState<JoyPet> createState() => _JoyPetState();
}

class _JoyPetState extends ConsumerState<JoyPet> {
  final _pet = LivelyPetController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pet.cheer();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(growthSupportedProvider)) return const SizedBox.shrink();
    final g = ref.watch(growthProvider);
    return LivelyPet(
      pet: g,
      expression: PetExpression.happy,
      size: widget.size,
      onTap: () => _pet.cheer(),
      controller: _pet,
    );
  }
}
