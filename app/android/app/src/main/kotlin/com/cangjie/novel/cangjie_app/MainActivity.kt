package com.cangjie.novel.cangjie_app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.speech.RecognizerIntent
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.cangjie.novel/runtime"
        private const val REQ_SPEECH = 4102
        private const val REQ_NOTIF = 4103
    }

    private var pendingSpeechResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "ensureStarted" -> {
                    maybeRequestNotificationPermission()
                    val intent = Intent(this, ProotRuntimeService::class.java).apply {
                        action = ProotRuntimeService.ACTION_START
                    }
                    startForegroundService(intent)
                    result.success(RuntimeBridgeState.snapshotMap())
                }
                "getStatus" -> {
                    result.success(RuntimeBridgeState.snapshotMap())
                }
                "getLogs" -> {
                    result.success(RuntimeBridgeState.snapshotLogs())
                }
                "restartRuntime" -> {
                    val intent = Intent(this, ProotRuntimeService::class.java).apply {
                        action = ProotRuntimeService.ACTION_RESTART
                    }
                    startForegroundService(intent)
                    result.success(true)
                }
                "stopRuntime" -> {
                    val intent = Intent(this, ProotRuntimeService::class.java).apply {
                        action = ProotRuntimeService.ACTION_STOP
                    }
                    startService(intent)
                    result.success(true)
                }
                "startSpeechRecognition" -> {
                    launchSpeechRecognition(result)
                }
                "ensureWorkspace" -> {
                    val novelId = (call.argument<String>("novelId") ?: "default")
                        .replace(Regex("[^a-zA-Z0-9_-]"), "_")
                        .ifBlank { "default" }
                    val dir = java.io.File(filesDir, "cangjie-data/workspaces/$novelId")
                    dir.mkdirs()
                    result.success(dir.exists())
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun maybeRequestNotificationPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) {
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
        @Suppress("DEPRECATION")
        startActivityForResult(intent, REQ_SPEECH)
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
