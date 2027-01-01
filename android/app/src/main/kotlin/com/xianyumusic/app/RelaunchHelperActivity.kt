package com.xianyumusic.app

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.WindowManager

/**
 * 划卡后立刻重开被旧任务移除波及时的独立进程跳板。
 *
 * 必须在独立进程（:relaunch）且使用独立 taskAffinity：
 * 1. 原 TaskRecord 被 removeTask 删除时只清理该任务关联的旧进程，本进程不受影响；
 * 2. 跳板窗口全透明、不抢焦点、不挡触摸，在前台存活最多约 1.6s（非后台
 *    PendingIntent/闹钟，不触发 BAL 限制），每 150ms 检查一次主任务是否已删除：
 *    - 一旦 MainActivity 的 Task 已消失，立即拉起干净新实例（幂等只拉一次）；
 *    - 若主任务一直存在（用户只是快速切到 Home/多任务导致误触发），超时直接退出；
 * 3. excludeFromRecents + noHistory 不在多任务留下任何卡片。
 */
class RelaunchHelperActivity : Activity() {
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
        handler.postDelayed(checkRunnable, 280L)
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }

    private fun finishSelf() {
        finish()
        overridePendingTransition(0, 0)
    }

    private fun tryRelaunchIfTaskGone() {
        if (finishedCheck || isFinishing || isDestroyed) return
        // 任务从 appTasks 移除早于旧进程被杀约 20~40ms：必须同时满足
        // 「主 Task 已删除」且「旧主进程已退出」，否则 startActivity 会再次
        // 落到将死的旧 PID 里陪葬。packageName 精确匹配主进程，不含 :relaunch。
        val stillAlive = try {
            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val mainTaskAlive = am.appTasks.any {
                it.taskInfo?.baseIntent?.component?.className ==
                    MainActivity::class.java.name
            }
            val mainProcAlive =
                am.runningAppProcesses?.any { it.processName == packageName } == true
            mainTaskAlive || mainProcAlive
        } catch (_: Exception) {
            true
        }
        if (!stillAlive) {
            finishedCheck = true
            runCatching {
                val launch = Intent(applicationContext, MainActivity::class.java).apply {
                    action = Intent.ACTION_MAIN
                    addCategory(Intent.CATEGORY_LAUNCHER)
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                }
                applicationContext.startActivity(launch)
            }
            finishSelf()
        } else if (++attempts < 10) {
            handler.postDelayed(checkRunnable, 150L)
        } else {
            finishedCheck = true
            finishSelf()
        }
    }
}
