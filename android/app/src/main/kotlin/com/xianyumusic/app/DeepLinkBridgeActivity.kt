package com.xianyumusic.app

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * 外部 ACTION_VIEW 中转（普通原生 Activity，绝不 attach 共享 FlutterEngine）。
 * 在独立 taskAffinity 的透明任务里把 VIEW intent 原样转交 singleTask 的
 * MainActivity，随后立即 finish，杜绝第二 MainActivity 在 super.onCreate
 * 阶段抢占/驱逐共享引擎上的前台实例。
 */
class DeepLinkBridgeActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            val source = intent
            if (source != null && source.action != Intent.ACTION_MAIN) {
                val forward = Intent(source).apply {
                    setClassName(packageName, "$packageName.MainActivity")
                    // 仅保留 URI 授权与新任务标志，其余窗口/任务清理 flag 不带入目标。
                    flags = (source.flags and
                        (Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION)) or
                        Intent.FLAG_ACTIVITY_NEW_TASK
                    source.clipData?.let { clipData = it }
                }
                startActivity(forward)
            }
        } catch (_: Exception) {
            // 转发失败静默退出，不在中转窗口残留空白页。
        } finally {
            finish()
            overridePendingTransition(0, 0)
        }
    }
}
