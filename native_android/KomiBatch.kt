package ai.ikunattacker.ikunwb

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Base64
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * Batch 异步任务的原生侧：
 * 1) KomiBatchAlarm   —— 用 AlarmManager 在到期时刻唤醒（不轮询）
 * 2) BatchAlarmReceiver —— 闹钟到点后拉起前台服务
 * 3) KomiBatchService —— 单次 GET 取回图片、落盘、写清单、发通知
 * 4) BootReceiver     —— 重启后按记录重新排期
 */
object KomiBatchAlarm {
    private const val PREFS = "ikun_batch_alarms"

    fun schedule(c: Context, payload: JSONObject, dueAt: Long): Boolean {
        val jobName = payload.optString("jobName")
        if (jobName.isEmpty()) return false

        val sp = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        sp.edit().putString(jobName, payload.toString()).apply()

        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pi = pendingIntent(c, jobName, payload, dueAt)
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !am.canScheduleExactAlarms()) {
                // 没有精确闹钟权限时退化为非精确（Doze 下可能延后，但不会丢失）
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
            am.cancel(pendingIntent(c, jobName, JSONObject(raw), 0L))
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

    private fun pendingIntent(c: Context, jobName: String, payload: JSONObject, dueAt: Long): PendingIntent {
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
            val i = Intent(c, KomiBatchService::class.java).apply {
                putExtra("payload", raw)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                c.startForegroundService(i)
            } else {
                c.startService(i)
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
            val due = payload.optLong("dueAt", 0L)
            val at = if (due <= now) now + 60_000L else due
            payload.put("dueAt", at)
            KomiBatchAlarm.schedule(c, payload, at)
        }
    }
}

class KomiBatchService : android.app.Service() {
    companion object {
        private const val NOTIF_ID = 1003
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val raw = intent?.getStringExtra("payload") ?: return START_NOT_STICKY
        KomiService.createChannels(this)
        startForegroundCompat(
            NotificationCompat.Builder(this, "ikun_gen_low")
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle("ikun · Batch 收图")
                .setContentText("正在取回结果…")
                .setOngoing(true)
                .build()
        )
        Thread {
            try {
                run(raw)
            } catch (e: Exception) {
                KomiService.notifyResult(this, false, "Batch 收取失败：${e.message}")
            } finally {
                stopSelf()
            }
        }.start()
        return START_NOT_STICKY
    }

    private fun startForegroundCompat(n: Notification) {
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIF_ID, n)
        }
    }

    private fun run(raw: String) {
        val p = JSONObject(raw)
        val jobName = p.optString("jobName")
        val apiKey = p.optString("apiKey")
        val baseUrl = p.optString("baseUrl", "https://generativelanguage.googleapis.com/v1beta")
        val model = p.optString("model")
        val prompt = p.optString("prompt")
        val platform = p.optString("platform", "Gemini 官方")

        val url = URL("${baseUrl.trimEnd('/')}/$jobName")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 20_000
            readTimeout = 60_000
            setRequestProperty("x-goog-api-key", apiKey)
        }
        val text = conn.inputStream.bufferedReader().use { it.readText() }
        val body = JSONObject(text)
        val state = body.optString("state", body.optJSONObject("metadata")?.optString("state") ?: "")

        if (state != "JOB_STATE_SUCCEEDED") {
            // 没跑完：顺延 6 小时再叫醒，不轮询
            val next = System.currentTimeMillis() + 6 * 60 * 60 * 1000L
            p.put("dueAt", next)
            KomiBatchAlarm.schedule(this, p, next)
            KomiService.notifyResult(this, false, "Batch 仍在处理（$state），6 小时后再试")
            return
        }

        val dest = body.optJSONObject("dest") ?: body.optJSONObject("response")?.optJSONObject("dest")
        val list = dest?.optJSONArray("inlinedResponses") ?: dest?.optJSONArray("inlined_responses")
        val dir = File(filesDir, "komi_media")
        if (!dir.exists()) dir.mkdirs()

        val saved = mutableListOf<JSONObject>()
        var idx = 0
        if (list != null) {
            for (i in 0 until list.length()) {
                val resp = list.optJSONObject(i)?.optJSONObject("response") ?: continue
                val parts = resp.optJSONArray("candidates")?.optJSONObject(0)
                    ?.optJSONObject("content")?.optJSONArray("parts") ?: continue
                for (k in 0 until parts.length()) {
                    val part = parts.optJSONObject(k) ?: continue
                    if (part.optBoolean("thought", false)) continue
                    val inline = part.optJSONObject("inlineData") ?: part.optJSONObject("inline_data")
                    val data = inline?.optString("data") ?: continue
                    if (data.isEmpty()) continue
                    val mime = inline.optString("mimeType", inline.optString("mime_type", "image/png"))
                    val ext = when {
                        mime.contains("webp") -> "webp"
                        mime.contains("jpeg") || mime.contains("jpg") -> "jpg"
                        else -> "png"
                    }
                    val f = File(dir, "komi_batch_${System.currentTimeMillis()}_${idx++}.$ext")
                    f.writeBytes(Base64.decode(data, Base64.DEFAULT))
                    saved.add(JSONObject().apply {
                        put("file", f.absolutePath)
                        put("mime", mime)
                        put("model", model)
                        put("prompt", prompt)
                        put("platform", platform)
                        put("createdAt", System.currentTimeMillis())
                    })
                }
            }
        }

        if (saved.isEmpty()) {
            KomiService.notifyResult(this, false, "Batch 完成但没有返回图片")
            return
        }

        // 追加到清单，等 App 下次启动导入历史
        val manifest = File(dir, "pending_batch_import.json")
        val arr = try {
            if (manifest.exists()) JSONArray(manifest.readText()) else JSONArray()
        } catch (_: Exception) {
            JSONArray()
        }
        for (o in saved) arr.put(o)
        manifest.writeText(arr.toString())

        KomiBatchAlarm.cancel(this, jobName)
        KomiService.notifyResult(this, true, "${saved.size} 张 Batch 图片已收回，打开 App 查看")
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
