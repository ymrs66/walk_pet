import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:walk_pet/data/db/storage_locations.dart';

/// 内部テスト版（iOS）：ゲーム用 DB のフォルダを、DB を開く前にバックアップの対象外にする。
/// 対象外にできなければ保存先として使わない（報告書81）。
void main() {
  late Directory tmp;
  late StorageLocations loc;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('walkpet_backup_');
    loc = StorageLocations.inDirectory(p.join(tmp.path, 'Documents'));
  });

  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  group('InternalTestBackup.requireGameDirExcluded', () {
    test('iOS：フォルダを作り、フォルダごと対象外にしてから保存先を返す', () async {
      List<String>? asked;
      final r = await InternalTestBackup.requireGameDirExcluded(
        loc,
        isIOS: true,
        excluder: (paths) async {
          asked = paths;
          // ネイティブは「存在するもの」にしか付けられない
          return paths.every((x) => Directory(x).existsSync());
        },
      );
      expect(r, same(loc));
      expect(asked, [p.dirname(loc.gameDbPath)]);
      expect(Directory(p.dirname(loc.gameDbPath)).existsSync(), isTrue);
    });

    test('iOS：対象外にできなかったら StorageUnavailable（保存を続けない）', () async {
      await expectLater(
        InternalTestBackup.requireGameDirExcluded(
          loc,
          isIOS: true,
          excluder: (_) async => false,
        ),
        throwsA(isA<StorageUnavailable>()),
      );
    });

    test('iOS：ネイティブの呼び出しが失敗しても StorageUnavailable', () async {
      await expectLater(
        InternalTestBackup.requireGameDirExcluded(
          loc,
          isIOS: true,
          excluder: (_) async => throw Exception('channel error'),
        ),
        throwsA(isA<StorageUnavailable>()),
      );
    });

    test('iOS 以外：何もしない（ネイティブを呼ばない）', () async {
      var called = false;
      final r = await InternalTestBackup.requireGameDirExcluded(
        loc,
        isIOS: false,
        excluder: (_) async {
          called = true;
          return false;
        },
      );
      expect(r, same(loc));
      expect(called, isFalse);
    });
  });
}
