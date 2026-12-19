package com.ymdev.walk_pet

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.net.Uri
import android.os.Bundle

/**
 * Health Connect の許可の画面にある「プライバシーポリシー」から開かれる入口。
 *
 * ストアに登録した物と同じプライバシーポリシーを、ブラウザで開いてすぐに閉じる。
 * ブラウザがない端末では、アドレスを文字で見せる。渡された中身（Intent のデータ）は使わない。
 */
class PermissionsRationaleActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            startActivity(
                Intent(Intent.ACTION_VIEW, Uri.parse(PRIVACY_POLICY_URL))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            finish()
        } catch (e: Exception) {
            AlertDialog.Builder(this)
                .setTitle("プライバシーポリシー")
                .setMessage(
                    "歩数は、ペットの成長やごほうびのためだけに使います。\n\n" +
                        "くわしくは、こちらをご覧ください。\n$PRIVACY_POLICY_URL"
                )
                .setPositiveButton("とじる", null)
                .setOnDismissListener { finish() }
                .show()
        }
    }

    companion object {
        private const val PRIVACY_POLICY_URL = "https://walkpet.jp/privacy.html"
    }
}
