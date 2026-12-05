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

/**
 * Batch 异步任务的「到点提醒」。
 *
 * 只负责在 24 小时到期时弹一条通知，不做任何网络请求——
 * 用户手机可能无法直连 Gemini，取图必须回到 App 内走代理。
 */
object KomiBatchAlarm {
    private const val PREFS = "ikun_batch_alarms"
    const val NOTIF_ID = 1101

    fun schedule(c: Context, payload: JSONObject, dueAt: Long): Boolean {
        val jobName = payload.optString("jobName")
        if (jobName.isEmpty()) return false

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

    /** 到期通知：点一下直接进 App 收图。 */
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
        val text = "$count 张图已到期 · $model\n点这里回 App 取图（走代理）"

        val b = NotificationCompat.Builder(c, "ikun_result")
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle("🎨 Batch 图片可以收了")
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(pi)
        nm.notify(NOTIF_ID, b.build())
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
            KomiBatchAlarm.notifyDue(c, p)
            // 提醒发出即清除，避免下次重启重复弹；真没收到可回 App 用「现在收」重试
            KomiBatchAlarm.cancel(c, p.optString("jobName"))
        } catch (_: Exception) {
        }
    }
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent?) {
        if (intent?.action != Intent.ACTION_BOOT_COMPLETED) return
        val now = System.currentTimeMillis()
        for ((_, payload) in KomiBatchAlarm.pending(c)) {
            val due = payload.optLong("dueAt", 0L)
            val at = if (due <= now) now + 60_000L else due
            payload.put("dueAt", at)
            KomiBatchAlarm.schedule(c, payload, at)
        }
    }
}
