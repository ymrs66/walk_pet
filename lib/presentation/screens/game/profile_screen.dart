import '../../../core/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/food.dart';
import '../../../domain/island/island.dart';
import '../../../domain/pets/bond.dart';
import '../../../domain/pets/gift_taste.dart';
import '../../../domain/pets/egg_care.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/personality.dart';
import '../../../domain/pets/profile.dart';
import '../../../domain/pets/satiety.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../widgets/pet2/pet_sprite.dart';
import '../../widgets/pet2/pet_status.dart';
import '../items/special_items_view.dart' show boostRemainingText;
import 'dream_dialog.dart';
import 'feed_flow.dart';
import 'home_tab.dart' show fmtNumber;
import 'pet_care.dart';

/// いまの発見の記録から、見せてよい範囲
final profileRevealProvider = Provider<ProfileReveal>(
  (ref) => ProfileReveal(
    discoveries: ref.watch(discoveriesProvider),
    unlockedAreas: ref.watch(islandProvider).unlocked,
    all: ref.watch(revealAllProvider),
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
          if (pet != null) ...[
            _StatusSection(pet: pet),
            const SizedBox(height: 12),
            PetCareActions(pet: pet, visit: true),
            const SizedBox(height: 12),
          ],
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
      ],
    );
  }
}

/// 変身中だけ（Ver.2.1）：もとのすがたに戻るまでの時間と、ゆめのちからの残り
class _DreamStatus extends StatelessWidget {
  const _DreamStatus({required this.pet});
  final PetGrowth pet;

  @override
  Widget build(BuildContext context) {
    final left = pet.formUntil?.difference(AppClock.now());
    final time = left == null || left.isNegative
        ? 'もうすぐ'
        : left.inHours >= 24
        ? 'あと ${left.inDays}日と ${left.inHours % 24}時間'
        : left.inHours >= 1
        ? 'あと ${left.inHours}時間くらい'
        : 'あと すこし';
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              '🌙 ゆめのすがた：$time',
              pet.dreamLeft > 0
                  ? '✨ ゆめのちから：あと ${pet.dreamLeft}回'
                        '${pet.isPartner ? '' : '（おさんぽ相棒のときに はたらくよ）'}'
                  : '✨ ゆめのちから：つかいきったよ（つぎの変身で また たまるよ）',
            ].join('\n'),
            key: const Key('status-dream'),
            style: const TextStyle(fontSize: 13, height: 1.6),
          ),
          const DreamHelpButton(),
        ],
      ),
    );
  }
}

/// いまの状態（Phase 4m）：機嫌・満腹度・なかよし度・そだち・使用中のどうぐ。
/// 性格・好み・得意・ヒントは、下の [ProfileDetails] にある（重複して持たない）
class _StatusSection extends ConsumerWidget {
  const _StatusSection({required this.pet});
  final PetGrowth pet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(petStatusProvider(pet.id));
    final egg = pet.stage == GrowthStage.egg;
    final toNext = Affinity.toNext(pet.affinity);
    final bond = BondLevel.of(pet.affinity);
    final lo = Affinity.levels[pet.hearts];
    final to = pet.nextThreshold;
    // その子に使った効果と、島ぜんたいの効果（パートナーのページにだけ出す）
    final boosts = [
      for (final b in ref.watch(boostsProvider))
        if (!b.ended && (b.petId == pet.id || b.petId == null && pet.isPartner))
          b,
    ];
    return Container(
      key: const Key('pet-status'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEF),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'いまの機嫌：${status.mood.emoji} ${status.mood.label}',
            key: const Key('status-mood'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          if (egg) ...[
            const Text(
              '🥚 きょうのお世話',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            Text(
              EggCare.leftToday(pet),
              key: const Key('status-egg-care'),
              style: const TextStyle(fontSize: 13, height: 1.5),
            ),
            const SizedBox(height: 4),
            const Text('🍙 たまごのあいだは、おなかがすきません'),
          ] else if (pet.isFree)
            const Text('🍙 島で すきなときに 食べているので、おなかは すきません')
          else if (pet.satiety != null)
            StatusGauge(
              label: '🍙 満腹度',
              value: status.satiety / Satiety.max,
              text: '${status.satiety} / ${Satiety.max}',
              textKey: const Key('status-satiety'),
              color: satietyColor(status.satiety),
            ),
          AppetiteNotice(pet: pet),
          StatusGauge(
            label: '💗 なかよし度',
            value: toNext == null
                ? 1
                : (pet.affinity - lo) / (pet.affinity + toNext - lo),
            text:
                '${'♥' * pet.hearts}${'♡' * (5 - pet.hearts)}'
                '　${pet.affinity}（${bond.label ?? Closeness.of(pet.affinity).label}）',
            textKey: const Key('profile-affinity'),
            color: const Color(0xFFEF6C8B),
          ),
          // なかよし度のいいこと（Phase 6-3c）。探索に行くのは、うまれてから
          if (!egg)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                [
                  bond == BondLevel.normal
                      ? 'なかよくなると、島の探索で 素材を見つけやすくなるよ'
                      : '🔍 島の探索：素材の見つけやすさ ${BondLevel.times(bond.findTimes)}',
                  if (bond.next case final n?)
                    '「${n.label}」まで あと ${n.affinity - pet.affinity}'
                  else
                    'いちばん上の なかよしだよ。これからの思い出も 数に のこるよ',
                ].join('\n'),
                key: const Key('status-bond'),
                style: const TextStyle(fontSize: 12, height: 1.5),
              ),
            ),
          if (pet.form != 'normal') _DreamStatus(pet: pet),
          StatusGauge(
            label: '🌱 そだち',
            value: pet.stageProgress,
            text: pet.branchPending
                ? '進化を待っています'
                : '${fmtNumber(pet.energy)} / ${fmtNumber(to)}',
            textKey: const Key('status-energy'),
            color: const Color(0xFF81C784),
          ),
          const SizedBox(height: 4),
          const Text(
            '🎒 使っているどうぐ',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          Text(
            boosts.isEmpty
                ? 'いまは ありません'
                : [
                    for (final b in boosts)
                      '${b.item?.emoji ?? ''} ${b.item?.name ?? b.itemId}'
                          '（${boostRemainingText(b)}${b.petId == null ? '・島ぜんたい' : ''}）',
                  ].join('\n'),
            key: const Key('status-boosts'),
            style: const TextStyle(fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: 6),
          Text(
            'おなかがすいても、弱ったり なかよし度が下がったりはしません',
            style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
          ),
        ],
      ),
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

  /// プレゼントの好み（Phase 6-3b）：おくってわかった物だけ。まだの素材の名前は出さない
  String _gifts(String speciesId) {
    final lines = [
      for (final t in GiftTaste.values)
        [
          for (final m in IslandCatalog.materials)
            if (m.use == MaterialUse.gift &&
                GiftTastes.of(speciesId, m.id) == t &&
                (reveal.all ||
                    GiftTastes.known(reveal.discoveries, speciesId, m.id)))
              '${m.icon}${m.name}',
        ],
    ];
    final out = [
      for (final (i, l) in lines.indexed)
        if (l.isNotEmpty)
          '${GiftTaste.values[i].mark} ${GiftTaste.values[i].label}：${l.join('・')}',
    ];
    return out.isEmpty ? '$unknown（島の素材を おくると わかるよ）' : out.join('\n');
  }

  /// 相性の相手。公開前の種族は、見つけていなければ「？？？」としても出さない
  /// （まだいない種族がいることを、ふだんの画面で見せない）
  String _species(List<String> ids) {
    final shown = [
      for (final id in ids)
        if (reveal.species(id))
          SpeciesCatalog.byId(id).name
        else if (SpeciesCatalog.byId(id).released)
          hidden,
    ];
    return shown.isEmpty ? unknown : shown.join('・');
  }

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
        _Row('gifts', 'プレゼントの好み', _gifts(p.species.id)),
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
