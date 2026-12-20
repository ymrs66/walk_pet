# 引き継ぎファイル（前の版が書いた本物）

- `format1_testflight24.json`：TestFlight 2.0.0 (24) のコード（`131bc59`）が書き出した、形式 1
- `format2_f815fd9.json`：`f815fd9` のコードが書き出した、形式 2

どちらもテスト用のダミーのペット（公開 3 種族 × 8 とおり）。実際の利用者のデータは入っていない。
`test/db/transfer_file_test.dart` で、いまの版に復元して確かめる。書きかえない。
