# TestFlight 2.0.0+19 相当（コミット 2351148・DB 版 8）のデータ

更新テスト `test/db/testflight19_upgrade_test.dart` 用。**作り物で、個人の情報・実際の歩数は入っていない。**

- `walkpet.db`・`no_backup/walkpet_health.db`：ふだんのデータ（12-01〜12-07、ペット 7 匹＝育成枠より多い、使用中のどうぐ・変身の途中・広告の履歴あり）
- `dev_sandbox/`：開発用データ（別のファイル）
- `prefs.json`：SharedPreferences

作り直すとき（ふつうは作り直さない。配った版のデータをそのまま残すことに意味がある）：
1. `git archive 2351148` を別のフォルダに展開し、`make_fixture.dart.txt` を `test/make_fixture_test.dart` として置く
2. 環境変数 `FIXTURE_OUT` に出力先を入れて `flutter test test/make_fixture_test.dart`

DB の版を上げた版を TestFlight に配ったら、その版のフォルダを同じように足す。
