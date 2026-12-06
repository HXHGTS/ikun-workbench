package ai.ikunattacker.ikunwb

import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONObject
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Batch 异步任务的「到点提醒」：
 * - 只弹通知提醒用户打开 App 试试收图，绝不联网、也不声称“自动收图”；
 * - 若用户还没来收（或未取消），到点后会自动把闹钟顺延到「设定间隔的下一个整数倍」。
 */
object KomiBatchAlarm {
    private const val PREFS = "ikun_batch_alarms"
    private const val MIN_STEP_MS = 30L * 60L * 1000L // 0.5h
    private const val WEEK_MS = 7L * 24L * 60L * 60L * 1000L
    const val NOTIF_ID = 1101

    fun schedule(c: Context, payload: JSONObject, dueAt: Long): Boolean {
        val jobName = payload.optString("jobName")
        if (jobName.isEmpty()) return false

        payload.put("dueAt", dueAt)
        val sp = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        sp.edit().putString(jobName, payload.toString()).apply()

        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pi = pendingIntent(c, jobName, payload)
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !am.canScheduleExactAlarms()) {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, dueAt, pi)
            } else {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, dueAt, pi)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    fun cancel(c: Context, jobName: String) {
        val sp = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val raw = sp.getString(jobName, null)
        sp.edit().remove(jobName).apply()
        if (raw == null) return
        try {
            val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            am.cancel(pendingIntent(c, jobName, JSONObject(raw)))
        } catch (_: Exception) {
        }
    }

    fun pending(c: Context): List<Pair<String, JSONObject>> {
        val sp = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        return sp.all.mapNotNull { (k, v) ->
            try {
                k to JSONObject(v as String)
            } catch (_: Exception) {
                null
            }
        }
    }

    fun nextMultipleDueAt(createdAt: Long, now: Long, intervalMs: Long): Long {
        val step = max(intervalMs, MIN_STEP_MS)
        if (now < createdAt + step) return createdAt + step
        val k = ((now - createdAt) / step) + 1L
        return createdAt + k * step
    }

    private fun formatHours(intervalMs: Long): String {
        val h = max(intervalMs, MIN_STEP_MS).toDouble() / 3_600_000.0
        val rounded = (h * 2.0).roundToInt() / 2.0
        val tenths = (rounded * 10.0).roundToInt()
        return if (tenths % 10 == 0) {
            "${tenths / 10} 小时"
        } else {
            "${tenths / 10}.${tenths % 10} 小时"
        }
    }

    /** 到期通知：幽默提醒用户定好的收图时间到了，可以打开 App 试试。 */
    fun notifyDue(c: Context, payload: JSONObject) {
        KomiService.createChannels(c)
        val nm = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val launch = c.packageManager.getLaunchIntentForPackage(c.packageName)?.apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("open_batch", true)
        }
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) flags = flags or PendingIntent.FLAG_IMMUTABLE
        val pi = PendingIntent.getActivity(c, 2, launch ?: Intent(), flags)

        val count = payload.optInt("count", 1)
        val model = payload.optString("model")
        val intervalMs = max(payload.optLong("intervalMs", 86_400_000L), MIN_STEP_MS)
        val createdAt = payload.optLong("createdAt", System.currentTimeMillis() - intervalMs)
        val now = System.currentTimeMillis()
        val round = max(1L, ((now - createdAt + 60_000L) / intervalMs)).toInt()
        val hText = formatHours(intervalMs)

        val (title, text) = if (round <= 1) {
            "⏰ 叮咚！定好的 $hText 收图时间到啦" to
                "古见大小姐可能已经摸鱼画完啦～快打开 App 试试手气，把这 $count 张图领回家！（$model）"
        } else {
            "⏰ 第 $round 轮整点提醒（${hText}×$round）到啦" to
                "上次还没蹲到图？按你定的 $hText 整数倍再来喊你一声，点这里打开 App 试试，说不定刚出炉！（$count 张 · $model）"
        }

        val b = NotificationCompat.Builder(c, "ikun_result")
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(pi)
        nm.notify(NOTIF_ID + (payload.optString("jobName").hashCode() and 0x7FFF), b.build())
    }

    fun isStillScheduled(c: Context, jobName: String): Boolean {
        val sp = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        return sp.contains(jobName)
    }

    fun maxDeadline(createdAt: Long, intervalMs: Long): Long {
        return createdAt + max(WEEK_MS, 3L * max(intervalMs, MIN_STEP_MS))
    }

    private fun pendingIntent(c: Context, jobName: String, payload: JSONObject): PendingIntent {
        val i = Intent(c, BatchAlarmReceiver::class.java).apply {
            action = "ai.ikunattacker.ikunwb.BATCH_DUE"
            putExtra("payload", payload.toString())
        }
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) flags = flags or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getBroadcast(c, jobName.hashCode(), i, flags)
    }
}

class BatchAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent?) {
        val raw = intent?.getStringExtra("payload") ?: return
        try {
            val p = JSONObject(raw)
            val jobName = p.optString("jobName")
            if (jobName.isEmpty() || !KomiBatchAlarm.isStillScheduled(c, jobName)) return

            KomiBatchAlarm.notifyDue(c, p)

            // 没收到图的话，在「设定间隔的整数倍」自动续排下一轮提醒，直到回 App 收完取消
            val intervalMs = p.optLong("intervalMs", 86_400_000L)
            val createdAt = p.optLong("createdAt", System.currentTimeMillis() - intervalMs)
            val nextDue = KomiBatchAlarm.nextMultipleDueAt(createdAt, System.currentTimeMillis(), intervalMs)
            if (nextDue <= KomiBatchAlarm.maxDeadline(createdAt, intervalMs)) {
                KomiBatchAlarm.schedule(c, p, nextDue)
            } else {
                KomiBatchAlarm.cancel(c, jobName)
            }
        } catch (_: Exception) {
        }
    }
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent?) {
        if (intent?.action != Intent.ACTION_BOOT_COMPLETED) return
        val now = System.currentTimeMillis()
        for ((_, payload) in KomiBatchAlarm.pending(c)) {
            val intervalMs = payload.optLong("intervalMs", 86_400_000L)
            val createdAt = payload.optLong("createdAt", now - intervalMs)
            val due = payload.optLong("dueAt", 0L)
            val at = if (due <= now) KomiBatchAlarm.nextMultipleDueAt(createdAt, now, intervalMs) else due
            if (at <= KomiBatchAlarm.maxDeadline(createdAt, intervalMs)) {
                KomiBatchAlarm.schedule(c, payload, at)
            } else {
                KomiBatchAlarm.cancel(c, payload.optString("jobName"))
            }
        }
    }
}
