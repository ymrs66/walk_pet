import 'package:flutter/widgets.dart' show StringCharacters;

/// ペットの名前（個体名）のルール（報告書24 §5、Phase 1a 手順9）
class PetName {
  PetName._();

  /// 最大文字数（見た目の1文字 = 書記素クラスタで数える。絵文字の 👨‍👩‍👧 も1文字）
  static const maxLength = 10;

  /// デフォルトの名前（空欄・空白だけのときに戻す名前）
  static const defaultName = 'ぴよすけ';

  /// 入力された名前を保存する形に整える。
  ///
  /// - 改行・タブは空白にする
  /// - 前後の空白（全角スペースを含む）を取り除く
  /// - 空欄・空白だけならデフォルト名
  /// - [maxLength] 文字を超える分は切り捨てる（入力欄でも制限している）
  static String normalize(String input) {
    final oneLine = input.replaceAll(RegExp(r'[\r\n\t]+'), ' ');
    final trimmed = oneLine.replaceAll(RegExp(r'^[\s　]+|[\s　]+$'), '');
    if (trimmed.isEmpty) return defaultName;
    final chars = trimmed.characters;
    if (chars.length <= maxLength) return trimmed;
    return chars.take(maxLength).toString();
  }

  /// 見た目の文字数
  static int lengthOf(String name) => name.characters.length;
}
