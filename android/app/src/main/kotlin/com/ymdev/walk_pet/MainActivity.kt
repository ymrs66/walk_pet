package com.ymdev.walk_pet

import android.content.Intent
import android.os.Build
import android.util.Log
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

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
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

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
