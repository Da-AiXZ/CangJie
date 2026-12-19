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
import android.os.PowerManager
import android.system.Os
import android.util.Log
import java.io.BufferedReader
import java.io.File
import java.io.FileWriter
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.regex.Pattern

data class RuntimeSnapshot(
    val phase: String = "idle", // idle | extracting | starting | ready | error
    val message: String = "待启动本地双核引擎",
    val progress: Double = 0.0,
    val plotpilotReady: Boolean = false,
    val dshReady: Boolean = false,
    val dshToken: String? = null,
    val launchMode: String = "tawcroot",
    val lastError: String? = null,
)

object RuntimeBridgeState {
    private const val MAX_LOGS = 400
    private const val MAX_LOG_FILE_BYTES = 256L * 1024L
    private const val LOGCAT_TAG = "CangjieRuntime"
    private val logs = ArrayDeque<String>(MAX_LOGS)
    private val LOG_TOKEN_REGEX = Regex("""([?&]token=)[^&#\s'"]+""")
    private val timeFmt = SimpleDateFormat("MM-dd HH:mm:ss", Locale.US)

    @Volatile
    private var logFile: File? = null

    @Volatile
    private var current = RuntimeSnapshot()

    const val PLOTPILOT_URL = "http://127.0.0.1:8005"
    const val DSH_URL = "http://127.0.0.1:3080"

    @Synchronized
    fun configureLogFile(file: File) {
        logFile = file
        runCatching { file.parentFile?.mkdirs() }
        if (logs.isEmpty() && file.isFile) {
            runCatching {
                file.readLines().takeLast(MAX_LOGS).forEach { line ->
                    val redacted = LOG_TOKEN_REGEX.replace(line, "$1<redacted>")
                    if (logs.size >= MAX_LOGS) logs.removeFirst()
                    logs.addLast(redacted)
                }
            }
        }
    }

    @Synchronized
    fun update(transform: (RuntimeSnapshot) -> RuntimeSnapshot): RuntimeSnapshot {
        current = transform(current)
        return current
    }

    fun snapshot(): RuntimeSnapshot = current

    val phase: String get() = current.phase
    val message: String get() = current.message
    val progress: Double get() = current.progress
    val plotpilotReady: Boolean get() = current.plotpilotReady
    val dshReady: Boolean get() = current.dshReady
    val dshToken: String? get() = current.dshToken
    val launchMode: String get() = current.launchMode
    val lastError: String? get() = current.lastError

    @Synchronized
    fun appendLog(tag: String, line: String) {
        if (logs.size >= MAX_LOGS) {
            logs.removeFirst()
        }
        val redacted = LOG_TOKEN_REGEX.replace(line, "$1<redacted>")
        val entry = "[$tag] $redacted"
        logs.addLast(entry)
        runCatching { Log.i(LOGCAT_TAG, entry) }
        val file = logFile
        if (file != null) {
            runCatching {
                if (file.isFile && file.length() > MAX_LOG_FILE_BYTES) {
                    val prev = File(file.parentFile, "${file.name}.prev")
                    runCatching { prev.delete() }
                    file.renameTo(prev)
                }
                val ts = timeFmt.format(Date())
                FileWriter(file, true).use { fw ->
                    fw.write("$ts $entry\n")
                }
            }
        }
    }

    @Synchronized
    fun clearLogs() {
        logs.clear()
    }

    @Synchronized
    fun snapshotLogs(): List<String> = logs.toList()

    fun snapshotMap(): Map<String, Any?> {
        val s = current
        return mapOf(
            "phase" to s.phase,
            "ready" to (s.plotpilotReady && s.dshReady && s.dshToken != null),
            "plotpilotReady" to s.plotpilotReady,
            "dshReady" to s.dshReady,
            "plotpilotUrl" to PLOTPILOT_URL,
            "dshUrl" to DSH_URL,
            "dshToken" to s.dshToken,
            "launchMode" to s.launchMode,
            "progress" to s.progress,
            "message" to s.message,
            "lastError" to s.lastError,
        )
    }
}

class ProotRuntimeService : Service() {
    companion object {
        private const val CHANNEL_ID = "cangjie_proot_runtime"
        private const val NOTIF_ID = 4101
        private const val RUNTIME_VERSION = "0.3.16-arm64-tawc1"
        private const val MAX_RESTARTS = 6
        private val ANSI_REGEX = Regex("""\u001B\[[0-9;]*[A-Za-z]""")
        private val TOKEN_REGEX = Pattern.compile(
            """http://(?:127\.0\.0\.1|localhost):3080/[^\s'"]*[?&]token=([^&#\s\u001b'"]+)""",
        )
        const val ACTION_START = "com.cangjie.novel.START_RUNTIME"
        const val ACTION_RESTART = "com.cangjie.novel.RESTART_RUNTIME"
        const val ACTION_STOP = "com.cangjie.novel.STOP_RUNTIME"
    }

    private val desiredRunning = AtomicBoolean(false)
    private val runtimeGeneration = AtomicLong(0L)
    private val supervisorPool = Executors.newFixedThreadPool(6)
    private val lifecycleLock = Any()
    private val fallbackLock = Any()

    @Volatile private var forceProotFallback: Boolean = false
    private var plotpilotProc: Process? = null
    private var dshProc: Process? = null
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        RuntimeBridgeState.configureLogFile(File(filesDir, "cangjie-data/runtime.log"))
        ensureChannel()
    }

    private fun acquireWakeLock() {
        synchronized(lifecycleLock) {
            runCatching {
                val wl = wakeLock ?: (getSystemService(Context.POWER_SERVICE) as PowerManager)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "cangjie:runtime")
                    .apply { setReferenceCounted(false) }
                    .also { wakeLock = it }
                if (!wl.isHeld) {
                    wl.acquire(4L * 60L * 60L * 1000L) // bounded 4h safety cap
                }
            }
        }
    }

    private fun releaseWakeLock() {
        synchronized(lifecycleLock) {
            runCatching {
                wakeLock?.let { wl ->
                    if (wl.isHeld) wl.release()
                }
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                runtimeGeneration.incrementAndGet()
                desiredRunning.set(false)
                RuntimeBridgeState.update {
                    it.copy(
                        phase = "idle",
                        progress = 0.0,
                        plotpilotReady = false,
                        dshReady = false,
                        dshToken = null,
                        message = "本地双核已停止",
                    )
                }
                if (!supervisorPool.isShutdown) {
                    runCatching {
                        supervisorPool.execute { stopChildrenAndWait() }
                    }
                } else {
                    stopChildrenAndWait()
                }
                releaseWakeLock()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_RESTART -> {
                promoteForeground("正在重启本地双核引擎…")
                val gen = runtimeGeneration.incrementAndGet()
                desiredRunning.set(false)
                RuntimeBridgeState.update {
                    it.copy(
                        phase = "starting",
                        progress = 0.05,
                        plotpilotReady = false,
                        dshReady = false,
                        dshToken = null,
                        lastError = null,
                        message = "正在重启本地双核引擎…",
                    )
                }
                supervisorPool.execute {
                    stopChildrenAndWait()
                    if (runtimeGeneration.get() != gen) return@execute
                    desiredRunning.set(true)
                    bootSequence(gen = gen, forceCheck = true)
                }
                return START_NOT_STICKY
            }
            null -> {
                if (!desiredRunning.get()) {
                    stopSelf(startId)
                }
                return START_NOT_STICKY
            }
            else -> {
                promoteForeground("正在准备仓颉本地运行环境…")
                val shouldStart = synchronized(lifecycleLock) {
                    val curPhase = RuntimeBridgeState.phase
                    if (!desiredRunning.get() || curPhase == "error" || curPhase == "idle") {
                        desiredRunning.set(false)
                        true
                    } else {
                        false
                    }
                }
                if (shouldStart) {
                    val gen = runtimeGeneration.incrementAndGet()
                    RuntimeBridgeState.update {
                        it.copy(
                            lastError = null,
                            plotpilotReady = false,
                            dshReady = false,
                            dshToken = null,
                        )
                    }
                    supervisorPool.execute {
                        stopChildrenAndWait()
                        if (runtimeGeneration.get() != gen) return@execute
                        desiredRunning.set(true)
                        bootSequence(gen = gen, forceCheck = false)
                    }
                }
                return START_NOT_STICKY
            }
        }
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        runtimeGeneration.incrementAndGet()
        desiredRunning.set(false)
        RuntimeBridgeState.appendLog("service", "Foreground service timeout reached (fgsType=$fgsType); stopping cleanly")
        RuntimeBridgeState.update {
            it.copy(
                phase = "idle",
                plotpilotReady = false,
                dshReady = false,
                dshToken = null,
                message = "后台运行时间到达系统限制，已安全暂停",
            )
        }
        stopChildrenAndWait()
        releaseWakeLock()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf(startId)
    }

    override fun onDestroy() {
        runtimeGeneration.incrementAndGet()
        desiredRunning.set(false)
        stopChildrenAndWait()
        releaseWakeLock()
        supervisorPool.shutdownNow()
        RuntimeBridgeState.update {
            it.copy(
                phase = "idle",
                plotpilotReady = false,
                dshReady = false,
                dshToken = null,
            )
        }
        super.onDestroy()
    }

    private fun isGenerationActive(gen: Long): Boolean =
        desiredRunning.get() && runtimeGeneration.get() == gen

    private fun promoteForeground(text: String) {
        val notification = buildNotification(text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIF_ID, notification)
        }
    }

    private fun updateNotification(text: String) {
        runCatching {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.notify(NOTIF_ID, buildNotification(text))
        }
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
            ?: Intent(this, MainActivity::class.java)
        val pi = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val restartPi = PendingIntent.getService(
            this,
            1,
            Intent(this, ProotRuntimeService::class.java).apply { action = ACTION_RESTART },
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val stopPi = PendingIntent.getService(
            this,
            2,
            Intent(this, ProotRuntimeService::class.java).apply { action = ACTION_STOP },
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("仓颉 · 本地 AI 双核引擎")
            .setContentText(contentText)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentIntent(pi)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "重启", restartPi).build())
            .addAction(Notification.Action.Builder(null, "停止", stopPi).build())
            .build()
    }

    private fun bootSequence(gen: Long, forceCheck: Boolean) {
        try {
            if (!isGenerationActive(gen)) return
            acquireWakeLock()
            val nativeDir = File(applicationInfo.nativeLibraryDir)
            val prootBin = File(nativeDir, "libproot.so")
            val prootLoader = File(nativeDir, "libproot_loader.so")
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
            filesDir.listFiles()?.forEach { f ->
                if (f.isFile && f.name.startsWith("tawcroot_fallback_") && f.name != fallbackMarker.name) {
                    runCatching { f.delete() }
                }
            }
            ppDataDir.mkdirs()
            dshHomeDir.mkdirs()
            workspacesDir.mkdirs()
            v8CacheDir.mkdirs()
            prootTmpDir.mkdirs()

            val stampFile = File(rootfsDir, ".cangjie_runtime_version")
            val currentStamp = runCatching { if (stampFile.isFile) stampFile.readText().trim() else "" }.getOrDefault("")
            val needExtract = forceCheck || currentStamp != RUNTIME_VERSION
            if (needExtract) {
                val minFreeBytes = 1024L * 1024L * 1024L // 1 GB safety buffer before wiping existing rootfs
                val freeBytes = filesDir.usableSpace
                if (freeBytes in 1 until minFreeBytes) {
                    val freeMb = freeBytes / (1024L * 1024L)
                    throw IllegalStateException("手机可用存储不足（剩余 ${freeMb} MB，至少需要 1024 MB 才能安全解压运行时）")
                }
                RuntimeBridgeState.update {
                    it.copy(
                        phase = "extracting",
                        progress = 0.1,
                        message = "首次解压 Ubuntu ARM64 与 Python 环境…",
                    )
                }
                updateNotification(RuntimeBridgeState.message)
                RuntimeBridgeState.appendLog("boot", "Extracting rootfs into ${rootfsDir.absolutePath}")
                if (rootfsDir.exists() && !rootfsDir.deleteRecursively()) {
                    throw IllegalStateException("Failed to clean existing rootfs directory: ${rootfsDir.absolutePath}")
                }
                rootfsDir.mkdirs()
                TarGzExtractor.extractAssetTarGz(
                    assets,
                    "runtime/cangjie-rootfs-arm64.cjbin",
                    rootfsDir,
                    isCancelled = { !isGenerationActive(gen) },
                ) { msg ->
                    RuntimeBridgeState.update { it.copy(message = msg) }
                }

                if (!isGenerationActive(gen)) return
                RuntimeBridgeState.update {
                    it.copy(
                        progress = 0.55,
                        message = "正在部署 PlotPilot 与 dsh 内核…",
                    )
                }
                updateNotification(RuntimeBridgeState.message)
                RuntimeBridgeState.appendLog("boot", "Extracting backends into ${rootfsDir.absolutePath}")
                TarGzExtractor.extractAssetTarGz(
                    assets,
                    "runtime/cangjie-backends.cjbin",
                    rootfsDir,
                    isCancelled = { !isGenerationActive(gen) },
                ) { msg ->
                    RuntimeBridgeState.update { it.copy(message = msg) }
                }
                stampFile.writeText(RUNTIME_VERSION)
                RuntimeBridgeState.appendLog("boot", "Runtime version $RUNTIME_VERSION extracted")
            }

            if (!isGenerationActive(gen)) return
            prepareRootfsMounts(rootfsDir)

            synchronized(fallbackLock) {
                forceProotFallback = !TawcrootHelper.isSupported(nativeDir) || fallbackMarker.exists()
                val mode = if (forceProotFallback) "proot" else "tawcroot"
                RuntimeBridgeState.update { it.copy(launchMode = mode) }
                if (forceProotFallback) {
                    TawcrootHelper.untangleLinksIfNeeded(rootfsDir) { msg ->
                        RuntimeBridgeState.appendLog("tawcroot", msg)
                    }
                } else {
                    TawcrootHelper.prepareMounts(rootfsDir, devViewDir)
                }
            }
            RuntimeBridgeState.appendLog("boot", "Launch mode selected: ${RuntimeBridgeState.launchMode}")

            RuntimeBridgeState.update {
                it.copy(
                    phase = "starting",
                    progress = 0.8,
                    message = "正在启动 PlotPilot (:8005) 与 dsh (:3080)…",
                )
            }
            updateNotification(RuntimeBridgeState.message)

            launchManagedProcess(
                gen = gen,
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
                setter = { p -> synchronized(lifecycleLock) { plotpilotProc = p } },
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
                gen = gen,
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
                setter = { p -> synchronized(lifecycleLock) { dshProc = p } },
                onLine = { line ->
                    val cleaned = ANSI_REGEX.replace(line, "")
                    val matcher = TOKEN_REGEX.matcher(cleaned)
                    if (matcher.find() && isGenerationActive(gen)) {
                        val tok = matcher.group(1)
                        RuntimeBridgeState.update { it.copy(dshToken = tok) }
                    }
                },
            )

            monitorReadinessLoop(gen)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        } catch (t: Throwable) {
            if (!isGenerationActive(gen)) return
            desiredRunning.set(false)
            stopChildrenAndWait()
            releaseWakeLock()
            val msg = t.message ?: t.toString()
            RuntimeBridgeState.update {
                it.copy(
                    phase = "error",
                    lastError = msg,
                    message = "启动失败：$msg",
                )
            }
            RuntimeBridgeState.appendLog("boot-err", msg)
            updateNotification("启动失败：$msg")
        }
    }

    private fun prepareRootfsMounts(rootfsDir: File) {
        listOf("dev", "proc", "sys", "tmp", "root/cangjie-data", "etc").forEach { sub ->
            File(rootfsDir, sub).mkdirs()
        }
        runCatching { Os.chmod(File(rootfsDir, "tmp").absolutePath, 0x3FF) } // 01777 sticky bit
        val resolv = File(rootfsDir, "etc/resolv.conf")
        runCatching { resolv.delete() }
        resolv.writeText("nameserver 223.5.5.5\nnameserver 119.29.29.29\nnameserver 8.8.8.8\n")
        val hosts = File(rootfsDir, "etc/hosts")
        val hostsText = runCatching { if (hosts.isFile) hosts.readText() else "" }.getOrDefault("")
        if (!hostsText.contains("localhost")) {
            runCatching { hosts.delete() }
            hosts.writeText("127.0.0.1 localhost\n::1 localhost\n")
        }
    }

    private fun launchManagedProcess(
        gen: Long,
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
        if (supervisorPool.isShutdown || !isGenerationActive(gen)) return
        supervisorPool.execute {
            var restarts = 0
            while (isGenerationActive(gen) && restarts < MAX_RESTARTS) {
                val attemptStartMs = System.currentTimeMillis()
                var usedTawcroot = false
                var proc: Process? = null
                try {
                    val startedPair = synchronized(fallbackLock) {
                        if (!isGenerationActive(gen)) return@execute
                        val useTawcroot = !forceProotFallback && TawcrootHelper.isSupported(nativeDir)
                        usedTawcroot = useTawcroot
                        if (useTawcroot) {
                            TawcrootHelper.prepareMounts(rootfsDir, devViewDir)
                        } else {
                            TawcrootHelper.untangleLinksIfNeeded(rootfsDir) { msg ->
                                RuntimeBridgeState.appendLog("tawcroot", msg)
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
                            val rootfsCanon = rootfsDir.canonicalPath
                            val hostDataCanon = hostDataDir.canonicalPath
                            val tmpCanon = prootTmpDir.canonicalPath
                            val cmd = ArrayList<String>().apply {
                                add(File(nativeDir, "libproot.so").absolutePath)
                                add("--link2symlink")
                                add("-0")
                                add("-r")
                                add(rootfsCanon)
                                add("-b")
                                add("/dev")
                                add("-b")
                                add("/proc")
                                add("-b")
                                add("/sys")
                                add("-b")
                                add("$hostDataCanon:/root/cangjie-data")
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
                                    put("PROOT_TMP_DIR", tmpCanon)
                                }
                            }
                        }

                        val p = pb.start()
                        setter(p)
                        p to useTawcroot
                    }
                    proc = startedPair.first
                    usedTawcroot = startedPair.second
                    runCatching { proc.outputStream.close() }

                    BufferedReader(InputStreamReader(proc.inputStream)).use { reader ->
                        var line: String? = reader.readLine()
                        while (line != null && isGenerationActive(gen)) {
                            RuntimeBridgeState.appendLog(tag, line)
                            onLine(line)
                            line = reader.readLine()
                        }
                    }
                    val exitCode = proc.waitFor()
                    setter(null)
                    RuntimeBridgeState.appendLog(tag, "Exited with code $exitCode")
                    if (isGenerationActive(gen)) {
                        RuntimeBridgeState.update { s ->
                            when (tag) {
                                "plotpilot" -> s.copy(plotpilotReady = false)
                                "dsh" -> s.copy(dshReady = false, dshToken = null)
                                else -> s
                            }
                        }
                    }

                    val elapsedMs = System.currentTimeMillis() - attemptStartMs
                    if (usedTawcroot && isGenerationActive(gen) && exitCode != 0 && elapsedMs < 25_000L) {
                        synchronized(fallbackLock) {
                            if (!forceProotFallback && isGenerationActive(gen)) {
                                forceProotFallback = true
                                runCatching { fallbackMarker.writeText("early_exit_${tag}_$exitCode") }
                                RuntimeBridgeState.update {
                                    it.copy(
                                        launchMode = "proot",
                                        plotpilotReady = false,
                                        dshReady = false,
                                        dshToken = null,
                                    )
                                }
                                RuntimeBridgeState.appendLog(
                                    "tawcroot",
                                    "Early exit under libtawcroot.so ($tag=$exitCode); falling back to PRoot",
                                )
                                stopChildrenAndWait()
                                TawcrootHelper.untangleLinksIfNeeded(rootfsDir) { msg ->
                                    RuntimeBridgeState.appendLog("tawcroot", msg)
                                }
                            }
                        }
                    }
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    break
                } catch (e: Throwable) {
                    RuntimeBridgeState.appendLog(tag, "Exception: ${e.message}")
                    if (!isGenerationActive(gen)) break
                    if (usedTawcroot) {
                        synchronized(fallbackLock) {
                            if (!forceProotFallback && isGenerationActive(gen)) {
                                forceProotFallback = true
                                runCatching { fallbackMarker.writeText("exception_${tag}_${e.message}") }
                                RuntimeBridgeState.update {
                                    it.copy(
                                        launchMode = "proot",
                                        plotpilotReady = false,
                                        dshReady = false,
                                        dshToken = null,
                                    )
                                }
                                stopChildrenAndWait()
                                TawcrootHelper.untangleLinksIfNeeded(rootfsDir) { msg ->
                                    RuntimeBridgeState.appendLog("tawcroot", msg)
                                }
                            }
                        }
                    }
                } finally {
                    proc?.let { p ->
                        runCatching { p.outputStream.close() }
                        runCatching { p.inputStream.close() }
                        runCatching { p.errorStream.close() }
                        if (p.isAlive) {
                            runCatching { p.destroyForcibly() }
                            runCatching { p.waitFor(2, TimeUnit.SECONDS) }
                        }
                        setter(null)
                    }
                }

                if (System.currentTimeMillis() - attemptStartMs >= 60_000L) {
                    restarts = 0
                }
                restarts++
                if (isGenerationActive(gen) && restarts < MAX_RESTARTS) {
                    val backoffMs = minOf(30_000L, 2_000L * (1L shl minOf(restarts - 1, 4)))
                    RuntimeBridgeState.appendLog(tag, "Restarting in ${backoffMs / 1000}s (attempt ${restarts + 1}/$MAX_RESTARTS)")
                    try {
                        Thread.sleep(backoffMs)
                    } catch (_: InterruptedException) {
                        Thread.currentThread().interrupt()
                        break
                    }
                }
            }
            if (isGenerationActive(gen) && restarts >= MAX_RESTARTS) {
                val msg = "$tag 多次启动失败，已达到重试上限，请查看运行时日志"
                RuntimeBridgeState.update {
                    it.copy(phase = "error", lastError = msg, message = msg)
                }
                if (!RuntimeBridgeState.plotpilotReady && !RuntimeBridgeState.dshReady) {
                    releaseWakeLock()
                }
                updateNotification(msg)
            }
        }
    }

    private fun monitorReadinessLoop(gen: Long) {
        var polls = 0
        while (isGenerationActive(gen) && polls < 180) {
            if (!RuntimeBridgeState.plotpilotReady) {
                val ppOk = httpReachable("${RuntimeBridgeState.PLOTPILOT_URL}/api/v1/llm-control/kv-cache")
                if (ppOk && isGenerationActive(gen)) {
                    RuntimeBridgeState.update { it.copy(plotpilotReady = true) }
                }
            }
            if (!RuntimeBridgeState.dshReady && RuntimeBridgeState.dshToken != null) {
                val dshOk = httpReachable("${RuntimeBridgeState.DSH_URL}/", acceptAuthChallenge = true)
                if (dshOk && isGenerationActive(gen)) {
                    RuntimeBridgeState.update { it.copy(dshReady = true) }
                }
            }
            val s = RuntimeBridgeState.snapshot()
            if (s.plotpilotReady && s.dshReady && s.dshToken != null) {
                RuntimeBridgeState.update {
                    it.copy(
                        phase = "ready",
                        progress = 1.0,
                        message = "双核已就绪 · PlotPilot (:8005) & dsh (:3080)",
                    )
                }
                updateNotification("双核运行中 · PlotPilot + dsh")
                return
            }
            val msg = when {
                s.plotpilotReady && !s.dshReady -> "PlotPilot 已就绪，正在等待 dsh 启动…"
                !s.plotpilotReady && s.dshReady -> "dsh 已就绪，正在等待 PlotPilot 启动…"
                else -> "正在启动 PlotPilot (:8005) 与 dsh (:3080)…"
            }
            RuntimeBridgeState.update { it.copy(message = msg) }
            Thread.sleep(500)
            polls++
        }
        if (isGenerationActive(gen) && RuntimeBridgeState.phase != "ready") {
            val msg = "等待本地服务就绪超时，请查看运行时日志"
            RuntimeBridgeState.update {
                it.copy(phase = "error", lastError = msg, message = msg)
            }
            updateNotification(msg)
        }
    }

    private fun httpReachable(urlStr: String, acceptAuthChallenge: Boolean = false): Boolean {
        return runCatching {
            val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                instanceFollowRedirects = false
                connectTimeout = 600
                readTimeout = 600
                requestMethod = "GET"
            }
            try {
                val code = conn.responseCode
                runCatching { conn.inputStream.close() }
                runCatching { conn.errorStream?.close() }
                code in 200..299 || (acceptAuthChallenge && (code == 401 || code == 403))
            } finally {
                conn.disconnect()
            }
        }.getOrDefault(false)
    }

    private fun stopChildrenAndWait() {
        val procs = synchronized(lifecycleLock) {
            val list = listOfNotNull(plotpilotProc, dshProc)
            plotpilotProc = null
            dshProc = null
            list
        }
        for (p in procs) {
            runCatching { p.destroy() }
        }
        for (p in procs) {
            val exited = runCatching { p.waitFor(800, TimeUnit.MILLISECONDS) }.getOrDefault(false)
            if (!exited && p.isAlive) {
                runCatching { p.destroyForcibly() }
                runCatching { p.waitFor(2, TimeUnit.SECONDS) }
            }
        }
    }
}
