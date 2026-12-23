import 'package:flutter/widgets.dart';

/// 端末の設定で、文字を大きくしているか（ふつうの大きさの見た目は変えないための境目）
bool isBigText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) > 11.5;

/// 名前などの行数の上限。文字が大きいときは、途中で切らずに最後まで折り返す
int linesFor(BuildContext context, int normal) =>
    isBigText(context) ? 20 : normal;
