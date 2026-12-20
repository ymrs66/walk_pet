import '../island/island.dart';
import '../items/special_items.dart';
import '../pets/pet_care.dart';
import '../pets/growth.dart';
import '../pets/species.dart';
import '../services/rewarded_ad_limiter.dart';
import '../services/walk_streak.dart';

/// 遊び方の説明 1 つ（Phase 4l）
class HelpTopic {
  const HelpTopic({
    required this.id,
    required this.emoji,
    required this.title,
    required this.lead,
    required this.points,
    this.hint,
  });

  final String id;
  final String emoji;
  final String title;

  /// いちばん大事なこと（1 文）
  final String lead;
  final List<String> points;

  /// はじめてその画面を開いたときに 1 回だけ出す短い説明（null なら出さない）
  final String? hint;
}

/// 遊び方の説明は**ここだけ**に書く。ヘルプ画面・おやすみ券や住人の説明・はじめてのヒントは、
/// どれもここを使う。数値は決まり（Config）から作り、説明と動きがずれないようにする。
///
/// ネタバレになること（まだ見ていない種族・エリアの名前、分岐の条件など）は書かない。
class HelpTopics {
  /// 当日に確認する決まりの、いちばん短い説明（ホームの案内・初回の案内・きろくで使う）
  static const todayOnly = 'きょう歩いた分は、今日中にペットに会いに来ることで成長につながるよ！';

  static const _streak = WalkStreakConfig();
  static const _island = IslandConfig.current;

  static final steps = HelpTopic(
    id: 'steps',
    emoji: '🚶',
    title: '歩数と育ち方',
    lead: '歩いた歩数が「育成エネルギー」になって、パートナーが育ちます。',
    points: const [
      todayOnly,
      'アプリを開いたときに、きょうの歩数が とどきます。1歩で、育成エネルギーが1ふえます',
      '1日に何回 開いてもだいじょうぶ。前に開いたあとに歩いた分だけ、ふえます',
      '日付がかわると、前の日の まだとどいていない歩数は 反映されません。'
          '1日のおわりに 会いにくると、たくさん とどきます',
      '育つのは、いまパートナーにしている子だけです',
      'ごはんをあげなくても、しばらく遊べなくても、ペットが弱ったり いなくなったりはしません。来られるときに 会いに来てね',
    ],
  );

  static final growth = HelpTopic(
    id: 'growth',
    emoji: '🌱',
    title: '成長とすがた',
    lead: 'たまご → ベビー → こども → おとな → ひかり の順に育ちます。',
    points: [
      'たまごからの育成エネルギーの合計で 育ちます。めやすは たまごによって ちがいます',
      // 種族の名前は「育ててのおたのしみ」なので、たまごの名前で書く
      for (final s in SpeciesCatalog.released)
        '${s.stageNames[0]}：ベビー ${_n(s.growth.baby)}、こども ${_n(s.growth.child)}、'
            'おとな ${_n(s.growth.adult)}、ひかり ${_n(s.growth.light)}',
      'おとなになるときに、2つのすがたから すきなほうを えらべます。どちらがよい・わるいは ありません',
      'えらぶまでのあいだも、歩いた分は むだになりません',
      '「ゆめのすがた」は、しばらくの間だけの変身です。時間がたつと もとのすがたに もどります',
    ],
  );

  static final affinity = HelpTopic(
    id: 'affinity',
    emoji: '💗',
    title: 'なかよし度と性格',
    lead: 'なでたり ごはんをあげたりすると、なかよし度（ハート）が上がります。',
    points: [
      'なでて上がるのは 1日${GrowthConfig.touchDailyLimit}回までです',
      '性格によって、なでたときの反応や 話すことが ちがいます',
      'つづけて何回もなでると、つかれたり おこったりすることがあります。すこし待つと 機嫌がなおります',
      '夜やおひるねの時間は、眠っていることがあります。なでると 目をさますよ。'
          '寝起きが わるい子もいるけれど、すこし待つと なおります',
      'いまの機嫌や 満腹度は、名前の下の「ステータス」で 見られます',
      'なかよし度は 育つ速さには かかわりません',
      '「仲良し」「大の仲良し」「最高の相棒」になるほど、その子が島を探索したとき 素材を見つけやすくなります',
      '「最高の相棒」が いちばん上です。そのあとも なかよし度の数は ふえていきますが、'
          '見つけやすさは 同じです。日がたっても 下がりません',
      'プレゼント（島の素材）には 好みがあります。どれをおくっても なかよし度は 上がり、'
          '一度おくった物の好みは プロフィールに のこります',
    ],
  );

  static final food = HelpTopic(
    id: 'food',
    emoji: '🍽️',
    title: 'ごはんと好み',
    lead: 'ごはんは、なかよしになるためのものです。',
    points: const [
      '種族ごとに「だいすき」と「ちょっとにがて」な食べ物があります。だいすきだと なかよし度が 少し多く上がります',
      'にがてな物も ちゃんと食べます。なかよし度が 下がることは ありません',
      '食べると「満腹度」も 回復します。時間がたつと すこしずつ へりますが、'
          'おなかがすいても 弱ったり、なかよし度が下がったりは しません',
      'おなかいっぱいだと、食べるのを ことわることがあります。食材は へりません。'
          'すこし 時間をおくと、また 食べます',
      '食材は、歩いた歩数の おみやげで もらえます',
    ],
    hint: 'ごはんをあげると なかよし度 が上がるよ。すきな食べ物は 子によって ちがうよ',
  );

  static final island = HelpTopic(
    id: 'island',
    emoji: '🏝️',
    title: 'あしあと島と霧',
    lead: '歩くほど霧が晴れて、新しいエリアが見つかります。',
    points: [
      'どの子を育てていても、島の探索は いっしょに進みます',
      'その日に ${_n(_island.stepsPerSlot)}歩あるくごとに 1回、島のだれかが探索します'
          '（1日${_island.maxSlotsPerDay}回まで）。ときどき 素材を見つけてきます',
      '何も見つからない日も あります。そんな日は「島のできごと」で、どんな1日だったか 聞いてみてね',
      '見つけた物は、日がたっても なくなりません。すきなときに 受け取れます',
      '新しいエリアが見つかると、そこで 見つかる素材も ふえていきます',
      '夜のできごとは ゲームの中のお話です。夜に歩く必要は ありません',
    ],
    hint: '歩くほど 霧が晴れて、新しい場所が 見つかるよ',
  );

  static const residents = HelpTopic(
    id: 'residents',
    emoji: '🏠',
    title: '島の住人',
    lead: 'おとなになったペットは、島の住人として いっしょに暮らせます。',
    points: [
      'ペットがおとなになると、新しいたまごを迎えられます',
      '新しいたまごを迎えると、それまでの子は島の住人になります',
      '住む場所は、その子の好きな場所に自動で決まります（配置の操作はいりません。まだ霧の中なら草原で待っています）',
      '住人をタップすると、おしゃべり・なでる・おくりものができます',
      'パートナーは「なかま」からいつでも交代できます',
      '一度に育てられるのは、パートナーとたまごも入れて ${PetCare.maxRaising}匹までです',
      'おとなになった子には「島で暮らしてもらう」ことも できます。お別れではありません。'
          'いつでも会えて、枠があいていれば また お迎えできます',
    ],
  );

  static final restTicket = HelpTopic(
    id: 'rest_ticket',
    emoji: '🎫',
    title: 'おやすみ券',
    lead: '歩けなかった日や 来られなかった日に、連続記録（🔥）を1日守ってくれる券です。',
    points: [
      'アプリを開かなかった日や、${_streak.successSteps}歩に届かなかった日に、自動で1枚使います（操作はいりません）',
      '次にアプリを開いたときに、あいた日の分を まとめて使います。'
          '全部の日を守れないときは、券は使わずに残り、連続記録は また1日目から始まります（さいこう記録は残ります）',
      'アプリを開いたのに 歩数を取得できなかった日は、連続記録は とぎれず、券も使いません',
      '${_streak.ticketEvery}日続けて歩くと1枚もらえます（${_streak.maxTickets}枚まで持てます）',
      'おみやげ（食材）や育成エネルギーは増えません。守るのは連続記録だけです',
    ],
  );

  static const goals = HelpTopic(
    id: 'goals',
    emoji: '🏅',
    title: 'ちいさな目標と称号',
    lead: '遊んでいるうちに、目標が ひとりでに達成されていきます。',
    points: [
      '期限はありません。できなくても、なにも へりません',
      '一度達成した目標は、連続記録が とぎれても そのままです',
      '目標によっては、どうぐ や「称号」がもらえます。称号は「きろく」から えらべます',
    ],
  );

  static final items = HelpTopic(
    id: 'items',
    emoji: '🎒',
    title: '特別などうぐ',
    lead: '使うと、しばらくの間 うれしい効果がある どうぐです。',
    points: [
      for (final i in SpecialItems.all) '${i.emoji} ${i.name}：${i.description}',
      '同じどうぐの効果は 重なりません。終わってから また使えます',
      '歩数の どうぐは、使う前に アプリへ とどいていた歩数には効きません。'
          'ウォッチなどから その日のうちに あとで とどいた歩数には、使う前に歩いた分でも 効くことがあります',
      '実際の歩数や、ヘルスケアの記録は 変わりません',
    ],
    hint: 'どうぐは 使うと しばらく効果がつづくよ。いそがなくても なくならないよ',
  );

  static const ads = HelpTopic(
    id: 'ads',
    emoji: '🎬',
    title: '動画でもらう食材',
    lead: '見たいときだけ、動画広告を見て 食材をもらえます。',
    points: [
      '1日${RewardedAdLimiter.dailyLimit}回までです。見なくても、遊べなくなることは ありません',
      'とちゅうで閉じると もらえませんが、回数は へりません',
    ],
  );

  /// 歩数がとどかないとき。OS ごとに見る場所がちがう
  static HelpTopic stepsTrouble({required bool isIOS}) => HelpTopic(
    id: 'steps_trouble',
    emoji: '🔧',
    title: '歩数がとどかないとき',
    lead: '上から順に ためしてみてください。',
    points: [
      'アプリを開きなおして、少し待ちます（歩数の記録が とどくまで、時間がかかることがあります）',
      if (isIOS) ...[
        '「ヘルスケア」アプリで、今日の歩数が記録されているか 確認します',
        'ヘルスケアの「共有」→「アプリ」→「あるくペット」で、「歩数」の読み取りがオンか 確認します',
      ] else ...[
        '「ヘルスコネクト」で、あるくペットに「歩数」の読み取りが 許可されているか 確認します',
        'お使いの歩数計アプリ（Google Fit など）が、ヘルスコネクトへ歩数を 書き込む設定か 確認します',
        '端末の設定 →「アプリ」→「あるくペット」で、「身体活動」の権限を 確認します',
      ],
      'ウォッチの歩数は、スマートフォンと同期したあとに とどきます',
      '反映されるのは、その日のうちに アプリを開いて とどいた歩数です。'
          'ウォッチを使っているときは、同期したあとに アプリを開いてみてください',
      if (isIOS) '読み取りが オフのときも「0歩」と表示されます（アプリからは 見分けられません）',
    ],
  );

  static List<HelpTopic> all({required bool isIOS}) => [
    steps,
    growth,
    affinity,
    food,
    island,
    residents,
    restTicket,
    goals,
    items,
    ads,
    stepsTrouble(isIOS: isIOS),
  ];

  static String _n(int n) => n.toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]},',
  );
}
