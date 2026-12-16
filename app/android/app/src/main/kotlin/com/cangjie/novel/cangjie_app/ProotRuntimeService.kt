package com.cangjie.novel.cangjie_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.system.Os
import java.io.BufferedReader
import java.io.File
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.regex.Pattern

object RuntimeBridgeState {
    private const val MAX_LOGS = 400
    private val logs = ArrayDeque<String>(MAX_LOGS)

    @Volatile var phase: String = "idle" // idle | extracting | starting | ready | error
    @Volatile var message: String = "待启动本地双核引擎"
    @Volatile var progress: Double = 0.0
    @Volatile var plotpilotReady: Boolean = false
    @Volatile var dshReady: Boolean = false
    @Volatile var dshToken: String? = null
    @Volatile var launchMode: String = "tawcroot"
    @Volatile var lastError: String? = null

    const val PLOTPILOT_URL = "http://127.0.0.1:8005"
    const val DSH_URL = "http://127.0.0.1:3080"

    @Synchronized
    fun appendLog(tag: String, line: String) {
        if (logs.size >= MAX_LOGS) {
            logs.removeFirst()
        }
        logs.addLast("[$tag] $line")
    }

    @Synchronized
    fun clearLogs() {
        logs.clear()
    }

    @Synchronized
    fun snapshotLogs(): List<String> = logs.toList()

    fun snapshotMap(): Map<String, Any?> = mapOf(
        "phase" to phase,
        "ready" to (plotpilotReady && dshReady && dshToken != null),
        "plotpilotReady" to plotpilotReady,
        "dshReady" to dshReady,
        "plotpilotUrl" to PLOTPILOT_URL,
        "dshUrl" to DSH_URL,
        "dshToken" to dshToken,
        "launchMode" to launchMode,
        "progress" to progress,
        "message" to message,
        "lastError" to lastError,
    )
}

class ProotRuntimeService : Service() {
    companion object {
        private const val CHANNEL_ID = "cangjie_proot_runtime"
        private const val NOTIF_ID = 4101
        private const val RUNTIME_VERSION = "0.3.6-arm64-tawc1"
        private val TOKEN_REGEX = Pattern.compile("http://127\\.0\\.0\\.1:3080/\\?token=([A-Za-z0-9_-]+)")
        const val ACTION_START = "com.cangjie.novel.START_RUNTIME"
        const val ACTION_RESTART = "com.cangjie.novel.RESTART_RUNTIME"
        const val ACTION_STOP = "com.cangjie.novel.STOP_RUNTIME"
    }

    private val desiredRunning = AtomicBoolean(false)
    private val starting = AtomicBoolean(false)
    private val supervisorPool = Executors.newCachedThreadPool()
    private val fallbackLock = Any()

    @Volatile private var forceProotFallback: Boolean = false
    @Volatile private var plotpilotProc: Process? = null
    @Volatile private var dshProc: Process? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                desiredRunning.set(false)
                stopChildren()
                RuntimeBridgeState.phase = "idle"
                RuntimeBridgeState.plotpilotReady = false
                RuntimeBridgeState.dshReady = false
                RuntimeBridgeState.message = "本地双核已停止"
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_RESTART -> {
                promoteForeground("正在重启本地双核引擎…")
                supervisorPool.execute {
                    stopChildren()
                    RuntimeBridgeState.plotpilotReady = false
                    RuntimeBridgeState.dshReady = false
                    RuntimeBridgeState.dshToken = null
                    Thread.sleep(400)
                    desiredRunning.set(true)
                    bootSequence(forceCheck = true)
                }
                return START_STICKY
            }
            else -> {
                promoteForeground("正在准备仓颉本地运行环境…")
                if (desiredRunning.compareAndSet(false, true) || RuntimeBridgeState.phase == "error") {
                    RuntimeBridgeState.lastError = null
                    supervisorPool.execute { bootSequence(forceCheck = false) }
                }
                return START_STICKY
            }
        }
    }

    override fun onDestroy() {
        desiredRunning.set(false)
        stopChildren()
        supervisorPool.shutdownNow()
        super.onDestroy()
    }

    private fun promoteForeground(text: String) {
        val notification = buildNotification(text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIF_ID, notification)
        }
    }

    private fun updateNotification(text: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(NOTIF_ID, buildNotification(text))
    }

    private fun ensureChannel() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_ID) == null) {
            val ch = NotificationChannel(
                CHANNEL_ID,
                "仓颉本地引擎服务",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "保持 dsh 与 PlotPilot 本地后台服务在后台持续运行"
                setShowBadge(false)
            }
            nm.createNotificationChannel(ch)
        }
    }

    private fun buildNotification(contentText: String): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val pi = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("仓颉 · 本地 AI 双核引擎")
            .setContentText(contentText)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentIntent(pi)
            .setOngoing(true)
            .build()
    }

    private fun bootSequence(forceCheck: Boolean) {
        if (!starting.compareAndSet(false, true)) return
        try {
            val nativeDir = File(applicationInfo.nativeLibraryDir)
            val prootBin = File(nativeDir, "libproot.so")
            val prootLoader = File(nativeDir, "libproot_loader.so")
            val prootLoader32 = File(nativeDir, "libproot_loader32.so")
            if (!prootBin.exists() || !prootLoader.exists()) {
                throw IllegalStateException("Missing PRoot binaries in $nativeDir")
            }

            val rootfsDir = File(filesDir, "rootfs")
            val hostDataDir = File(filesDir, "cangjie-data")
            val ppDataDir = File(hostDataDir, "plotpilot")
            val dshHomeDir = File(hostDataDir, "dsh-home")
            val workspacesDir = File(hostDataDir, "workspaces")
            val v8CacheDir = File(hostDataDir, "v8-compile-cache")
            val prootTmpDir = File(filesDir, "proot-tmp")
            val devViewDir = File(filesDir, "dev-view")
            val fallbackMarker = File(filesDir, "tawcroot_fallback_$RUNTIME_VERSION")
            ppDataDir.mkdirs()
            dshHomeDir.mkdirs()
            workspacesDir.mkdirs()
            v8CacheDir.mkdirs()
            prootTmpDir.mkdirs()

            val stampFile = File(rootfsDir, ".cangjie_runtime_version")
            val needExtract = forceCheck || !stampFile.exists() || stampFile.readText().trim() != RUNTIME_VERSION
            if (needExtract && (!stampFile.exists() || stampFile.readText().trim() != RUNTIME_VERSION)) {
                RuntimeBridgeState.phase = "extracting"
                RuntimeBridgeState.progress = 0.1
                RuntimeBridgeState.message = "首次解压 Ubuntu ARM64 与 Python 环境…"
                updateNotification(RuntimeBridgeState.message)
                RuntimeBridgeState.appendLog("boot", "Extracting rootfs into ${rootfsDir.absolutePath}")
                if (rootfsDir.exists()) {
                    rootfsDir.deleteRecursively()
                }
                rootfsDir.mkdirs()
                TarGzExtractor.extractAssetTarGz(
                    assets,
                    "runtime/cangjie-rootfs-arm64.cjbin",
                    rootfsDir,
                ) { msg ->
                    RuntimeBridgeState.message = msg
                }

                RuntimeBridgeState.progress = 0.55
                RuntimeBridgeState.message = "正在部署 PlotPilot 与 dsh 内核…"
                updateNotification(RuntimeBridgeState.message)
                RuntimeBridgeState.appendLog("boot", "Extracting backends into ${rootfsDir.absolutePath}")
                TarGzExtractor.extractAssetTarGz(
                    assets,
                    "runtime/cangjie-backends.cjbin",
                    rootfsDir,
                ) { msg ->
                    RuntimeBridgeState.message = msg
                }
                stampFile.writeText(RUNTIME_VERSION)
                RuntimeBridgeState.appendLog("boot", "Runtime version $RUNTIME_VERSION extracted")
            }

            prepareRootfsMounts(rootfsDir)
            TawcrootHelper.prepareMounts(rootfsDir, devViewDir)

            forceProotFallback = !TawcrootHelper.isSupported(nativeDir) || fallbackMarker.exists()
            RuntimeBridgeState.launchMode = if (forceProotFallback) "proot" else "tawcroot"
            if (forceProotFallback) {
                TawcrootHelper.untangleLinksIfNeeded(rootfsDir) { msg ->
                    RuntimeBridgeState.appendLog("tawcroot", msg)
                }
            }
            RuntimeBridgeState.appendLog("boot", "Launch mode selected: ${RuntimeBridgeState.launchMode}")

            RuntimeBridgeState.phase = "starting"
            RuntimeBridgeState.progress = 0.8
            RuntimeBridgeState.message = "正在启动 PlotPilot (:8005) 与 dsh (:3080)…"
            updateNotification(RuntimeBridgeState.message)

            launchManagedProcess(
                tag = "plotpilot",
                nativeDir = nativeDir,
                prootTmpDir = prootTmpDir,
                devViewDir = devViewDir,
                fallbackMarker = fallbackMarker,
                rootfsDir = rootfsDir,
                hostDataDir = hostDataDir,
                workDirInProot = "/opt/plotpilot",
                innerEnv = mapOf(
                    "HOME" to "/root",
                    "PATH" to "/opt/plotpilot-venv/bin:/opt/node/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
                    "PYTHONPATH" to "/opt/plotpilot",
                    "PLOTPILOT_PROD_DATA_DIR" to "/root/cangjie-data/plotpilot",
                    "PLOTPILOT_DISABLE_LOCAL_EMBEDDING" to "1",
                    "PLOTPILOT_THREAD_DAEMON" to "1",
                    "PYTHONUNBUFFERED" to "1",
                    "SSL_CERT_FILE" to "/etc/ssl/certs/ca-certificates.crt",
                ),
                innerArgs = listOf(
                    "/opt/plotpilot-venv/bin/python",
                    "-m",
                    "uvicorn",
                    "interfaces.main:app",
                    "--host",
                    "127.0.0.1",
                    "--port",
                    "8005",
                ),
                setter = { p -> plotpilotProc = p },
                onLine = { },
            )

            val dshArgs = ArrayList<String>().apply {
                add("/opt/node/bin/node")
                if (File(rootfsDir, "opt/cangjie/boot-cache.mjs").isFile) {
                    add("--import=/opt/cangjie/boot-cache.mjs")
                }
                add("/opt/dsh/lib/bin.js")
                add("web")
                add("--no-open")
                add("--host")
                add("127.0.0.1")
                add("--port")
                add("3080")
            }

            launchManagedProcess(
                tag = "dsh",
                nativeDir = nativeDir,
                prootTmpDir = prootTmpDir,
                devViewDir = devViewDir,
                fallbackMarker = fallbackMarker,
                rootfsDir = rootfsDir,
                hostDataDir = hostDataDir,
                workDirInProot = "/root/cangjie-data/dsh-home",
                innerEnv = mapOf(
                    "HOME" to "/root/cangjie-data/dsh-home",
                    "PATH" to "/opt/node/bin:/opt/plotpilot-venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
                    "DSH_PROOT_SINGLE_PROCESS_LOCK" to "1",
                    "NODE_COMPILE_CACHE" to "/root/cangjie-data/v8-compile-cache",
                    "NODE_OPTIONS" to "--dns-result-order=ipv4first",
                    "SSL_CERT_FILE" to "/etc/ssl/certs/ca-certificates.crt",
                    "NODE_EXTRA_CA_CERTS" to "/etc/ssl/certs/ca-certificates.crt",
                ),
                innerArgs = dshArgs,
                setter = { p -> dshProc = p },
                onLine = { line ->
                    val matcher = TOKEN_REGEX.matcher(line)
                    if (matcher.find()) {
                        RuntimeBridgeState.dshToken = matcher.group(1)
                    }
                },
            )

            monitorReadinessLoop()
        } catch (t: Throwable) {
            RuntimeBridgeState.phase = "error"
            RuntimeBridgeState.lastError = t.message ?: t.toString()
            RuntimeBridgeState.message = "启动失败：${RuntimeBridgeState.lastError}"
            RuntimeBridgeState.appendLog("boot-err", RuntimeBridgeState.lastError ?: "unknown")
            updateNotification(RuntimeBridgeState.message)
        } finally {
            starting.set(false)
        }
    }

    private fun prepareRootfsMounts(rootfsDir: File) {
        listOf("dev", "proc", "sys", "tmp", "root/cangjie-data", "etc").forEach { sub ->
            File(rootfsDir, sub).mkdirs()
        }
        runCatching { Os.chmod(File(rootfsDir, "tmp").absolutePath, 0b111111111) }
        val resolv = File(rootfsDir, "etc/resolv.conf")
        runCatching { resolv.delete() }
        resolv.writeText("nameserver 223.5.5.5\nnameserver 119.29.29.29\nnameserver 8.8.8.8\n")
        val hosts = File(rootfsDir, "etc/hosts")
        if (!hosts.exists() || !hosts.readText().contains("localhost")) {
            runCatching { hosts.delete() }
            hosts.writeText("127.0.0.1 localhost\n::1 localhost\n")
        }
    }

    private fun launchManagedProcess(
        tag: String,
        nativeDir: File,
        prootTmpDir: File,
        devViewDir: File,
        fallbackMarker: File,
        rootfsDir: File,
        hostDataDir: File,
        workDirInProot: String,
        innerEnv: Map<String, String>,
        innerArgs: List<String>,
        setter: (Process?) -> Unit,
        onLine: (String) -> Unit,
    ) {
        supervisorPool.execute {
            var restarts = 0
            while (desiredRunning.get() && restarts < 6) {
                val useTawcroot = !forceProotFallback && TawcrootHelper.isSupported(nativeDir)
                val attemptStartMs = System.currentTimeMillis()
                try {
                    if (useTawcroot) {
                        TawcrootHelper.prepareMounts(rootfsDir, devViewDir)
                    } else {
                        synchronized(fallbackLock) {
                            TawcrootHelper.untangleLinksIfNeeded(rootfsDir) { msg ->
                                RuntimeBridgeState.appendLog("tawcroot", msg)
                            }
                        }
                    }

                    val pb = if (useTawcroot) {
                        RuntimeBridgeState.appendLog(tag, "Starting tawcroot process (attempt ${restarts + 1})")
                        TawcrootHelper.buildProcessBuilder(
                            nativeDir = nativeDir,
                            rootfsDir = rootfsDir,
                            devViewDir = devViewDir,
                            hostDataDir = hostDataDir,
                            tmpDir = prootTmpDir,
                            workDirInProot = workDirInProot,
                            innerEnv = innerEnv,
                            innerArgs = innerArgs,
                        )
                    } else {
                        RuntimeBridgeState.appendLog(tag, "Starting PRoot process (attempt ${restarts + 1})")
                        val cmd = ArrayList<String>().apply {
                            add(File(nativeDir, "libproot.so").absolutePath)
                            add("--link2symlink")
                            add("-0")
                            add("-r")
                            add(rootfsDir.absolutePath)
                            add("-b")
                            add("/dev")
                            add("-b")
                            add("/proc")
                            add("-b")
                            add("/sys")
                            add("-b")
                            add("${hostDataDir.absolutePath}:/root/cangjie-data")
                            add("-w")
                            add(workDirInProot)
                            add("/usr/bin/env")
                            add("-i")
                            innerEnv.forEach { (k, v) -> add("$k=$v") }
                            addAll(innerArgs)
                        }
                        ProcessBuilder(cmd).redirectErrorStream(true).apply {
                            environment().apply {
                                put("LD_LIBRARY_PATH", nativeDir.absolutePath)
                                put("PROOT_LOADER", File(nativeDir, "libproot_loader.so").absolutePath)
                                put("PROOT_LOADER_32", File(nativeDir, "libproot_loader32.so").absolutePath)
                                put("PROOT_TMP_DIR", prootTmpDir.absolutePath)
                            }
                        }
                    }

                    val proc = pb.start()
                    setter(proc)
                    BufferedReader(InputStreamReader(proc.inputStream)).use { reader ->
                        var line: String? = reader.readLine()
                        while (line != null) {
                            RuntimeBridgeState.appendLog(tag, line)
                            onLine(line)
                            line = reader.readLine()
                        }
                    }
                    val exitCode = proc.waitFor()
                    setter(null)
                    RuntimeBridgeState.appendLog(tag, "Exited with code $exitCode")
                    if (tag == "plotpilot") RuntimeBridgeState.plotpilotReady = false
                    if (tag == "dsh") RuntimeBridgeState.dshReady = false

                    val elapsedMs = System.currentTimeMillis() - attemptStartMs
                    if (useTawcroot && desiredRunning.get() && exitCode != 0 && elapsedMs < 25_000L) {
                        synchronized(fallbackLock) {
                            if (!forceProotFallback) {
                                forceProotFallback = true
                                runCatching { fallbackMarker.writeText("early_exit_${tag}_$exitCode") }
                                RuntimeBridgeState.launchMode = "proot"
                                RuntimeBridgeState.appendLog(
                                    "tawcroot",
                                    "Early exit under libtawcroot.so ($tag=$exitCode); falling back to PRoot",
                                )
                                stopChildren()
                                TawcrootHelper.untangleLinksIfNeeded(rootfsDir) { msg ->
                                    RuntimeBridgeState.appendLog("tawcroot", msg)
                                }
                            }
                        }
                    }
                } catch (e: Throwable) {
                    RuntimeBridgeState.appendLog(tag, "Exception: ${e.message}")
                    if (!desiredRunning.get()) break
                    if (useTawcroot) {
                        synchronized(fallbackLock) {
                            if (!forceProotFallback) {
                                forceProotFallback = true
                                runCatching { fallbackMarker.writeText("exception_${tag}_${e.message}") }
                                RuntimeBridgeState.launchMode = "proot"
                                stopChildren()
                                TawcrootHelper.untangleLinksIfNeeded(rootfsDir) { msg ->
                                    RuntimeBridgeState.appendLog("tawcroot", msg)
                                }
                            }
                        }
                    }
                }

                restarts++
                if (desiredRunning.get() && restarts < 6) {
                    Thread.sleep(2000)
                }
            }
        }
    }

    private fun monitorReadinessLoop() {
        var polls = 0
        while (desiredRunning.get() && polls < 180) {
            if (!RuntimeBridgeState.plotpilotReady) {
                RuntimeBridgeState.plotpilotReady = httpReachable("${RuntimeBridgeState.PLOTPILOT_URL}/api/v1/llm-control/kv-cache")
            }
            if (!RuntimeBridgeState.dshReady && RuntimeBridgeState.dshToken != null) {
                RuntimeBridgeState.dshReady = httpReachable("${RuntimeBridgeState.DSH_URL}/")
            }
            val pp = RuntimeBridgeState.plotpilotReady
            val dsh = RuntimeBridgeState.dshReady && RuntimeBridgeState.dshToken != null
            if (pp && dsh) {
                RuntimeBridgeState.phase = "ready"
                RuntimeBridgeState.progress = 1.0
                RuntimeBridgeState.message = "双核已就绪 · PlotPilot (:8005) & dsh (:3080)"
                updateNotification("双核运行中 · PlotPilot + dsh")
                return
            }
            RuntimeBridgeState.message = when {
                pp && !dsh -> "PlotPilot 已就绪，正在等待 dsh 启动…"
                !pp && dsh -> "dsh 已就绪，正在等待 PlotPilot 启动…"
                else -> "正在启动 PlotPilot (:8005) 与 dsh (:3080)…"
            }
            Thread.sleep(500)
            polls++
        }
        if (desiredRunning.get() && RuntimeBridgeState.phase != "ready") {
            RuntimeBridgeState.phase = "error"
            RuntimeBridgeState.lastError = "等待本地服务就绪超时，请查看运行时日志"
            RuntimeBridgeState.message = RuntimeBridgeState.lastError!!
            updateNotification(RuntimeBridgeState.message)
        }
    }

    private fun httpReachable(urlStr: String): Boolean {
        return runCatching {
            val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                instanceFollowRedirects = false
                connectTimeout = 600
                readTimeout = 600
                requestMethod = "GET"
            }
            try {
                conn.responseCode in 200..404
            } finally {
                conn.disconnect()
            }
        }.getOrDefault(false)
    }

    private fun stopChildren() {
        runCatching { plotpilotProc?.destroyForcibly() }
        runCatching { dshProc?.destroyForcibly() }
        plotpilotProc = null
        dshProc = null
    }
}
