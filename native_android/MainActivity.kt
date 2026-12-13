package ai.ikunattacker.ikunwb

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import android.os.Build
import android.os.Bundle
import androidx.core.app.ActivityCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "ai.ikunattacker.ikunwb/native"
    private val ioExecutor = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 33 && ActivityCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                700
            )
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSystemProxy" -> {
                        result.success(readSystemProxy())
                    }
                    "openUrl" -> {
                        val url = call.argument<String>("url") ?: ""
                        if (url.isEmpty()) {
                            result.success(false)
                        } else {
                            try {
                                startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("OPEN_URL", e.message ?: "open failed", null)
                            }
                        }
                    }
                    "saveToGallery" -> {
                        val srcPath = call.argument<String>("filePath") ?: ""
                        val name = call.argument<String>("name") ?: "ikun_${System.currentTimeMillis()}.png"
                        val mime = call.argument<String>("mime") ?: "image/png"
                        ioExecutor.execute {
                            try {
                                val savedPath = KomiMedia.saveFromFile(applicationContext, srcPath, name, mime)
                                runOnUiThread { result.success(mapOf("path" to savedPath)) }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error("SAVE_ERR", e.message ?: "save failed", null)
                                }
                            }
                        }
                    }
                    "notifyShow" -> {
                        val title = call.argument<String>("title") ?: "ikun新媒体制作中心"
                        val text = call.argument<String>("text") ?: "生成中…"
                        val priority = call.argument<String>("priority") ?: "default"
                        KomiService.start(applicationContext, title, text, priority)
                        result.success(null)
                    }
                    "notifyUpdate" -> {
                        val text = call.argument<String>("text") ?: ""
                        val progress = call.argument<Int>("progress") ?: -1
                        KomiService.notifyUpdate(applicationContext, text, progress)
                        result.success(null)
                    }
                    "notifyHide" -> {
                        KomiService.stop(applicationContext)
                        result.success(null)
                    }
                    "notifyResult" -> {
                        val ok = call.argument<Boolean>("ok") ?: false
                        val text = call.argument<String>("text") ?: ""
                        KomiService.notifyResult(applicationContext, ok, text)
                        result.success(null)
                    }
                    "hasNotifPermission" -> {
                        result.success(notifGranted())
                    }
                    "requestNotifPermission" -> {
                        if (Build.VERSION.SDK_INT < 33 || notifGranted()) {
                            result.success(true)
                        } else {
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                701
                            )
                            result.success(false)
                        }
                    }
                    "isBatteryExempt" -> {
                        result.success(isExempt())
                    }
                    "requestBatteryExemption" -> {
                        try {
                            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                            if (pm.isIgnoringBatteryOptimizations(packageName)) {
                                result.success(true)
                            } else {
                                val i = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                                i.data = Uri.parse("package:$packageName")
                                startActivity(i)
                                result.success(false)
                            }
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "scheduleBatchAlarm" -> {
                        try {
                            val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()
                            val payload = org.json.JSONObject()
                            payload.put("jobName", args["jobName"]?.toString() ?: "")
                            payload.put("model", args["model"]?.toString() ?: "")
                            payload.put("prompt", args["prompt"]?.toString() ?: "")
                            payload.put("platform", args["platform"]?.toString() ?: "Gemini 官方")
                            payload.put("count", (args["count"] as? Number)?.toInt() ?: 1)
                            payload.put("createdAt", (args["createdAt"] as? Number)?.toLong() ?: System.currentTimeMillis())
                            payload.put("intervalMs", (args["intervalMs"] as? Number)?.toLong() ?: 86_400_000L)
                            val dueAt = (args["dueAt"] as? Number)?.toLong() ?: 0L
                            payload.put("dueAt", dueAt)
                            result.success(KomiBatchAlarm.schedule(applicationContext, payload, dueAt))
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "cancelBatchAlarm" -> {
                        val jobName = call.argument<String>("jobName") ?: ""
                        if (jobName.isNotEmpty()) KomiBatchAlarm.cancel(applicationContext, jobName)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun notifGranted(): Boolean {
        if (Build.VERSION.SDK_INT < 33) return true
        return ActivityCompat.checkSelfPermission(
            this,
            Manifest.permission.POST_NOTIFICATIONS
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun isExempt(): Boolean {
        return try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            pm.isIgnoringBatteryOptimizations(packageName)
        } catch (_: Exception) {
            true
        }
    }

    private fun readSystemProxy(): Map<String, Any?> {
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val proxyInfo = cm.defaultProxy
            if (proxyInfo != null) {
                val host = proxyInfo.host
                val port = proxyInfo.port
                val pacUrl = proxyInfo.pacFileUrl?.toString()
                if (!host.isNullOrBlank() && port > 0) {
                    return mapOf(
                        "enabled" to true,
                        "mode" to "http",
                        "host" to host,
                        "port" to port,
                        "url" to "http://$host:$port",
                        "pacUrl" to pacUrl
                    )
                }
                if (!pacUrl.isNullOrBlank() && pacUrl != "null") {
                    return mapOf(
                        "enabled" to true,
                        "mode" to "pac",
                        "host" to null,
                        "port" to null,
                        "url" to null,
                        "pacUrl" to pacUrl
                    )
                }
            }
        } catch (_: Exception) {}

        val httpHost = System.getProperty("http.proxyHost") ?: System.getProperty("https.proxyHost")
        val httpPort = (System.getProperty("http.proxyPort") ?: System.getProperty("https.proxyPort"))?.toIntOrNull()
        if (!httpHost.isNullOrBlank() && httpPort != null && httpPort > 0) {
            return mapOf(
                "enabled" to true,
                "mode" to "http",
                "host" to httpHost,
                "port" to httpPort,
                "url" to "http://$httpHost:$httpPort",
                "pacUrl" to null
            )
        }

        val socksHost = System.getProperty("socksProxyHost")
        val socksPort = System.getProperty("socksProxyPort")?.toIntOrNull()
        if (!socksHost.isNullOrBlank() && socksPort != null && socksPort > 0) {
            return mapOf(
                "enabled" to true,
                "mode" to "socks",
                "host" to socksHost,
                "port" to socksPort,
                "url" to "socks5://$socksHost:$socksPort",
                "pacUrl" to null
            )
        }

        return mapOf(
            "enabled" to false,
            "mode" to "none",
            "host" to null,
            "port" to null,
            "url" to null,
            "pacUrl" to null
        )
    }
}
