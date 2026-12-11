import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/food.dart';
import '../../../domain/island/island.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/personality.dart';
import '../../../domain/pets/profile.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../widgets/pet2/pet_sprite.dart';

/// 開発用：プロフィールで未発見も見せる（ふつうのデータは変えない）
final profileRevealAllProvider = StateProvider<bool>((ref) => false);

/// いまの発見の記録から、見せてよい範囲
final profileRevealProvider = Provider<ProfileReveal>(
  (ref) => ProfileReveal(
    discoveries: ref.watch(discoveriesProvider),
    unlockedAreas: ref.watch(islandProvider).unlocked,
    all: ref.watch(profileRevealAllProvider),
  ),
);

/// キャラクターのプロフィール（Phase 4h）。
///
/// - 図鑑から：種族の情報だけ（[pet] が null）
/// - なかまから：その子の名前・すがた・なかよし度も出す
/// - 見つけていない種族・エリア・すがたは「？？？」（ネタバレしない）
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key, required this.speciesId, this.petId});

  final String speciesId;

  /// 個体（なかまから開いたとき）
  final String? petId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reveal = ref.watch(profileRevealProvider);
    final pet = petId == null
        ? null
        : ref.watch(petsProvider).where((p) => p.id == petId).firstOrNull;
    final profile = SpeciesProfile.of(speciesId);
    final s = profile.species;
    return Scaffold(
      appBar: AppBar(title: Text(pet?.name ?? s.name)),
      body: ListView(
        key: const Key('profile-list'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          pet != null ? _PetHeader(pet: pet) : _SpeciesHeader(species: s),
          const SizedBox(height: 12),
          ProfileDetails(profile: profile, reveal: reveal, pet: pet),
        ],
      ),
    );
  }
}

class _PetHeader extends StatelessWidget {
  const _PetHeader({required this.pet});
  final PetGrowth pet;

  @override
  Widget build(BuildContext context) {
    final s = SpeciesCatalog.byId(pet.speciesId);
    final dream = pet.form != 'normal'
        ? DreamForm.all.where((f) => f.id == pet.form).firstOrNull
        : null;
    final closeness = Closeness.of(pet.affinity);
    return Column(
      children: [
        PetSprite(
          speciesId: pet.speciesId,
          stage: pet.stage,
          branch: pet.branch,
          form: pet.form,
          size: 150,
        ),
        Text(
          pet.name,
          key: const Key('profile-name'),
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        Text(
          '${s.name}・${s.formName(pet.stage, pet.branch)}'
          '${dream == null ? '' : '（${dream.emoji} ${dream.name}）'}',
          style: TextStyle(color: Colors.grey.shade700),
        ),
        const SizedBox(height: 6),
        Text(
          'なかよし ${'♥' * pet.hearts}${'♡' * (5 - pet.hearts)}'
          '　${pet.affinity}（${closeness.label}）',
          key: const Key('profile-affinity'),
          style: const TextStyle(color: Color(0xFFEF6C8B)),
        ),
      ],
    );
  }
}

class _SpeciesHeader extends ConsumerWidget {
  const _SpeciesHeader({required this.species});
  final SpeciesDef species;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (stage, branch) = ref.watch(profileRevealProvider).bestForm(species);
    return Column(
      children: [
        PetSprite(
          speciesId: species.id,
          stage: stage,
          branch: branch,
          size: 150,
          showBadge: false,
        ),
        Text(
          species.name,
          key: const Key('profile-name'),
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
      ],
    );
  }
}

/// プロフィールの項目（図鑑の種族のページにも、そのまま埋めこむ）
class ProfileDetails extends StatelessWidget {
  const ProfileDetails({
    super.key,
    required this.profile,
    required this.reveal,
    this.pet,
  });

  final SpeciesProfile profile;
  final ProfileReveal reveal;
  final PetGrowth? pet;

  static const unknown = 'まだ わからない';
  static const hidden = '？？？';

  String _foods(List<String> ids) => ids.isEmpty
      ? unknown
      : ids.map((id) => findFoodById(id)?.name ?? id).join('・');

  String _species(List<String> ids) => ids.isEmpty
      ? unknown
      : ids
            .map(
              (id) =>
                  reveal.species(id) ? SpeciesCatalog.byId(id).name : hidden,
            )
            .join('・');

  @override
  Widget build(BuildContext context) {
    final p = profile;
    // たまごのあいだは、性格はまだわからない（なでたときの反応も同じ）
    final egg = pet?.stage == GrowthStage.egg;
    final area = p.favoriteArea;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Row(
          'personality',
          '性格',
          egg ? '$hidden（うまれたら わかるよ）' : p.personality.label,
          sub: egg ? null : p.personality.description,
        ),
        _Row('loves', 'だいすきな食材', _foods(p.loves)),
        _Row('mehs', 'ちょっとにがてな食材', _foods(p.mehs)),
        _Row(
          'ability',
          '得意なこと',
          p.abilityPending ? unknown : p.ability!.name,
          sub: p.abilityPending ? null : p.ability!.description,
        ),
        _Row(
          'area',
          '好きなエリア',
          area == null
              ? unknown
              : reveal.area(area)
              ? IslandCatalog.area(area).name
              : '$hidden（まだ見つけていない ばしょ）',
        ),
        _Row('good', '相性のよい種族', _species(p.goodWith)),
        _Row('bumpy', '相性がでこぼこな種族', _species(p.bumpyWith)),
        _Row('intro', 'しょうかい', p.intro),
        if (!egg) _Row('hint', 'ふれあい方のヒント', p.hint),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.id, this.label, this.value, {this.sub});
  final String id;
  final String label;
  final String value;
  final String? sub;

  @override
  Widget build(BuildContext context) => Container(
    key: Key('profile-$id'),
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: const Color(0xFFF4F8EE),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
        ),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
        if (sub != null)
          Text(sub!, style: const TextStyle(fontSize: 12, height: 1.4)),
      ],
    ),
  );
}
