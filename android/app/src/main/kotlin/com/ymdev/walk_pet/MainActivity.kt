package com.ymdev.walk_pet

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioManager
import android.os.Build
import android.util.Log
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val TAG = "WalkPet"
        private const val CHANNEL = "com.ymdev.walk_pet/health_connect"
        // Health Connect 設定画面の Intent Action
        private const val ACTION_HEALTH_CONNECT_SETTINGS =
            "androidx.health.connect.action.HEALTH_CONNECT_SETTINGS"
        // Android 14+: アプリ固有の権限管理画面
        private const val ACTION_MANAGE_HEALTH_PERMISSIONS =
            "android.health.connect.action.MANAGE_HEALTH_PERMISSIONS"
        // Health Connect パッケージ名
        private const val HC_PACKAGE = "com.google.android.apps.healthdata"
        // 保存先（Phase 1b：健康データ用 DB をバックアップの対象外に置く）
        private const val STORAGE_CHANNEL = "com.ymdev.walk_pet/storage"
        // イヤホンが外れたことを Dart に知らせる（音の優先権は audioplayers が扱う）
        private const val AUDIO_CHANNEL = "com.ymdev.walk_pet/audio"
    }

    private var noisyReceiver: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // イヤホンが外れた：スピーカーから急に鳴らさない
        val audio = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_CHANNEL)
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                audio.invokeMethod("interruption", true)
            }
        }
        registerReceiver(receiver, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY))
        noisyReceiver = receiver

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openHealthConnectSettings" -> {
                        val success = openHealthConnectSettings()
                        result.success(success)
                    }
                    "getAndroidSdkInt" -> {
                        result.success(Build.VERSION.SDK_INT)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, STORAGE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "healthDataDirectory" -> {
                        try {
                            result.success(healthDataDirectory())
                        } catch (e: Exception) {
                            result.error("STORAGE_ERROR", e.toString(), null)
                        }
                    }
                    // 機種変更の引き継ぎ用のファイルだけを置くフォルダ
                    // （バックアップに入るのはここだけ：res/xml の 2 つの設定と合わせる）
                    "transferDirectory" -> result.success(File(filesDir, "transfer").absolutePath)
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        noisyReceiver?.let { unregisterReceiver(it) }
        noisyReceiver = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /**
     * 健康データ（日別の歩数など）を置くフォルダ。
     *
     * `getNoBackupFilesDir()` の下は、自動バックアップ（Google ドライブ）と
     * 端末間の移行（機種変更）の対象外になる。
     */
    private fun healthDataDirectory(): Map<String, Any> {
        val dir = File(noBackupFilesDir, "health")
        if (!dir.exists()) dir.mkdirs()
        return mapOf("path" to dir.absolutePath, "backupExcluded" to true)
    }

    /**
     * Health Connect の設定画面を開く。
     *
     * - Android 14+: ACTION_MANAGE_HEALTH_PERMISSIONS でアプリ固有の権限管理画面へ
     * - Android 13以下: ACTION_HEALTH_CONNECT_SETTINGS で HC 設定画面へ
     * - 失敗時: Health Connect アプリのメイン画面を起動
     *
     * @return 起動成功なら true
     */
    private fun openHealthConnectSettings(): Boolean {
        Log.d(TAG, "openHealthConnectSettings() SDK_INT=${Build.VERSION.SDK_INT}")

        // Android 14+ (API 34): アプリ固有の権限管理画面
        if (Build.VERSION.SDK_INT >= 34) {
            try {
                val intent = Intent(ACTION_MANAGE_HEALTH_PERMISSIONS).apply {
                    putExtra(Intent.EXTRA_PACKAGE_NAME, packageName)
                }
                startActivity(intent)
                Log.d(TAG, "→ ACTION_MANAGE_HEALTH_PERMISSIONS 成功")
                return true
            } catch (e: Exception) {
                Log.w(TAG, "ACTION_MANAGE_HEALTH_PERMISSIONS 失敗: $e")
            }
        }

        // Android 13以下: Health Connect 設定画面
        try {
            val intent = Intent(ACTION_HEALTH_CONNECT_SETTINGS)
            startActivity(intent)
            Log.d(TAG, "→ ACTION_HEALTH_CONNECT_SETTINGS 成功")
            return true
        } catch (e: Exception) {
            Log.w(TAG, "ACTION_HEALTH_CONNECT_SETTINGS 失敗: $e")
        }

        // フォールバック: Health Connect アプリのメイン画面を起動
        try {
            val launchIntent = packageManager.getLaunchIntentForPackage(HC_PACKAGE)
            if (launchIntent != null) {
                startActivity(launchIntent)
                Log.d(TAG, "→ Health Connect アプリ起動 成功")
                return true
            }
            Log.w(TAG, "Health Connect アプリ未インストール")
        } catch (e: Exception) {
            Log.w(TAG, "Health Connect アプリ起動 失敗: $e")
        }

        return false
    }
}
