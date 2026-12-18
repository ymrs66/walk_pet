import 'package:flutter/foundation.dart';

import 'music_catalog.dart';

/// BGM・SE の一覧（Phase 4c。報告書 84・85）。
///
/// 音源は `assets/audio/<名前>.<拡張子>` に置く。拡張子は [AudioCatalog.extensions] の順に探す
/// （曲は m4a。短い効果音・ジングルは、すぐ鳴る wav でもよい）。**正式音源は公開リポジトリに入れない**
/// （`.gitignore` で除外。ビルドするマシンでだけ置く）。音源がなければ鳴らさないだけ。
enum BgmTrack {
  /// メイン BGM（Phase 4o からは、どの画面でもこれ 1 つ。実際の曲は [MusicCatalog.mainSongs]）
  home('bgm_home'),

  /// 進化の短いジングル（ループしない。孵化は [SoundEffect.hatch] を使う）
  evolve('bgm_evolve', loop: false);

  const BgmTrack(this.file, {this.loop = true});
  final String file;
  final bool loop;
}

enum SoundEffect {
  tap('se_tap'),
  feed('se_feed'),
  love('se_love'),
  reward('se_reward'),
  pet('se_pet'),
  areaOpen('se_area_open'),
  hatch('se_hatch');

  const SoundEffect(this.file);
  final String file;
}

class AudioCatalog {
  static const dir = 'audio';
  static const extensions = ['m4a', 'wav', 'mp3'];

  /// アセットの一覧から、名前 → 使うファイル（`audio/xxx.m4a`）を決める
  static Map<String, String> resolve(Iterable<String> assetKeys) {
    final out = <String, String>{};
    final keys = assetKeys.toSet();
    for (final name in [
      for (final t in BgmTrack.values) t.file,
      for (final s in MusicCatalog.songs) s.id,
      for (final s in SoundEffect.values) s.file,
    ]) {
      for (final ext in extensions) {
        final key = 'assets/$dir/$name.$ext';
        if (keys.contains(key)) {
          out[name] = '$dir/$name.$ext';
          break;
        }
      }
    }
    return out;
  }
}

/// サウンドの設定（端末に保存。育成データとは別なので、データを初期化しても残る）
@immutable
class AudioSettings {
  const AudioSettings({
    this.bgmOn = true,
    this.bgmVolume = 0.6,
    this.seOn = false,
    this.seVolume = 0.8,
    this.homeSong,
  });

  /// 最初は BGM だけオン（Build 20 のプレイテストの結果。Phase 4o）。
  /// 保存した設定があれば、いつもそちらを使う（オフにした人を勝手にオンへ戻さない）
  static const initial = AudioSettings();

  final bool bgmOn;
  final double bgmVolume;
  final bool seOn;
  final double seVolume;

  /// メイン BGM に選んだ曲（[SongDef.id]）。null は「キャラクターにおまかせ」
  final String? homeSong;

  static const keyBgmOn = 'audio_bgm_on';
  static const keyBgmVolume = 'audio_bgm_vol';
  static const keySeOn = 'audio_se_on';
  static const keySeVolume = 'audio_se_vol';
  static const keyHomeSong = 'audio_home_song';

  AudioSettings copyWith({
    bool? bgmOn,
    double? bgmVolume,
    bool? seOn,
    double? seVolume,
  }) => AudioSettings(
    bgmOn: bgmOn ?? this.bgmOn,
    bgmVolume: (bgmVolume ?? this.bgmVolume).clamp(0.0, 1.0),
    seOn: seOn ?? this.seOn,
    seVolume: (seVolume ?? this.seVolume).clamp(0.0, 1.0),
    homeSong: homeSong,
  );

  /// ホームの曲を変える（null で「キャラクターにおまかせ」）
  AudioSettings withHomeSong(String? id) => AudioSettings(
    bgmOn: bgmOn,
    bgmVolume: bgmVolume,
    seOn: seOn,
    seVolume: seVolume,
    homeSong: id,
  );

  @override
  bool operator ==(Object other) =>
      other is AudioSettings &&
      other.bgmOn == bgmOn &&
      other.bgmVolume == bgmVolume &&
      other.seOn == seOn &&
      other.seVolume == seVolume &&
      other.homeSong == homeSong;

  @override
  int get hashCode => Object.hash(bgmOn, bgmVolume, seOn, seVolume, homeSong);
}
