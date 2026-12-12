import 'dart:async';
import 'dart:io';

import 'package:app_tracking_transparency/app_tracking_transparency.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/ad_config.dart';
import '../../core/config/build_flags.dart';

/// 広告の同意（Google UMP）。テストで差し替えられるように分ける。
abstract class AdConsent {
  /// 同意の情報を更新し、必要なら同意の画面を出す。失敗しても例外は投げない
  Future<void> gather();

  /// 広告を要求してよいか（`canRequestAds`）
  Future<bool> canRequestAds();

  /// 設定に「広告のプライバシー設定」を出す必要があるか
  Future<bool> privacyOptionsRequired();

  /// プライバシー設定の画面を出す
  Future<void> showPrivacyOptions();
}

/// 本物の UMP
class UmpAdConsent implements AdConsent {
  const UmpAdConsent();

  @override
  Future<void> gather() async {
    // 待つ時間の上限は、通信する「情報の更新」だけ。同意の画面を読んでいる時間は切らない
    // （切ると、同意したのにその起動の間ずっと広告が出なくなる）
    final updated = await _update().timeout(
      const Duration(seconds: 30),
      onTimeout: () => false,
    );
    if (!updated) return;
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

  Future<bool> _update() {
    final done = Completer<bool>();
    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(
        // 開発用のビルドだけ：欧州にいることにして、同意の動きを確かめる
        consentDebugSettings: BuildFlags.consentTestEea
            ? ConsentDebugSettings(debugGeography: DebugGeography.debugGeographyEea)
            : null,
      ),
      () {
        if (!done.isCompleted) done.complete(true);
      },
      (e) {
        debugPrint('[AdConsent] ${e.errorCode}: ${e.message}');
        if (!done.isCompleted) done.complete(false);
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
        if (context.mounted) await _showAttExplanationDialog(context);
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

  /// 同意 → 確認 → 初期化の順番（SDK に依存しない部分。テストする）
  static Future<bool> prepare({
    required AdConsent consent,
    required Future<void> Function() initSdk,
    Future<void> Function()? beforeInit,
    // 同意の画面を読む時間を含む。画面が返ってこないときの、最後の歯止め
    Duration timeout = const Duration(minutes: 10),
  }) async {
    try {
      await consent.gather().timeout(timeout);
    } catch (e) {
      debugPrint('[AdsBootstrap] 同意の確認に失敗: $e');
    }
    bool can;
    try {
      can = await consent.canRequestAds();
    } catch (_) {
      can = false;
    }
    if (!can) return false;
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
    bool can;
    try {
      can = await consent.canRequestAds();
    } catch (_) {
      can = false;
    }
    _setCanRequestAds(can && _running != null);
    consentRevision.value++;
    return _canRequestAds;
  }

  /// テスト用
  static void debugReset() {
    _running = null;
    _setCanRequestAds(false);
    _privacyOptionsRequired = false;
    consent = const UmpAdConsent();
  }

  /// ATT 事前説明ダイアログ
  ///
  /// OS標準の ATT ダイアログの前に、なぜトラッキング許可が必要かを説明する。
  static Future<void> _showAttExplanationDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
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
