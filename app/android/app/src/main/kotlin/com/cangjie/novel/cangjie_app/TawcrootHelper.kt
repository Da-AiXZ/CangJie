package com.cangjie.novel.cangjie_app

import android.os.Build
import android.system.Os
import java.io.DataInputStream
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.file.FileAlreadyExistsException
import java.nio.file.FileVisitResult
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.NoSuchFileException
import java.nio.file.NotLinkException
import java.nio.file.Path
import java.nio.file.SimpleFileVisitor
import java.nio.file.StandardCopyOption
import java.nio.file.attribute.BasicFileAttributes
import java.security.SecureRandom

/**
 * Helper for running the guest Linux rootfs under `libtawcroot.so` (seccomp + SIGSYS
 * path translation, no `ptrace`) with safe hard-link untangling if switching back to `libproot.so`.
 */
object TawcrootHelper {
    const val LIBRARY = "libtawcroot.so"
    private const val LINK_PREFIX = "tawcroot:link:"
    private const val TEMP_PREFIX = ".cangjie-tawc-"
    private val TOKEN_REGEX = Regex("[0-9]+(-[0-9]+)?")
    private val TEMP_REGEX = Regex("""\.cangjie-tawc-[0-9a-f]{16}\.tmp""")
    private val MOUNT_POINTS = setOf("system", "apex", "sdcard", "storage", "dev", "proc", "sys", "root")
    private val DEV_NODES = listOf("null", "zero", "full", "urandom", "tty", "ptmx", "pts")

    fun isSupported(nativeDir: File): Boolean {
        return Build.VERSION.SDK_INT >= 29 && File(nativeDir, LIBRARY).isFile
    }

    fun storeDirOf(rootfsDir: File): File {
        return File(rootfsDir.canonicalFile.parentFile, "tawcroot")
    }

    fun hasPendingLinks(rootfsDir: File): Boolean {
        return try {
            val store = storeDirOf(rootfsDir).toPath()
            val linkDir = store.resolve("link")
            Files.exists(store.resolve("intent"), LinkOption.NOFOLLOW_LINKS) ||
                (Files.isDirectory(linkDir, LinkOption.NOFOLLOW_LINKS) &&
                    Files.newDirectoryStream(linkDir).use { it.iterator().hasNext() })
        } catch (_: Throwable) {
            false
        }
    }

    /** Prepares bind target directories and the lightweight `/dev` symlink view for tawcroot. */
    @Synchronized
    fun prepareMounts(rootfsDir: File, devViewDir: File) {
        val emptyDir = File(rootfsDir, "var/lib/cangjie/empty")
        val shmDir = File(rootfsDir, "var/lib/cangjie/shm")
        listOf(
            emptyDir,
            shmDir,
            File(rootfsDir, "root"),
        ).forEach { it.mkdirs() }
        runCatching { Os.chmod(shmDir.absolutePath, 0x3FF) } // 01777 sticky world-writable

        val devViewPath = devViewDir.toPath()
        if (Files.isSymbolicLink(devViewPath) || (devViewDir.exists() && !devViewDir.isDirectory)) {
            Files.deleteIfExists(devViewPath)
        }
        devViewDir.mkdirs()

        val links = linkedMapOf<String, String>().apply {
            DEV_NODES.filter { File("/dev", it).exists() }.forEach { put(it, "/dev/$it") }
            put("random", "/dev/urandom")
            put("fd", "/proc/self/fd")
            put("stdin", "/proc/self/fd/0")
            put("stdout", "/proc/self/fd/1")
            put("stderr", "/proc/self/fd/2")
        }
        for ((name, target) in links) {
            val linkPath = File(devViewDir, name).toPath()
            val expected = File(target).toPath()
            val existing = runCatching {
                if (Files.isSymbolicLink(linkPath)) Files.readSymbolicLink(linkPath) else null
            }.getOrNull()
            if (existing == expected) continue
            Files.deleteIfExists(linkPath)
            Files.createSymbolicLink(linkPath, expected)
        }
    }

    /** Builds the `libtawcroot.so` command array (emulating `-w` inside the guest via `/bin/sh -c`). */
    fun buildProcessBuilder(
        nativeDir: File,
        rootfsDir: File,
        devViewDir: File,
        hostDataDir: File,
        tmpDir: File,
        workDirInProot: String,
        innerEnv: Map<String, String>,
        innerArgs: List<String>,
    ): ProcessBuilder {
        val rootfsPath = rootfsDir.canonicalPath
        val devViewPath = devViewDir.canonicalPath
        val hostDataPath = hostDataDir.canonicalPath
        val tmpPath = tmpDir.canonicalPath
        val cmd = ArrayList<String>().apply {
            add(File(nativeDir, LIBRARY).absolutePath)
            add("-s")
            add("-r")
            add(rootfsPath)
            add("-b")
            add("$devViewPath:/dev")
            add("-b")
            add("/proc:/proc")
            add("-b")
            add("/sys:/sys")
            add("-b")
            add("$rootfsPath/var/lib/cangjie/empty:/sys/fs/selinux")
            add("-b")
            add("$rootfsPath/var/lib/cangjie/shm:/dev/shm")
            add("-b")
            add("/system:/system")
            if (File("/apex").exists()) {
                add("-b")
                add("/apex:/apex")
            }
            add("-b")
            add("$hostDataPath:/root/cangjie-data")
            add("--")
            add("/usr/bin/env")
            add("-i")
            innerEnv.forEach { (k, v) -> add("$k=$v") }
            add("/bin/sh")
            add("-c")
            add("cd \"\$1\" && shift && exec \"\$@\"")
            add("_")
            add(workDirInProot)
            addAll(innerArgs)
        }
        val pb = ProcessBuilder(cmd)
            .directory(File(rootfsPath, "root"))
            .redirectErrorStream(true)
        val env = pb.environment()
        val keys = env.keys.toList()
        for (key in keys) {
            if (key.startsWith("PROOT_") || key == "LD_LIBRARY_PATH") {
                env.remove(key)
            }
        }
        env["TMPDIR"] = tmpPath
        return pb
    }

    /**
     * Converts any `tawcroot:link:<token>` symlinks left inside [rootfsDir] back into real files
     * before starting `libproot.so`, since PRoot cannot follow tawcroot's out-of-tree link store.
     */
    @Synchronized
    fun untangleLinksIfNeeded(rootfsDir: File, onLog: (String) -> Unit) {
        if (!hasPendingLinks(rootfsDir)) return
        val root = rootfsDir.canonicalFile.toPath()
        val store = storeDirOf(rootfsDir).toPath()
        val objects = store.resolve("link")
        var incomplete = !recoverNewIntent(root, store, objects)

        val toMaterialize = ArrayList<Pair<Path, Path>>()
        Files.walkFileTree(root, object : SimpleFileVisitor<Path>() {
            override fun visitFileFailed(file: Path, exc: IOException): FileVisitResult {
                if (file.parent != root || file.fileName.toString() !in MOUNT_POINTS) {
                    incomplete = true
                }
                return FileVisitResult.CONTINUE
            }

            override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
                if (attrs.isSymbolicLink) {
                    val target = runCatching { Files.readSymbolicLink(file).toString() }.getOrNull() ?: ""
                    if (target.startsWith(LINK_PREFIX)) {
                        val token = target.removePrefix(LINK_PREFIX)
                        val obj = objects.resolve(token)
                        if (TOKEN_REGEX.matches(token) && Files.exists(obj, LinkOption.NOFOLLOW_LINKS)) {
                            toMaterialize += file to obj
                        } else {
                            incomplete = true
                        }
                    }
                } else if (attrs.isRegularFile && TEMP_REGEX.matches(file.fileName.toString())) {
                    runCatching { Files.deleteIfExists(file) }
                }
                return FileVisitResult.CONTINUE
            }
        })

        val random = SecureRandom()
        var converted = 0
        for ((name, obj) in toMaterialize.sortedBy { it.first }) {
            val temp = name.resolveSibling("$TEMP_PREFIX%016x.tmp".format(random.nextLong()))
            try {
                if (Files.isSymbolicLink(obj)) {
                    Files.createSymbolicLink(temp, Files.readSymbolicLink(obj))
                } else {
                    Files.copy(obj, temp, StandardCopyOption.COPY_ATTRIBUTES, LinkOption.NOFOLLOW_LINKS)
                }
                Files.move(temp, name, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
                converted++
            } catch (t: Throwable) {
                runCatching { Files.deleteIfExists(temp) }
                incomplete = true
                onLog("Failed to untangle $name: ${t.message}")
            }
        }

        if (!incomplete) {
            runCatching { deleteTree(store) }
        }
        onLog("Untangled $converted tawcroot link(s) (incomplete=$incomplete)")
    }

    private fun recoverNewIntent(root: Path, store: Path, objects: Path): Boolean {
        val intentPath = store.resolve("intent")
        if (!Files.exists(intentPath, LinkOption.NOFOLLOW_LINKS)) return true
        val triple = try {
            Files.newInputStream(intentPath).use { input ->
                DataInputStream(input).use { stream ->
                    val header = ByteBuffer.allocate(32).order(ByteOrder.LITTLE_ENDIAN)
                    stream.readFully(header.array())
                    if (header.getInt(0) != 0x494c5754 || header.getInt(4) != 3) return false
                    val tokenSize = header.getInt(16)
                    val sourceSize = header.getInt(20)
                    val destinationSize = header.getInt(24)
                    if (tokenSize !in 1..31 || sourceSize !in 0..4095 || destinationSize !in 0..4095) return false
                    fun readText(n: Int) = ByteArray(n).also { stream.readFully(it) }.toString(Charsets.UTF_8)
                    val token = readText(tokenSize)
                    if (!TOKEN_REGEX.matches(token)) return false
                    Triple(token, readText(sourceSize), readText(destinationSize))
                }
            }
        } catch (_: Throwable) {
            return false
        }
        val (token, source, destination) = triple
        val objExists = try {
            Files.readAttributes(objects.resolve(token), BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
            true
        } catch (_: NoSuchFileException) {
            false
        }
        var ok = true
        val work = store.resolve("work")
        val staged = listOf(work.resolve("$token.dst") to destination, work.resolve("$token.src") to source)
        if (objExists) {
            for ((entry, recorded) in staged) {
                if (!matchesToken(entry, token)) continue
                val dest = recoveryPath(root, recorded)
                if (dest == null) {
                    ok = false
                    continue
                }
                try {
                    Files.move(entry, dest)
                } catch (_: FileAlreadyExistsException) {
                } catch (_: NoSuchFileException) {
                } catch (_: IOException) {
                    ok = false
                }
            }
        } else {
            for ((entry, _) in staged) {
                if (matchesToken(entry, token)) runCatching { Files.deleteIfExists(entry) }
            }
            recoveryPath(root, destination)?.let {
                if (matchesToken(it, token)) runCatching { Files.deleteIfExists(it) }
            }
        }
        return ok
    }

    private fun recoveryPath(root: Path, recorded: String): Path? {
        if (recorded.isEmpty()) return null
        val np = root.fileSystem.getPath(recorded).normalize()
        val fileName = np.fileName ?: return null
        val fileNameStr = fileName.toString()
        if (!np.isAbsolute || !np.startsWith(root) || np == root || fileNameStr == "." || fileNameStr == "..") {
            return null
        }
        val parent = try {
            np.parent?.toRealPath() ?: return null
        } catch (_: IOException) {
            return null
        }
        if (!parent.startsWith(root)) return null
        val candidate = parent.resolve(fileName).normalize()
        return if (candidate.startsWith(root) && candidate != root) candidate else null
    }

    private fun matchesToken(path: Path, token: String): Boolean {
        return try {
            Files.readSymbolicLink(path).toString() == LINK_PREFIX + token
        } catch (_: IOException) {
            false
        }
    }

    private fun deleteTree(dir: Path) {
        if (!Files.exists(dir, LinkOption.NOFOLLOW_LINKS)) return
        Files.walkFileTree(dir, object : SimpleFileVisitor<Path>() {
            override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
                Files.deleteIfExists(file)
                return FileVisitResult.CONTINUE
            }

            override fun postVisitDirectory(d: Path, exc: IOException?): FileVisitResult {
                if (exc != null) throw exc
                Files.deleteIfExists(d)
                return FileVisitResult.CONTINUE
            }
        })
    }
}
