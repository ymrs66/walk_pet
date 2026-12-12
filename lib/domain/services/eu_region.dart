/// 端末の設定から「欧州（同意が必要な地域）にいるかもしれない」を見分ける（報告書 106・107）。
///
/// 広告の同意（UMP）の補助。同意の情報を更新できなかったとき・使っている間に移動したときだけ使う。
/// 位置情報は使わない・どこにも送らない。**推測なので、迷ったら欧州とみなす**
/// （まちがえても、広告が出ないだけ）。
class EuRegion {
  /// EU 27 か国・アイスランド・リヒテンシュタイン・ノルウェー・英国・スイス
  static const countries = {
    'AT', 'BE', 'BG', 'HR', 'CY', 'CZ', 'DK', 'EE', 'FI', 'FR', 'DE', 'GR', //
    'HU', 'IE', 'IT', 'LV', 'LT', 'LU', 'MT', 'NL', 'PL', 'PT', 'RO', 'SK',
    'SI', 'ES', 'SE', 'IS', 'LI', 'NO', 'GB', 'CH',
    // EU の国の、別の国番号を持つ地域
    'AX', 'GF', 'GP', 'MQ', 'RE', 'YT', 'MF',
  };

  /// [country]：端末の地域（例 JP）。[utcOffset]：いまの時刻のずれ。
  ///
  /// 時刻のずれは、渡航中の人（地域の設定は日本のまま）を見分けるため。アゾレス諸島の -1 時間から、
  /// 東欧の夏の +3 時間まで。アフリカ・中東の一部も入るが、安全側でよい
  static bool maybe({required String? country, required Duration utcOffset}) =>
      countries.contains(country?.toUpperCase()) ||
      (utcOffset >= const Duration(hours: -1) &&
          utcOffset <= const Duration(hours: 3));
}
