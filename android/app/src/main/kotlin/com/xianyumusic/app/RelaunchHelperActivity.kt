package com.xianyumusic.app

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.WindowManager
import java.io.File

/**
 * 划卡后立刻重开被旧任务移除波及时的独立进程跳板。
 *
 * 必须在独立进程（:relaunch）且使用独立 taskAffinity：
 * 1. 原 TaskRecord 被 removeTask 删除时只清理该任务关联的旧进程，本进程不受影响；
 * 2. 跳板窗口全透明、不抢焦点、不挡触摸。在主界面 onUserLeaveHint / onPause
 *    时（用户按 Home、进最近任务或切到别的应用）由前台进程直接拉起，因此跳板
 *    自身是前台可见 Activity，稍后拉起 MainActivity 不受后台启动限制（BAL）；
 * 3. 每 150ms 检查主任务与主进程；只有二者都已消失、且 800ms 内收到过 MAIN
 *    热启动请求（MainActivity 写文件）时才拉起全新实例，否则超时（约 12s）
 *    或随 noHistory 自行退出；普通划卡不重开不会复活；
 * 4. excludeFromRecents + noHistory 不在多任务留下任何卡片。
 */
class RelaunchHelperActivity : Activity() {
    companion object {
        const val HOT_CLAIM_FILE = "relaunch_hot_main_ts"
        private const val HOT_CLAIM_FRESH_MS = 800L
        private const val MAX_ATTEMPTS = 80
    }

    private val handler = Handler(Looper.getMainLooper())
    private var finishedCheck = false
    private var attempts = 0
    private val checkRunnable = Runnable { tryRelaunchIfTaskGone() }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(
            WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
        )
        handler.postDelayed(checkRunnable, 150L)
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }

    private fun finishSelf() {
        finish()
        overridePendingTransition(0, 0)
    }

    private fun isHotMainClaimFresh(): Boolean {
        val ts = runCatching {
            File(applicationContext.filesDir, HOT_CLAIM_FILE).readText().trim().toLongOrNull() ?: 0L
        }.getOrDefault(0L)
        return ts > 0L && SystemClock.elapsedRealtime() - ts <= HOT_CLAIM_FRESH_MS
    }

    private fun tryRelaunchIfTaskGone() {
        if (finishedCheck || isFinishing || isDestroyed) return
        // 任务从 appTasks 移除早于旧进程被杀约 20~40ms：必须同时满足
        // 「主 Task 已删除」且「旧主进程已退出」，否则 startActivity 会再次
        // 落到将死的旧 PID 里陪葬。packageName 精确匹配主进程，不含 :relaunch。
        var mainTaskAlive = true
        var mainProcAlive = true
        val stillAlive = try {
            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            mainTaskAlive = am.appTasks.any {
                it.taskInfo?.baseIntent?.component?.className ==
                    MainActivity::class.java.name
            }
            mainProcAlive =
                am.runningAppProcesses?.any { it.processName == packageName } == true
            mainTaskAlive || mainProcAlive
        } catch (_: Exception) {
            true
        }
        if (!stillAlive) {
            finishedCheck = true
            val fresh = isHotMainClaimFresh()
            if (fresh) {
                runCatching {
                    val launch = Intent(applicationContext, MainActivity::class.java).apply {
                        action = Intent.ACTION_MAIN
                        addCategory(Intent.CATEGORY_LAUNCHER)
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK
                    }
                    applicationContext.startActivity(launch)
                }
            }
            finishSelf()
        } else if (++attempts < MAX_ATTEMPTS) {
            handler.postDelayed(checkRunnable, 150L)
        } else {
            finishedCheck = true
            finishSelf()
        }
    }
}
