package com.cangjie.novel.cangjie_app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.speech.RecognizerIntent
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.Locale

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.cangjie.novel/runtime"
        private const val REQ_SPEECH = 4102
        private const val REQ_NOTIF = 4103
    }

    private var methodChannel: MethodChannel? = null
    private var pendingSpeechResult: MethodChannel.Result? = null
    private var askedNotifPermissionThisSession = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "ensureStarted" -> {
                    maybeRequestNotificationPermission()
                    try {
                        val intent = Intent(this, ProotRuntimeService::class.java).apply {
                            action = ProotRuntimeService.ACTION_START
                        }
                        startForegroundService(intent)
                        result.success(RuntimeBridgeState.snapshotMap())
                    } catch (t: Throwable) {
                        result.error("FGS_START_FAILED", t.message ?: "无法启动本地引擎服务", null)
                    }
                }
                "getStatus" -> {
                    result.success(RuntimeBridgeState.snapshotMap())
                }
                "getLogs" -> {
                    result.success(RuntimeBridgeState.snapshotLogs())
                }
                "restartRuntime" -> {
                    try {
                        val intent = Intent(this, ProotRuntimeService::class.java).apply {
                            action = ProotRuntimeService.ACTION_RESTART
                        }
                        startForegroundService(intent)
                        result.success(true)
                    } catch (t: Throwable) {
                        result.error("FGS_RESTART_FAILED", t.message ?: "无法重启本地引擎服务", null)
                    }
                }
                "stopRuntime" -> {
                    runCatching {
                        stopService(Intent(this, ProotRuntimeService::class.java))
                    }
                    result.success(true)
                }
                "isIgnoringBatteryOptimizations" -> {
                    val pm = getSystemService(POWER_SERVICE) as PowerManager
                    result.success(pm.isIgnoringBatteryOptimizations(packageName))
                }
                "requestIgnoreBatteryOptimizations" -> {
                    val ok = runCatching {
                        val pm = getSystemService(POWER_SERVICE) as PowerManager
                        if (pm.isIgnoringBatteryOptimizations(packageName)) {
                            true
                        } else {
                            val req = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                data = Uri.parse("package:$packageName")
                            }
                            if (req.resolveActivity(packageManager) != null) {
                                startActivity(req)
                            } else {
                                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                            }
                            true
                        }
                    }.getOrDefault(false)
                    result.success(ok)
                }
                "startSpeechRecognition" -> {
                    launchSpeechRecognition(result)
                }
                "ensureWorkspace" -> {
                    val rawNovelId = (call.argument<String>("novelId") ?: "default").trim().ifBlank { "default" }
                    val safeDirName = safeWorkspaceDirName(rawNovelId)
                    val dir = File(filesDir, "cangjie-data/workspaces/$safeDirName")
                    val ok = runCatching {
                        dir.mkdirs()
                        dir.isDirectory
                    }.getOrDefault(false)
                    result.success(ok)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        pendingSpeechResult?.error("CANCELLED", "页面已销毁", null)
        pendingSpeechResult = null
        super.onDestroy()
    }

    private fun safeWorkspaceDirName(raw: String): String {
        val cleaned = raw.replace(Regex("[^a-zA-Z0-9_-]"), "_")
        if (cleaned == raw && raw.length <= 64) return raw
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(raw.toByteArray(Charsets.UTF_8))
            .take(4)
            .joinToString("") { "%02x".format(it) }
        val prefix = cleaned.trim('_').take(32)
        return if (prefix.isNotEmpty()) "${prefix}_$digest" else "ws_$digest"
    }

    private fun maybeRequestNotificationPermission() {
        if (askedNotifPermissionThisSession) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) {
                askedNotifPermissionThisSession = true
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    REQ_NOTIF,
                )
            }
        }
    }

    private fun launchSpeechRecognition(result: MethodChannel.Result) {
        if (pendingSpeechResult != null) {
            result.error("SPEECH_BUSY", "语音识别正在进行中", null)
            return
        }
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.CHINA.toLanguageTag())
            putExtra(RecognizerIntent.EXTRA_PROMPT, "请说话，仓颉正在聆听…")
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        }
        if (intent.resolveActivity(packageManager) == null) {
            result.error("NO_SPEECH_ENGINE", "系统未安装语音识别服务（可使用键盘语音输入）", null)
            return
        }
        pendingSpeechResult = result
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_SPEECH)
        } catch (t: Throwable) {
            pendingSpeechResult = null
            result.error("SPEECH_LAUNCH_FAILED", t.message ?: "无法启动语音识别", null)
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_SPEECH) {
            val pending = pendingSpeechResult
            pendingSpeechResult = null
            if (pending == null) return
            if (resultCode == Activity.RESULT_OK && data != null) {
                val matches = data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
                pending.success(matches?.firstOrNull() ?: "")
            } else {
                pending.success("")
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }
}
