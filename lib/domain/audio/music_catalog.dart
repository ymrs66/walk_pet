import 'package:flutter/foundation.dart';

import '../pets/growth.dart';
import '../pets/species.dart';

/// 曲の解放条件。いまは「最初から」と「その種族を迎えたら」だけ。
/// 目標の達成などで解放する曲を作るときは、ここに種類を足す（解放ずみかは [isOpen] だけで決める）
@immutable
class SongUnlock {
  const SongUnlock.always() : speciesId = null;
  const SongUnlock.species(String this.speciesId);

  final String? speciesId;

  /// 解放ずみか。[discoveries] は図鑑の記録（解放のための保存はふやさない）
  bool isOpen(Set<String> discoveries) {
    final id = speciesId;
    return id == null || discoveries.contains(DiscoveryKey.species(id));
  }
}

/// 1 曲の情報。音源は `assets/audio/<id>.m4a`（台帳は tool/audio_sources.json）
@immutable
class SongDef {
  const SongDef(
    this.id, {
    this.title,
    this.note,
    this.loop = true,
    this.species = const {},
    this.unlock = const SongUnlock.always(),
  });

  /// 曲の ID。音源のファイル名と同じ。設定に保存するので、公開したあとは変えない
  final String id;

  /// 曲名。決まっていなければ null（[displayTitle] が種族名から作る）
  final String? title;

  /// 設定の一覧に出す、ひとこと
  final String? note;
  final bool loop;

  /// この曲をメインテーマにする種族
  final Set<String> species;
  final SongUnlock unlock;

  /// 画面に出す曲名。**解放ずみの曲にだけ使う**（種族名が入ることがあるため）
  String get displayTitle =>
      title ??
      (species.isEmpty ? id : '${SpeciesCatalog.byId(species.first).name}のテーマ');
}

/// 曲の一覧と、ホームでかける曲の決まり（Phase 5d。報告書 105）。
///
/// 種族のテーマを足すとき：`assets/audio/bgm_<種族ID>.m4a` を置き、台帳を書きかえ、
/// 曲名が決まったら下の [songs] に `title` を入れる。画面のコードは変えない。
class MusicCatalog {
  /// 共通のホーム曲。専用のテーマの音源がない種族は、これを使う
  static const common = 'bgm_home';
  static const night = 'bgm_home_night';

  static const songs = <SongDef>[
    SongDef(common, title: 'Sunny Meadow Friends', species: {'sanpodori'}),
    SongDef(night, title: '夜のホーム'),
    SongDef('bgm_island', title: 'Island Discovery', note: 'あしあと島の曲'),
    SongDef(
      'bgm_ashipo',
      species: {'ashipo'},
      unlock: SongUnlock.species('ashipo'),
    ),
    SongDef(
      'bgm_arukinoko',
      species: {'arukinoko'},
      unlock: SongUnlock.species('arukinoko'),
    ),
    SongDef(
      'bgm_pokke',
      species: {'pokke'},
      unlock: SongUnlock.species('pokke'),
    ),
    SongDef(
      'bgm_koromichi',
      species: {'koromichi'},
      unlock: SongUnlock.species('koromichi'),
    ),
    SongDef(
      'bgm_mofuashi',
      species: {'mofuashi'},
      unlock: SongUnlock.species('mofuashi'),
    ),
    SongDef(
      'bgm_yomichiboshi',
      species: {'yomichiboshi'},
      unlock: SongUnlock.species('yomichiboshi'),
    ),
    SongDef(
      'bgm_chizurin',
      species: {'chizurin'},
      unlock: SongUnlock.species('chizurin'),
    ),
    SongDef(
      'bgm_fairy',
      species: {'fairy'},
      unlock: SongUnlock.species('fairy'),
    ),
    SongDef(
      'bgm_werewolf',
      species: {'werewolf'},
      unlock: SongUnlock.species('werewolf'),
    ),
    SongDef(
      'bgm_dwarf',
      species: {'dwarf'},
      unlock: SongUnlock.species('dwarf'),
    ),
    SongDef('bgm_evolve', title: '進化・発見のジングル', loop: false),
  ];

  static SongDef? byId(String? id) {
    for (final s in songs) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// 種族のメインテーマ（なければ null）
  static SongDef? themeOf(String speciesId) {
    for (final s in songs) {
      if (s.species.contains(speciesId)) return s;
    }
    return null;
  }

  /// ホームでかける曲の ID を、使いたい順に返す（音源がない物は、再生のときにとばす）。
  ///
  /// - 好きな曲（[chosen]）：時間帯・パートナーに関係なく、いちばん先
  /// - おまかせ：夜なら夜の曲 → 種族のテーマ → 共通のホーム曲
  /// - 選んだ曲がまだ解放されていない（データを替えた・初期化した）ときは、おまかせと同じ
  static List<String> homeSongs({
    required String speciesId,
    required bool night,
    String? chosen,
    Set<String> discoveries = const {},
  }) {
    final song = byId(chosen);
    return <String>{
      if (song != null && song.loop && song.unlock.isOpen(discoveries)) song.id,
      if (night) MusicCatalog.night,
      ?themeOf(speciesId)?.id,
      common,
    }.toList();
  }
}
