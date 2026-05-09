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
}
