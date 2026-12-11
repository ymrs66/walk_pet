/// 素材の差し替えの確認（Phase 2）。正式素材を入れたときに、
/// 大きさ・透過・足もと・余白が決まり（報告 75 の 3.1）どおりかを数字で見る。
///
/// 決まり：512×512、背景は透明、足もとは下から 12%、幅は最大 86%・高さは最大 80%。
class AssetRules {
  static const canvas = 512;
  static const foot = 0.12;
  static const maxWidth = 0.86;
  static const maxHeight = 0.80;

  /// 足もとの許容（±3%）
  static const footTolerance = 0.03;

  /// はみ出しの許容（+2%）
  static const sizeTolerance = 0.02;
}

class AssetCheck {
  const AssetCheck({
    required this.width,
    required this.height,
    required this.transparent,
    required this.empty,
    this.left = 0,
    this.top = 0,
    this.right = 0,
    this.bottom = 0,
  });

  final int width;
  final int height;

  /// 四すみが透明（背景を抜いてある）
  final bool transparent;

  /// 何も描かれていない
  final bool empty;

  /// 描かれている範囲（0〜1、左上が 0）
  final double left, top, right, bottom;

  double get footFromBottom => 1 - bottom;
  double get contentWidth => right - left;
  double get contentHeight => bottom - top;

  /// 決まりに合わない点（日本語、空なら問題なし）
  List<String> get warnings => [
    if (width != AssetRules.canvas || height != AssetRules.canvas)
      '大きさが $width×$height（512×512 にする）',
    if (!transparent) '四すみが透明ではない（背景を抜く）',
    if (empty) '何も描かれていない',
    if (!empty &&
        (footFromBottom - AssetRules.foot).abs() > AssetRules.footTolerance)
      '足もとが下から ${_pct(footFromBottom)}（12% にそろえる）',
    if (!empty && contentWidth > AssetRules.maxWidth + AssetRules.sizeTolerance)
      '幅が ${_pct(contentWidth)}（86% まで）',
    if (!empty &&
        contentHeight > AssetRules.maxHeight + AssetRules.sizeTolerance)
      '高さが ${_pct(contentHeight)}（80% まで）',
  ];

  String get summary => empty
      ? '$width×$height・空'
      : '$width×$height・透過${transparent ? '○' : '×'}・'
            '足もと ${_pct(footFromBottom)}・幅 ${_pct(contentWidth)}・高さ ${_pct(contentHeight)}';

  static String _pct(double v) => '${(v * 100).round()}%';

  /// RGBA（1 画素 4 バイト）から調べる。不透明度 [alphaMin] より上を「描かれている」とみなす。
  static AssetCheck fromRgba(
    List<int> rgba,
    int width,
    int height, {
    int alphaMin = 24,
  }) {
    int a(int x, int y) => rgba[(y * width + x) * 4 + 3];
    final corners = [
      a(0, 0),
      a(width - 1, 0),
      a(0, height - 1),
      a(width - 1, height - 1),
    ];
    var minX = width, minY = height, maxX = -1, maxY = -1;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        if (a(x, y) > alphaMin) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    final empty = maxX < 0;
    return AssetCheck(
      width: width,
      height: height,
      transparent: corners.every((v) => v <= alphaMin),
      empty: empty,
      left: empty ? 0 : minX / width,
      top: empty ? 0 : minY / height,
      right: empty ? 0 : (maxX + 1) / width,
      bottom: empty ? 0 : (maxY + 1) / height,
    );
  }
}
