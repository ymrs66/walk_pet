import 'dart:async';
import 'dart:io';

import 'package:app_tracking_transparency/app_tracking_transparency.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/ad_config.dart';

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
  Future<void> gather() {
    final done = Completer<void>();
    void finish(FormError? e) {
      if (e != null) {
        debugPrint('[AdConsent] ${e.errorCode}: ${e.message}');
      }
      if (!done.isCompleted) done.complete();
    }

    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(),
      () => ConsentForm.loadAndShowConsentFormIfRequired(finish),
      finish,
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
/// 順番：同意（UMP）→ 広告を要求してよいか確認 → iOS の ATT（初回のみ）→ AdMob の初期化。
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

  static const _prefKey = 'ads_bootstrap_done';

  /// 1 回の起動で 1 回だけ実行する（複数の画面から呼んでも同じ結果を待つ）。
  /// 広告を要求してよければ true。
  static Future<bool> ensureInitialized(
    BuildContext context, {
    SharedPreferences? prefs,
  }) {
    // 広告を使わないビルド・Android と iOS 以外（Windows のテストなど）は何もしない
    if (!AdConfig.adsEnabled || !(Platform.isAndroid || Platform.isIOS)) {
      return Future.value(false);
    }
    return _running ??= _run(context, prefs);
  }

  static Future<bool> _run(
    BuildContext context,
    SharedPreferences? prefs,
  ) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    final can = await prepare(
      consent: consent,
      beforeInit: () async {
        if (Platform.isIOS && !(sp.getBool(_prefKey) ?? false)) {
          if (context.mounted) await _showAttExplanationDialog(context);
          await AppTrackingTransparency.requestTrackingAuthorization();
        }
      },
      initSdk: () async {
        // 広告の内容の上限は、初期化より前・どの広告の要求よりも前に設定する
        await MobileAds.instance.updateRequestConfiguration(
          RequestConfiguration(maxAdContentRating: AdConfig.maxAdContentRating),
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
    if (can) await sp.setBool(_prefKey, true);
    debugPrint('[AdsBootstrap] 広告の要求: $can (testAds=${AdConfig.useTestAds})');
    return can;
  }

  /// 同意 → 確認 → 初期化の順番（SDK に依存しない部分。テストする）
  static Future<bool> prepare({
    required AdConsent consent,
    required Future<void> Function() initSdk,
    Future<void> Function()? beforeInit,
    Duration timeout = const Duration(seconds: 30),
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
