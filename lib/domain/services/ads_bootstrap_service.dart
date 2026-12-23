import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:app_tracking_transparency/app_tracking_transparency.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/ad_config.dart';
import '../../core/config/build_flags.dart';
import 'eu_region.dart';

/// 広告の同意（Google UMP）。テストで差し替えられるように分ける。
abstract class AdConsent {
  /// 同意の情報を更新し、必要なら同意の画面を出す。更新の結果を返す
  Future<ConsentUpdate> gather();

  /// 広告を要求してよいか（`canRequestAds`）
  Future<bool> canRequestAds();

  /// いまの同意の状態。更新に失敗したときは、前の起動の状態が返る（UMP の仕様）
  Future<ConsentStatus> status();

  /// 設定に「広告のプライバシー設定」を出す必要があるか
  Future<bool> privacyOptionsRequired();

  /// プライバシー設定の画面を出す
  Future<void> showPrivacyOptions();
}

/// 同意の情報の更新（`requestConsentInfoUpdate`）の結果
enum ConsentUpdate {
  ok,

  /// 通信の失敗・時間切れ。前の起動で確かめた状態があれば使ってよい（UMP の公式の手順）
  offline,

  /// メッセージが未設定・アプリ ID の誤りなど。**`canRequestAds` が true でも信用しない**
  misconfigured,
}

/// 本物の UMP
class UmpAdConsent implements AdConsent {
  const UmpAdConsent();

  @override
  Future<ConsentStatus> status() =>
      ConsentInformation.instance.getConsentStatus();

  @override
  Future<ConsentUpdate> gather() async {
    // 待つ時間の上限は、通信する「情報の更新」だけ。同意の画面を読んでいる時間は切らない
    // （切ると、同意したのにその起動の間ずっと広告が出なくなる）
    final updated = await _update().timeout(
      const Duration(seconds: 30),
      onTimeout: () => ConsentUpdate.offline,
    );
    if (updated == ConsentUpdate.ok) await _showFormIfRequired();
    return updated;
  }

  /// 画面を出せなかったときも、状態は「必要」のままなので、広告は要求されない
  Future<void> _showFormIfRequired() {
    final done = Completer<void>();
    void finish(FormError? e) {
      if (e != null) {
        debugPrint('[AdConsent] ${e.errorCode}: ${e.message}');
      }
      if (!done.isCompleted) done.complete();
    }

    ConsentForm.loadAndShowConsentFormIfRequired(finish);
    return done.future;
  }

  /// 通信の失敗と分かっている番号だけ [ConsentUpdate.offline]。ほかは設定の誤りとして扱う。
  /// 番号は OS でちがう（Android：2 通信・4 時間切れ／iOS：3 通信）
  static ConsentUpdate updateError(int code, {required bool isIOS}) =>
      (isIOS ? const {3} : const {2, 4}).contains(code)
      ? ConsentUpdate.offline
      : ConsentUpdate.misconfigured;

  Future<ConsentUpdate> _update() {
    final done = Completer<ConsentUpdate>();
    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(
        // 開発用のビルドだけ：欧州・規制のない地域にいることにして、同意の動きを確かめる
        consentDebugSettings: BuildFlags.consentTestEea
            ? ConsentDebugSettings(
                debugGeography: DebugGeography.debugGeographyEea,
              )
            : BuildFlags.consentTestOther
            ? ConsentDebugSettings(
                debugGeography: DebugGeography.debugGeographyOther,
              )
            : null,
      ),
      () {
        if (!done.isCompleted) done.complete(ConsentUpdate.ok);
      },
      (e) {
        debugPrint('[AdConsent] ${e.errorCode}: ${e.message}');
        if (!done.isCompleted) {
          done.complete(updateError(e.errorCode, isIOS: Platform.isIOS));
        }
      },
    );
    return done.future;
  }

  @override
  Future<bool> canRequestAds() => ConsentInformation.instance.canRequestAds();

  @override
  Future<bool> privacyOptionsRequired() async =>
      await ConsentInformation.instance.getPrivacyOptionsRequirementStatus() ==
      PrivacyOptionsRequirementStatus.required;

  @override
  Future<void> showPrivacyOptions() => ConsentForm.showPrivacyOptionsForm((e) {
    if (e != null) debugPrint('[AdConsent] プライバシー設定: ${e.message}');
  });
}

/// 広告ブートストラップサービス（Phase 1b-Ads で同意の確認を追加）
///
/// 順番：同意（UMP）→ 広告を要求してよいか確認 → iOS の ATT（まだ答えていないときだけ）→ AdMob の初期化。
/// - 同意の取得に失敗しても、ゲームはそのまま使える（広告を出さないだけ）。
/// - **同意の状態を確かめられなければ、地域に関係なく広告を要求しない**（[decide]）。
///   `canRequestAds` だけでは決めない：AdMob のメッセージが未設定でも true になるため。
/// - ATT で「許可しない」を選んでも、機能や報酬は変わらない。
/// - 健康データは使わない。
class AdsBootstrapService {
  static Future<bool>? _running;
  static bool _canRequestAds = false;
  static bool _privacyOptionsRequired = false;

  /// テストで差し替える
  static AdConsent consent = const UmpAdConsent();

  /// 広告 SDK を初期化し、広告を要求してよい状態か
  static bool get isInitialized => _canRequestAds;

  /// 設定に「広告のプライバシー設定」を出すか
  static bool get privacyOptionsRequired => _privacyOptionsRequired;

  /// 1 回の起動で 1 回だけ実行する（複数の画面から呼んでも同じ結果を待つ）。
  /// 広告を要求してよければ true。
  static Future<bool> ensureInitialized(BuildContext context) {
    // 広告を使わないビルド・Android と iOS 以外（Windows のテストなど）は何もしない
    if (!AdConfig.adsEnabled || !(Platform.isAndroid || Platform.isIOS)) {
      return Future.value(false);
    }
    return _running ??= _run(context);
  }

  static Future<bool> _run(BuildContext context) async {
    final can = await prepare(
      consent: consent,
      beforeInit: () async {
        if (!Platform.isIOS) return;
        final status =
            await AppTrackingTransparency.trackingAuthorizationStatus;
        if (!shouldAskAtt(
          undecided: status == TrackingStatus.notDetermined,
          tcf: await _readTcf(),
        )) {
          return;
        }
        if (context.mounted) await showAttExplanationDialog(context);
        await AppTrackingTransparency.requestTrackingAuthorization();
      },
      initSdk: () async {
        // 広告の内容の上限は、初期化より前・どの広告の要求よりも前に設定する
        await MobileAds.instance.updateRequestConfiguration(
          RequestConfiguration(
            maxAdContentRating: AdConfig.maxAdContentRating,
            testDeviceIds: AdConfig.testDeviceIds,
          ),
        );
        await MobileAds.instance.initialize();
      },
    );
    _setCanRequestAds(can);
    try {
      _privacyOptionsRequired = await consent.privacyOptionsRequired();
    } catch (_) {
      _privacyOptionsRequired = false;
    }
    debugPrint('[AdsBootstrap] 広告の要求: $can (testAds=${AdConfig.useTestAds})');
    return can;
  }

  /// iOS の「追跡の許可」を聞くか。
  ///
  /// - 聞くのは、端末の状態が「まだ答えていない」ときだけ（アプリ側の記録には頼らない。
  ///   機種変更でアプリの設定だけが戻っても、新しい端末で正しく聞ける）
  /// - 欧州などの同意の画面で「端末への保存・読み出し」（IAB TCF の目的 1）を断った人には、
  ///   重ねて聞かない。同意の記録（[tcf]）が読めないときは、聞く
  static bool shouldAskAtt({
    required bool undecided,
    ({int? gdprApplies, String? purposes})? tcf,
  }) {
    if (!undecided) return false;
    if (tcf == null || tcf.gdprApplies != 1) return true;
    return tcf.purposes?.startsWith('1') ?? false;
  }

  /// UMP が端末に残す同意の記録（IAB TCF の決まった名前。前置きのない名前なので Async で読む）
  static Future<({int? gdprApplies, String? purposes})?> _readTcf() async {
    try {
      final p = SharedPreferencesAsync();
      return (
        gdprApplies: await p.getInt('IABTCF_gdprApplies'),
        purposes: await p.getString('IABTCF_PurposeConsents'),
      );
    } catch (e) {
      debugPrint('[AdsBootstrap] 同意の記録が読めない: $e');
      return null;
    }
  }

  /// 端末の設定が欧州か。テストで差し替える
  static bool Function() looksEuropean = _deviceLooksEuropean;

  static bool _deviceLooksEuropean() => EuRegion.maybe(
    country: PlatformDispatcher.instance.locale.countryCode,
    utcOffset: DateTime.now().timeZoneOffset,
  );

  /// 広告を要求してよいか（SDK に依存しない判定。報告書 107 の表）。
  ///
  /// [previous]：前の起動までに、更新に成功して確かめた状態。UMP の状態と合わせて見る
  /// （UMP の代わりに使うのではなく、条件を厳しくするだけ）。
  /// [maybeEurope]：端末の地域・時刻の設定からの推測（補助）。
  static bool decide({
    required bool canRequestAds,
    required ConsentUpdate update,
    required ConsentStatus status,
    required String? previous,
    required bool maybeEurope,
  }) {
    if (!canRequestAds) return false;
    // 「答えてある」か「いらない」のどちらかでなければ要求しない
    if (!_confirmed(status)) return false;
    return switch (update) {
      ConsentUpdate.ok => true,
      ConsentUpdate.misconfigured => false,
      // 前の「いらない」は、その後に欧州へ移動しているかもしれないときは使わない
      ConsentUpdate.offline =>
        previous == status.name &&
            (status == ConsentStatus.obtained || !maybeEurope),
    };
  }

  static bool _confirmed(ConsentStatus s) =>
      s == ConsentStatus.obtained || s == ConsentStatus.notRequired;

  /// 最後に更新に成功したときの状態（広告の判定だけに使う。健康データではない）
  static const previousKey = 'ad_consent_confirmed';

  static bool _europeAtCheck = false;
  static ConsentUpdate _lastUpdate = ConsentUpdate.misconfigured;

  /// 分からないとき・失敗したときは false
  static Future<bool> _mayRequestAds(AdConsent consent) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final status = await consent.status();
      if (_lastUpdate == ConsentUpdate.ok && _confirmed(status)) {
        await prefs.setString(previousKey, status.name);
      } else if (_lastUpdate != ConsentUpdate.offline) {
        await prefs.remove(previousKey);
      }
      _europeAtCheck = looksEuropean();
      final can = await consent.canRequestAds();
      final ok = decide(
        canRequestAds: can,
        update: _lastUpdate,
        status: status,
        previous: prefs.getString(previousKey),
        maybeEurope: _europeAtCheck,
      );
      debugPrint(
        '[AdsBootstrap] 同意：更新=${_lastUpdate.name} 状態=${status.name} '
        'canRequestAds=$can 欧州かも=$_europeAtCheck → 広告の要求=$ok',
      );
      return ok;
    } catch (e) {
      debugPrint('[AdsBootstrap] 同意の状態が分からない: $e');
      return false;
    }
  }

  /// アプリに戻ったとき：使っている間に欧州へ移動していて、同意の画面に答えていなければ、
  /// 次の起動で確かめ直すまで広告を止める。止めたら true（呼ぶ側で読み込み済みの広告を捨てる）
  static Future<bool> stopIfMovedToEurope() async {
    if (!_canRequestAds || _europeAtCheck || !looksEuropean()) return false;
    try {
      if (await consent.status() == ConsentStatus.obtained) return false;
    } catch (_) {
      // 確かめられない → 止める
    }
    _setCanRequestAds(false);
    consentRevision.value++;
    return true;
  }

  /// 同意 → 確認 → 初期化の順番（SDK に依存しない部分。テストする）
  static Future<bool> prepare({
    required AdConsent consent,
    required Future<void> Function() initSdk,
    Future<void> Function()? beforeInit,
    // 同意の画面を読む時間を含む。画面が返ってこないときの、最後の歯止め
    Duration timeout = const Duration(minutes: 10),
  }) async {
    _lastUpdate = ConsentUpdate.misconfigured;
    try {
      _lastUpdate = await consent.gather().timeout(timeout);
    } catch (e) {
      debugPrint('[AdsBootstrap] 同意の確認に失敗: $e');
    }
    if (!await _mayRequestAds(consent)) return false;
    try {
      await beforeInit?.call();
    } catch (e) {
      debugPrint('[AdsBootstrap] ATT: $e'); // 拒否・失敗でも広告と機能は変えない
    }
    try {
      await initSdk();
    } catch (e) {
      debugPrint('[AdsBootstrap] 初期化に失敗: $e');
      return false;
    }
    return true;
  }

  /// 広告を要求してよいか（画面が変化を受け取る。同意を変えたときに値が変わる）
  static final ValueNotifier<bool> adsAllowed = ValueNotifier(false);

  /// 同意を変えた回数（読み込み済みの広告を捨てて読み直すため）
  static final ValueNotifier<int> consentRevision = ValueNotifier(0);

  static void _setCanRequestAds(bool can) {
    _canRequestAds = can;
    adsAllowed.value = can;
  }

  /// 設定の「広告のプライバシー設定」。閉じた後の「広告を要求してよいか」を返す。
  /// 同意を変えた場合に備え、読み込み済みの広告は呼ぶ側で捨てて読み直す。
  static Future<bool> showPrivacyOptions() async {
    await consent.showPrivacyOptions();
    final can = await _mayRequestAds(consent);
    _setCanRequestAds(can && _running != null);
    consentRevision.value++;
    return _canRequestAds;
  }

  /// テスト用：SDK を使わずに、同意の確認だけを済ませる
  @visibleForTesting
  static Future<void> debugPrepare() async =>
      _setCanRequestAds(await prepare(consent: consent, initSdk: () async {}));

  /// テスト用
  static void debugReset() {
    _running = null;
    _setCanRequestAds(false);
    _privacyOptionsRequired = false;
    consent = const UmpAdConsent();
    looksEuropean = _deviceLooksEuropean;
    _europeAtCheck = false;
    _lastUpdate = ConsentUpdate.misconfigured;
  }

  /// ATT 事前説明ダイアログ
  ///
  /// OS標準の ATT ダイアログの前に、なぜトラッキング許可が必要かを説明する。
  @visibleForTesting
  static Future<void> showAttExplanationDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        scrollable: true, // 大きい文字でも、最後まで読める
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Text('📢', style: TextStyle(fontSize: 28)),
            SizedBox(width: 8),
            Expanded(child: Text('広告について')),
          ],
        ),
        content: const Text(
          'このアプリは無料でお楽しみいただくために'
          '広告を表示しています。\n\n'
          '次の画面で「許可」を選ぶと、'
          'あなたに合った広告が表示されます。\n'
          '「許可しない」を選んでも、'
          'アプリは問題なくご利用いただけます。',
          style: TextStyle(fontSize: 14, height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
  }
}
