import 'package:flutter/material.dart';

/// 文字だけのタブ。ふつうは [Tab] と同じ見た目で、文字が大きくて入りきらないときだけ
/// 縮める（途中で切れて、名前が読めなくならないように）
class FitTab extends StatelessWidget {
  const FitTab(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Tab(
    child: FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1)),
  );
}
