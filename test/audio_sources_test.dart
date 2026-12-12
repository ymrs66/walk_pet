// Phase 5d：音源の台帳（tool/audio_sources.json）が、アプリの一覧とずれていない（報告書 100）
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/domain/audio/audio_catalog.dart';
import 'package:walk_pet/domain/audio/music_catalog.dart';

void main() {
  final sounds =
      (jsonDecode(File('tool/audio_sources.json').readAsStringSync())
              as Map)['sounds']
          as List;

  test('名前とループの有無が、アプリの一覧と同じ', () {
    expect(
      {for (final s in sounds) s['name']: s['loop']},
      {
        for (final s in MusicCatalog.songs) s.id: s.loop,
        for (final s in SoundEffect.values) s.file: false,
      },
    );
  });

  test('場面の曲は、どれも曲の一覧にあり、ループの有無も同じ', () {
    for (final t in BgmTrack.values) {
      expect(MusicCatalog.byId(t.file)?.loop, t.loop, reason: t.file);
    }
  });

  test('曲名は台帳と同じ（決まっている曲だけ）', () {
    for (final s in sounds.where((s) => s['title'] != null)) {
      expect(MusicCatalog.byId(s['name'] as String)?.title, s['title']);
    }
  });

  test('正式音源・仮音源をリポジトリに入れない設定のまま', () {
    final ignore = File('.gitignore').readAsLinesSync();
    expect(ignore, contains('assets/audio/*'));
  });
}
