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
    this.initial = false,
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

  /// 初期に迎えられる種族（ほかは開発中だけ表示する候補）
  final bool initial;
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
      idle: IdleStyle.sway,
      lightName: 'ひかりのきのこ',
    ),
    SpeciesDef(
      id: 'pokke',
      name: 'ぽっけ',
      defaultName: 'ぽっくん',
      description: 'おなかのポケットにおみやげをいれて届ける配達係。',
      stageNames: ['ミルクティー色のたまご', 'ちびぽっけ', 'ぽっけ'],
      branches: [
        BranchDef('a', 'おとな（A）', '未定'),
        BranchDef('b', 'おとな（B）', '未定'),
      ],
      eggColor: Color(0xFFE8CFA8),
      eggPattern: Color(0xFF6F8FB8),
      accent: Color(0xFF6F8FB8),
    ),
    SpeciesDef(
      id: 'koromichi',
      name: 'ころみち',
      defaultName: 'ころすけ',
      description: '苔の生えた丸い石。無口だけど仲間思い。歩くほど磨かれる。',
      stageNames: ['石もようのたまご', 'ちびころみち', 'ころみち'],
      branches: [
        BranchDef('hidamari', 'ひだまり石', '日なたで光るあたたかい石。'),
        BranchDef('shibuki', 'しぶき石', '水辺で磨かれたつやつやの石。'),
      ],
      eggColor: Color(0xFFB8B3AA),
      eggPattern: Color(0xFF8FB37A),
      accent: Color(0xFF8FB37A),
      idle: IdleStyle.roll,
    ),
    SpeciesDef(
      id: 'mofuashi',
      name: 'もふあし',
      defaultName: 'もこな',
      description: 'ふわふわの毛玉。季節で色が変わる甘えん坊。',
      stageNames: ['ふわふわのたまご', 'ちびもふあし', 'もふあし'],
      branches: [
        BranchDef('a', 'おとな（A）', '未定'),
        BranchDef('b', 'おとな（B）', '未定'),
      ],
      eggColor: Color(0xFFF8C8D4),
      eggPattern: Color(0xFFFFFFFF),
      accent: Color(0xFFF8C8D4),
      idle: IdleStyle.sway,
    ),
    SpeciesDef(
      id: 'yomichiboshi',
      name: 'よみちぼし',
      defaultName: 'きらり',
      description: '夜道を照らす小さな星。静かで物知り。',
      stageNames: ['星もようのたまご', 'ちびよみちぼし', 'よみちぼし'],
      branches: [
        BranchDef('a', 'おとな（A）', '未定'),
        BranchDef('b', 'おとな（B）', '未定'),
      ],
      eggColor: Color(0xFF2E3A6B),
      eggPattern: Color(0xFFFFE27A),
      accent: Color(0xFFFFE27A),
      idle: IdleStyle.float,
    ),
    SpeciesDef(
      id: 'chizurin',
      name: 'ちずりん',
      defaultName: 'ちずる',
      description: '巻き地図の冒険好き。育てる子か案内役かは未定。',
      stageNames: ['地図もようのたまご', 'ちびちずりん', 'ちずりん'],
      branches: [
        BranchDef('a', 'おとな（A）', '未定'),
        BranchDef('b', 'おとな（B）', '未定'),
      ],
      eggColor: Color(0xFFF3E6C8),
      eggPattern: Color(0xFFE86A5C),
      accent: Color(0xFFE86A5C),
    ),
    // 既存の一時変身（ゆめのすがた）とは別の「将来の独立種族」の候補
    SpeciesDef(
      id: 'fairy',
      name: '妖精',
      defaultName: 'フルル',
      description: '花の妖精。明るくていたずら好き。（変身の「かわいい妖精」とは別の候補）',
      stageNames: ['花もようのたまご', 'ちび妖精', '妖精'],
      branches: [
        BranchDef('a', 'おとな（A）', '未定'),
        BranchDef('b', 'おとな（B）', '未定'),
      ],
      eggColor: Color(0xFFF8D7E8),
      eggPattern: Color(0xFFB7E3A0),
      accent: Color(0xFFB7E3A0),
      idle: IdleStyle.float,
    ),
    SpeciesDef(
      id: 'werewolf',
      name: '狼男',
      defaultName: 'ウルフィ',
      description: '大きくてやさしい。少し怖がり。（変身の「優しい狼男」とは別の候補）',
      stageNames: ['月もようのたまご', 'ちび狼男', '狼男'],
      branches: [
        BranchDef('a', 'おとな（A）', '未定'),
        BranchDef('b', 'おとな（B）', '未定'),
      ],
      eggColor: Color(0xFF9C6B45),
      eggPattern: Color(0xFFF3DDB8),
      accent: Color(0xFF3B4A7A),
    ),
    SpeciesDef(
      id: 'dwarf',
      name: '小人',
      defaultName: 'トンコ',
      description: 'とんがり帽子の職人。おしゃべり。（変身の「おしゃべりな小人」とは別の候補）',
      stageNames: ['帽子もようのたまご', 'ちび小人', '小人'],
      branches: [
        BranchDef('a', 'おとな（A）', '未定'),
        BranchDef('b', 'おとな（B）', '未定'),
      ],
      eggColor: Color(0xFFD9534F),
      eggPattern: Color(0xFFFFFFFF),
      accent: Color(0xFF4E7D3A),
      idle: IdleStyle.waddle,
    ),
  ];

  static SpeciesDef byId(String id) =>
      all.firstWhere((s) => s.id == id, orElse: () => all.first);

  /// 迎えられる種族（[includeCandidates] は開発中の確認用）
  static List<SpeciesDef> available({bool includeCandidates = false}) => [
    for (final s in all)
      if (s.initial || includeCandidates) s,
  ];
}

/// 既存の一時変身（ゆめのすがた）。種族とは別に扱う
class DreamForm {
  const DreamForm(this.id, this.name, this.emoji);
  final String id;
  final String name;
  final String emoji;

  static const all = [
    DreamForm('fairy', 'かわいい妖精', '🧚'),
    DreamForm('werewolf', '優しい狼男', '🐺'),
    DreamForm('dwarf', 'おしゃべりな小人', '🧝'),
  ];
}
