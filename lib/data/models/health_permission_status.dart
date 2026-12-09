/// 健康データアクセス権限の状態
enum HealthPermissionStatus {
  /// 未要求 (初期状態)
  unknown,

  /// 許可済み
  granted,

  /// 拒否された (再要求可能)
  denied,

  /// 永続的に拒否された (ダイアログが再表示されない)
  /// Android: ACTIVITY_RECOGNITION が permanentlyDenied
  permanentlyDenied,

  /// 利用不可 (未対応端末 / Health Connect未導入等)
  unavailable,

  /// Health Connect の更新が必要
  /// Android: sdkUnavailableProviderUpdateRequired
  updateRequired,

  /// エラー (予期しない問題)
  error,

  /// iOS: 許可を求めたことがある（HealthKit は読み取りの許可・不許可をアプリに教えないため、
  /// 「許可された」とは言い切れない）。歩数の取得は試みる。（Phase 1a 手順8）
  requested,

  /// iOS: OS が判定結果を返さなかった（`hasPermissions` が null）。
  /// HealthPermissionNotifier が「要求したことがあるか」で [requested] か [denied] に読み替える。
  /// 画面の状態としては使わない。
  notDetermined,
}

extension HealthPermissionStatusX on HealthPermissionStatus {
  /// 歩数の取得を試みてよい状態か（Android: 許可済み、iOS: 要求済み）
  bool get canReadSteps =>
      this == HealthPermissionStatus.granted ||
      this == HealthPermissionStatus.requested;
}
