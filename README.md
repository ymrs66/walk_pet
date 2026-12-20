# walk_pet

歩数連動型のペット育成習慣化アプリ（Flutter製）

## Overview

walk_pet は、日々の歩数と連動してペットを育てる健康習慣サポートアプリです。  
Flutter で開発しており、まずは TestFlight で自己運用しながら改善していく想定です。

## 機種変更・復元で引き継ぐもの（仕様）

端末の標準バックアップに入るのは、引き継ぎ用のファイル（`walkpet_transfer.json`、形式 2）だけです。
歩数の記録と、歩数を細かく推測できる値は入れません（`lib/data/db/transfer_file.dart`）。

| 内容 | 引き継ぎ |
|------|----------|
| ペット（種族・名前・姿・仲良し度）、もちもの、図鑑、目標、見つけた島の場所 | そのまま |
| 育ちぐあい・島の探索の進み | 段階（エリア）はそのまま。次までの進みは おおまかな段階で切り捨て（少し手前から。育ちぐあいは 3,000 歩より細かくは書かない） |
| **かえる前のたまごの進み（1,000 歩未満）** | **引き継がない。たまごは残り、はじめから数える**（1 日の歩数に近い値になり得るため） |
| **ペットを迎えた日時** | **引き継がない。復元した日時になる**（並び順は保つ。画面には出していない） |
| 図鑑・目標・エリアの達成日 | 日付は引き継がない（達成したことは残る） |
| 日ごとの歩数・合計歩数・カレンダー・連続記録・おやすみ券 | 引き継がない（新しく数えはじめる） |

復元したあと、ホームで 1 回だけお知らせを出します。同じ端末でのアプリの更新では、何も失われません。

## 開発環境（Flutter のバージョン固定）

このプロジェクトは [FVM](https://fvm.app/) で Flutter のバージョンを固定しています（`.fvmrc`）。

| 項目 | 値 |
|------|------|
| Flutter | **3.47.8**（stable） |
| Dart | 3.13.7（Flutter に同梱） |
| FVM | 4.x |
| Java（Android ビルド） | 17 |
| Android | minSdk 26 / compileSdk・targetSdk は Flutter の既定値 |
| iOS | 15.0 以上（iPhone のみ） |

> `flutter` コマンドは **必ず `fvm flutter ...`** で実行してください。
> PATH 上の別バージョンの Flutter を直接使うと、`pubspec.lock` などが書き換わることがあります。

### 初回セットアップ

#### Windows（Android 開発）

```powershell
# FVM が未導入の場合（どちらか）
choco install fvm
# または  dart pub global activate fvm

cd walk_pet
fvm install          # .fvmrc のバージョン（3.47.8）を取得
fvm flutter pub get
fvm flutter doctor   # Android toolchain が ✓ になっていること
```

#### macOS（iOS ビルド）

```bash
brew tap leoafarias/fvm && brew install fvm   # 未導入の場合
cd walk_pet
fvm install
fvm flutter pub get
fvm flutter doctor     # Xcode・CocoaPods が ✓ になっていること
```

- iOS のビルドに必要な Xcode のバージョンは `fvm flutter doctor` の指示に従ってください。
- `ios/Podfile` は初回の iOS ビルド時に Flutter が生成します。

### よく使うコマンド

```bash
fvm flutter analyze                 # 静的解析
fvm flutter test                    # 自動テスト（既知の不具合テストは skip）
fvm flutter test --run-skipped test/known_issues/   # 既知の不具合の再現確認（失敗するのが正常）
fvm flutter run                     # 実機・エミュレーターで実行
fvm flutter build apk --debug       # Android デバッグビルド
fvm flutter build appbundle --release   # Android リリース（android/key.properties が必要）
fvm flutter build ipa --release     # iOS リリース（Mac・署名設定が必要）
```

- Android のリリースビルドには、リポジトリに含まれていない `android/key.properties` とキーストアが必要です（未配置だと署名の段階で失敗します）。

### テストの構成

| フォルダ | 内容 |
|------|------|
| `test/*.dart` | 既存のテスト |
| `test/protection/` | 現行動作を保護するテスト（改修で既存機能が壊れていないかの確認） |
| `test/known_issues/` | 既知の不具合の再現テスト（正しい動作を期待値にして skip。修正したら skip を外す） |
| `test/infra/` | テスト基盤そのもののテスト |
| `test/helpers/` | `FakeClock`（時刻の差し替え）、`FakeHealthRepository`（歩数の成功・失敗・0歩・遅延）、共通の準備処理 |

時刻を使う処理は `lib/core/clock.dart` の `AppClock.now()` を通してください（テストで日付の変更を再現するため）。

## iOS セットアップ

### HealthKit Capability

Xcode でプロジェクトを開き、以下を確認・有効化する。

1. **Runner.xcworkspace** を Xcode で開く
2. Runner ターゲット → **Signing & Capabilities** タブ
3. **+ Capability** → **HealthKit** を追加（既に追加済みなら不要）
4. HealthKit の **Clinical Health Records** チェックは不要（歩数のみ使用）

> `ios/Runner/Runner.entitlements` に `com.apple.developer.healthkit` と  
> `com.apple.developer.healthkit.access` が存在していれば OK。

### Info.plist 必須キー

| キー | 用途 |
|------|------|
| `NSHealthShareUsageDescription` | HealthKit 歩数読み取り許可ダイアログの説明文 |
| `NSHealthUpdateUsageDescription` | HealthKit 書き込み許可ダイアログの説明文 |
| `NSUserTrackingUsageDescription` | ATT (App Tracking Transparency) ダイアログの説明文 |
| `GADApplicationIdentifier` | AdMob アプリ ID |

### entitlements 確認

`ios/Runner/Runner.entitlements` に以下が含まれていること:

```xml
<key>com.apple.developer.healthkit</key>
<true/>
<key>com.apple.developer.healthkit.access</key>
<array/>
```

## アプリアイコン更新

アイコン画像を差し替えたい場合:

1. `assets/icons/icon.png` を新しい画像に置き換える（1024×1024px 推奨）
2. 以下コマンドでアイコンを再生成:

```bash
dart run flutter_launcher_icons
```

設定は `pubspec.yaml` の `flutter_launcher_icons:` セクションで管理。

## 広告動作確認

TestFlight モード（`AppMode.testFlight`）では広告は OFF です。  
広告の動作確認には **release モード** でビルドし、以下を確認してください:

1. 初回起動 → ATT 事前説明 → OS の ATT ダイアログが順に表示される
2. Home 画面にバナー広告が表示される
3. Inventory 画面でリワード広告が再生可能
4. 広告読み込み失敗時もアプリが落ちない（リワードは自動再試行1回）

モード切替: `lib/core/config/debug_config.dart` の `currentMode` を変更。