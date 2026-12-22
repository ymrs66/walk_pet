import 'dart:ui';

import 'growth.dart';

/// おとなの分岐
class BranchDef {
  const BranchDef(this.id, this.name, this.description);
  final String id;
  final String name;
  final String description;
}

/// 待機中の動きの癖（仮素材で試す種族ごとの動き）
enum IdleStyle { hop, waddle, sway, float, roll }

/// 種族の定義（Phase 2b）。名前・説明・色は企画の暫定値（報告書72・引き継ぎ資料）。
class SpeciesDef {
  const SpeciesDef({
    required this.id,
    required this.name,
    required this.defaultName,
    required this.description,
    required this.stageNames,
    required this.branches,
    required this.eggColor,
    required this.eggPattern,
    required this.accent,
    this.growth = GrowthConfig.slow,
    this.initial = false,
    this.released = false,
    this.unlockArea = 'meadow',
    this.hint,
    this.idle = IdleStyle.hop,
    this.lightName,
  });

  final String id;
  final String name;
  final String defaultName;
  final String description;

  /// たまご・ベビー・こどもの名前
  final List<String> stageNames;
  final List<BranchDef> branches;
  final Color eggColor;
  final Color eggPattern;
  final Color accent;

  /// 成長に必要な育成エネルギー（たまごからの累積。1 歩 = 1）。種族ごとに変えられる
  final GrowthConfig growth;

  /// はじめから迎えられる種族（初期の 3 種族）
  final bool initial;

  /// 一般公開の対象か（Phase 4i）。**公開する・しないはここだけで切り替える**。
  /// false の種族は、開発中の確認（`DevTools.showCandidates`）でだけ選べる・見える。
  /// 島のエリアによる解放（[unlockArea]）とは別の設定
  final bool released;

  /// このエリアが開くと、たまごを迎えられる（`IslandCatalog.areas` の ID。暫定）。
  /// 'meadow' は最初から開いている
  final String unlockArea;

  /// この種族だけの、ふれあい方のヒント（なければ性格のヒント）
  final String? hint;
  final IdleStyle idle;
  final String? lightName;

  BranchDef? branch(String? id) {
    for (final b in branches) {
      if (b.id == id) return b;
    }
    return null;
  }

  /// 段階（と分岐）の名前
  String formName(GrowthStage stage, String? branchId) => switch (stage) {
    GrowthStage.egg => stageNames[0],
    GrowthStage.baby => stageNames[1],
    GrowthStage.child => stageNames[2],
    GrowthStage.adult => branch(branchId)?.name ?? 'おとな',
    GrowthStage.light => lightName ?? 'ひかりの$name',
  };
}

/// 種族の一覧（ID は既存の `sanpodori` と素材一覧 CSV の候補 ID。変えない）
class SpeciesCatalog {
  static const all = <SpeciesDef>[
    SpeciesDef(
      id: 'sanpodori',
      name: 'さんぽどり',
      defaultName: 'ぴよすけ',
      description: 'まるい鳥。好奇心いっぱいで、木の実や食材をみつけるのがとくい。',
      stageNames: ['しろいたまご', 'ひよこ', 'わかどり'],
      branches: [
        BranchDef('genki', 'げんきどり', '白いからだと虹色の尾羽。まいにち元気いっぱい。'),
        BranchDef('tabi', 'たびどり', '黄色いからだにリュック。遠くの道が大好き。'),
      ],
      eggColor: Color(0xFFF7F3F0),
      eggPattern: Color(0xFFF7B7B0),
      accent: Color(0xFF8CC26B),
      initial: true,
      released: true,
      growth: GrowthConfig(baby: 1000, child: 5000, adult: 20000),
      idle: IdleStyle.waddle,
      lightName: 'ひかりのとり',
    ),
    SpeciesDef(
      id: 'ashipo',
      name: 'あしぽ',
      defaultName: 'てくた',
      description: '肉球のかたちの元気な子。足あとをたどって落とし物をみつける。',
      stageNames: ['肉球もようのたまご', 'ちびあしぽ', 'あしぽ'],
      branches: [
        BranchDef('kake', 'かけあしぽ', '走るのが大好き。足がはやい。'),
        BranchDef('nonbiri', 'のんびりあしぽ', 'ゆっくり歩いて、景色を楽しむ。'),
      ],
      eggColor: Color(0xFFFFB45C),
      eggPattern: Color(0xFFFFE3B0),
      accent: Color(0xFF7FD1B9),
      initial: true,
      released: true,
      growth: GrowthConfig(baby: 1000, child: 6000, adult: 25000),
      idle: IdleStyle.hop,
      lightName: 'ひかりのあしあと',
    ),
    SpeciesDef(
      id: 'arukinoko',
      name: 'あるきのこ',
      defaultName: 'しめじろう',
      description: '水玉のかさのきのこ。のんびり屋で、植物にくわしい。',
      stageNames: ['水玉もようのたまご', 'きのこの芽', 'あるきのこ'],
      branches: [
        BranchDef('mori', 'もりのこ', '葉っぱのマントがりっぱになった森の子。'),
        BranchDef('yoru', 'よるのこ', '夜にほんのり光るきのこ。'),
      ],
      eggColor: Color(0xFFE86A5C),
      eggPattern: Color(0xFFFFF4DC),
      accent: Color(0xFF9BCB6B),
      initial: true,
      released: true,
      growth: GrowthConfig(baby: 1000, child: 7000, adult: 30000),
      idle: IdleStyle.sway,
      lightName: 'ひかりのきのこ',
    ),
    SpeciesDef(
      id: 'pokke',
      name: 'ぽっけ',
      defaultName: 'ぽっくん',
      description: 'おなかのポケットに おみやげをいれて届ける、島の配達係。人なつっこくて、世話好き。',
      stageNames: ['ミルクティー色のたまご', 'ちびぽっけ', 'ぽっけ'],
      branches: [
        BranchDef('a', 'たびぽっけ', 'かばんをさげて、遠くまで届けに行く。'),
        BranchDef('b', 'おうちぽっけ', 'ポケットはいつもあったかい。おかえりを言うのが好き。'),
      ],
      eggColor: Color(0xFFE8CFA8),
      eggPattern: Color(0xFF6F8FB8),
      accent: Color(0xFF6F8FB8),
      unlockArea: 'hill',
      hint: 'おしゃべりするのが大好き。ひとりの時間が長いと、ちょっぴり さびしがるよ',
    ),
    SpeciesDef(
      id: 'koromichi',
      name: 'ころみち',
      defaultName: 'ころすけ',
      description: '苔の生えた丸い石。照れ屋で無口だけど、仲間思い。歩くほど磨かれる。',
      stageNames: ['石もようのたまご', 'ちびころみち', 'ころみち'],
      branches: [
        BranchDef('hidamari', 'ひだまり石', '日なたで光るあたたかい石。'),
        BranchDef('shibuki', 'しぶき石', '水辺で磨かれたつやつやの石。'),
      ],
      eggColor: Color(0xFFB8B3AA),
      eggPattern: Color(0xFF8FB37A),
      accent: Color(0xFF8FB37A),
      idle: IdleStyle.roll,
      unlockArea: 'river',
      hint: '返事は「……ころ」だけでも、ちゃんと よろこんでいるよ。ゆっくり 仲良くなろう',
    ),
    SpeciesDef(
      id: 'mofuashi',
      name: 'もふあし',
      defaultName: 'もこな',
      description: 'ふわふわの毛玉。季節の風をあつめるのが好きな、さむがりの甘えん坊。',
      stageNames: ['ふわふわのたまご', 'ちびもふあし', 'もふあし'],
      branches: [
        BranchDef('a', 'ぽかぽかもふ', '毛がたっぷり。そばにいると、あったかい。'),
        BranchDef('b', 'そよかぜもふ', 'かるい毛が風にゆれる。長い耳がじまん。'),
      ],
      eggColor: Color(0xFFF8C8D4),
      eggPattern: Color(0xFFFFFFFF),
      accent: Color(0xFFF8C8D4),
      idle: IdleStyle.sway,
      unlockArea: 'hill',
      hint: 'なでられるのが大好き。なかよくなるほど、もっと くっついてくるよ',
    ),
    SpeciesDef(
      id: 'yomichiboshi',
      name: 'よみちぼし',
      defaultName: 'きらり',
      description: '夜道を照らす小さな星。静かで、やさしくて、物知り。',
      stageNames: ['星もようのたまご', 'ちびよみちぼし', 'よみちぼし'],
      branches: [
        BranchDef('a', 'ランタンぼし', 'やさしいあかりで、みんなの帰り道を照らす。'),
        BranchDef('b', 'ながれぼし', '夜空をすべるように、すいっと動く。'),
      ],
      eggColor: Color(0xFF2E3A6B),
      eggPattern: Color(0xFFFFE27A),
      accent: Color(0xFFFFE27A),
      idle: IdleStyle.float,
      unlockArea: 'cape',
      hint: 'にぎやかなのは すこし にがて。そっと なでると、あかりが ふわっと ともるよ',
    ),
    SpeciesDef(
      id: 'chizurin',
      name: 'ちずりん',
      defaultName: 'ちずる',
      description: '巻き地図の子。冒険が好きで、きちょうめん。島を歩くほど、からだに地図が描かれる。',
      stageNames: ['地図もようのたまご', 'ちびちずりん', 'ちずりん'],
      branches: [
        BranchDef('a', 'みちしるべ', '新しい小道を、ていねいに描きとめる。'),
        BranchDef('b', 'たからちず', 'どこかに、たからもののしるしがついている。'),
      ],
      eggColor: Color(0xFFF3E6C8),
      eggPattern: Color(0xFFE86A5C),
      accent: Color(0xFFE86A5C),
      unlockArea: 'lighthouse',
      hint: '地図を描くのに むちゅうなことが多いよ。なでるのは ほどほどが うれしいみたい',
    ),
    // ここから 3 種族は、既存の一時変身（ゆめのすがた [DreamForm]）とは別の、たまごから育てる種族。
    // 図鑑のキーも別（`species/fairy` と `form/fairy`）
    SpeciesDef(
      id: 'fairy',
      name: '妖精',
      defaultName: 'フルル',
      description: '花のそばで生まれた妖精。明るくて、いたずら好き。きれいな物に目がない。',
      stageNames: ['花もようのたまご', 'ちび妖精', '妖精'],
      branches: [
        BranchDef('a', 'はなまい妖精', '花びらといっしょに、くるくる舞う。'),
        BranchDef('b', 'あさつゆ妖精', '朝つゆのしずくを、羽にかざる。'),
      ],
      eggColor: Color(0xFFF8D7E8),
      eggPattern: Color(0xFFB7E3A0),
      accent: Color(0xFFB7E3A0),
      idle: IdleStyle.float,
      unlockArea: 'forest',
      hint: 'きぶんが ころころ変わるよ。いたずらしてきたら、あそんでほしい あいず',
    ),
    SpeciesDef(
      id: 'werewolf',
      name: '狼男',
      defaultName: 'ウルフィ',
      description: '大きくて、やさしい狼男。少し怖がりで、夜の森をそっと見守っている。',
      stageNames: ['月もようのたまご', 'ちび狼男', '狼男'],
      branches: [
        BranchDef('a', 'もりのばんにん', '森のみんなの、たよれる見守り役。'),
        BranchDef('b', 'つきよの狼男', '月のあかるい夜は、しっぽがすこしゆれる。'),
      ],
      eggColor: Color(0xFF9C6B45),
      eggPattern: Color(0xFFF3DDB8),
      accent: Color(0xFF3B4A7A),
      unlockArea: 'cape',
      hint: 'からだは大きいけれど、こわがり。はじめは ごはんや おくりもので、ゆっくり なれてもらおう',
    ),
    SpeciesDef(
      id: 'dwarf',
      name: '小人',
      defaultName: 'トンコ',
      description: 'とんがり帽子の職人。手先が器用で、昔話とおしゃべりが大好き。',
      stageNames: ['帽子もようのたまご', 'ちび小人', '小人'],
      branches: [
        BranchDef('a', 'たくみの小人', 'どんな道具も、ちょちょいと直す。'),
        BranchDef('b', 'かたりべの小人', '島の昔話を、たくさん知っている。'),
      ],
      eggColor: Color(0xFFD9534F),
      eggPattern: Color(0xFFFFFFFF),
      accent: Color(0xFF4E7D3A),
      idle: IdleStyle.waddle,
      unlockArea: 'river',
      hint: 'おしゃべりが大好き。たくさん なでても、話を つづけてくれるよ',
    ),
  ];

  static SpeciesDef byId(String id) =>
      all.firstWhere((s) => s.id == id, orElse: () => all.first);

  /// 公開する種族（[SpeciesDef.released]）
  static List<SpeciesDef> get released => [
    for (final s in all)
      if (s.released) s,
  ];

  /// 図鑑・たまご選びに出す種族（[includeCandidates] は開発中の確認用：公開前の種族も）
  static List<SpeciesDef> available({bool includeCandidates = false}) =>
      includeCandidates ? all : released;

  /// 島のエリアが開いて、たまごを迎えられるようになっているか（公開の設定とは別）
  static bool unlocked(SpeciesDef s, Set<String> unlockedAreas) =>
      s.initial || unlockedAreas.contains(s.unlockArea);

  /// たまごを迎えてよい種族か：公開中（か開発中の確認）で、エリアも開いている。
  /// 知らない ID は迎えられない
  static bool canAdopt(
    String id,
    Set<String> unlockedAreas, {
    bool includeCandidates = false,
  }) => available(
    includeCandidates: includeCandidates,
  ).any((s) => s.id == id && unlocked(s, unlockedAreas));

  /// これらのエリアが開いたことで、新しく迎えられるようになる種族
  static List<SpeciesDef> unlockedBy(
    Iterable<String> areas, {
    bool includeCandidates = false,
  }) => [
    for (final s in available(includeCandidates: includeCandidates))
      if (!s.initial && areas.contains(s.unlockArea)) s,
  ];
}

/// 既存の一時変身（ゆめのすがた）。種族とは別に扱う
class DreamForm {
  const DreamForm(this.id, this.name, this.emoji, this.idle);
  final String id;
  final String name;
  final String emoji;

  /// 変身中の動きの癖（Ver.2.1。もとの種族ではなく、このすがたに合わせる）
  final IdleStyle idle;

  /// いまのすがたの動きの癖：変身中はそのすがた、ふだんは種族
  static IdleStyle idleOf(String speciesId, String form) =>
      all.where((f) => f.id == form).firstOrNull?.idle ??
      SpeciesCatalog.byId(speciesId).idle;

  static const all = [
    DreamForm('fairy', 'かわいい妖精', '🧚', IdleStyle.float),
    DreamForm('werewolf', '優しい狼男', '🐺', IdleStyle.sway),
    DreamForm('dwarf', 'おしゃべりな小人', '🧝', IdleStyle.waddle),
  ];
}
