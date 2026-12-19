package com.cangjie.novel.cangjie_app

import android.content.res.AssetManager
import android.system.Os
import android.system.OsConstants
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.nio.charset.StandardCharsets
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.Path
import java.util.zip.GZIPInputStream

/**
 * Pure-Kotlin streaming .tar.gz extractor supporting PAX (`x`) and GNU (`L`/`K`)
 * long names/symlinks, Unix file permissions, path-traversal/symlink-escape checks,
 * and relative symlink conversion for hardlinks outside PRoot.
 */
object TarGzExtractor {
    private const val BLOCK_SIZE = 512
    private const val MAX_METADATA_BYTES = 8 * 1024 * 1024L

    fun extractAssetTarGz(
        assets: AssetManager,
        assetPath: String,
        targetDir: File,
        isCancelled: (() -> Boolean)? = null,
        onProgress: ((String) -> Unit)? = null,
    ) {
        targetDir.mkdirs()
        assets.open(assetPath).use { raw ->
            GZIPInputStream(BufferedInputStream(raw, 64 * 1024), 64 * 1024).use { gz ->
                extractTarStream(gz, targetDir, isCancelled, onProgress)
            }
        }
    }

    private fun extractTarStream(
        input: InputStream,
        targetDir: File,
        isCancelled: (() -> Boolean)?,
        onProgress: ((String) -> Unit)?,
    ) {
        val rootPath = targetDir.canonicalFile.toPath().normalize()
        val header = ByteArray(BLOCK_SIZE)
        var paxPath: String? = null
        var paxLink: String? = null
        var paxSize: Long? = null
        var gnuLongName: String? = null
        var gnuLongLink: String? = null
        var count = 0

        val deferredSymlinks = ArrayList<Pair<File, String>>()

        while (true) {
            if (isCancelled?.invoke() == true || Thread.currentThread().isInterrupted) {
                throw InterruptedException("Extraction cancelled")
            }
            if (!readFully(input, header, BLOCK_SIZE)) break
            if (isAllZero(header)) {
                readFully(input, header, BLOCK_SIZE)
                break
            }

            val typeFlag = header[156].toInt().toChar()
            val rawName = readTarString(header, 0, 100)
            val rawPrefix = readTarString(header, 345, 155)
            val defaultName = if (rawPrefix.isNotEmpty()) "$rawPrefix/$rawName" else rawName
            val rawLink = readTarString(header, 157, 100)
            val mode = parseOctal(header, 100, 8).toInt()
            val size = paxSize ?: parseOctal(header, 124, 12)
            if (size < 0L) {
                throw IllegalArgumentException("Invalid negative tar entry size: $size")
            }

            if (typeFlag == 'x' || typeFlag == 'g') {
                if (size > MAX_METADATA_BYTES) {
                    throw IllegalArgumentException("PAX metadata too large: $size")
                }
                val paxBytes = readExactBytes(input, size)
                skipPadding(input, size)
                val parsed = parsePaxRecords(paxBytes)
                if (typeFlag == 'x') {
                    paxPath = parsed["path"]
                    paxLink = parsed["linkpath"]
                    paxSize = parsed["size"]?.toLongOrNull()?.takeIf { it >= 0L }
                }
                continue
            }
            if (typeFlag == 'L') {
                if (size > MAX_METADATA_BYTES) {
                    throw IllegalArgumentException("GNU longname too large: $size")
                }
                gnuLongName = readExactBytes(input, size).toString(StandardCharsets.UTF_8).trimEnd('\u0000')
                skipPadding(input, size)
                continue
            }
            if (typeFlag == 'K') {
                if (size > MAX_METADATA_BYTES) {
                    throw IllegalArgumentException("GNU longlink too large: $size")
                }
                gnuLongLink = readExactBytes(input, size).toString(StandardCharsets.UTF_8).trimEnd('\u0000')
                skipPadding(input, size)
                continue
            }

            val entryName = stripLeadingDotSlash(paxPath ?: gnuLongName ?: defaultName)
            val entryLink = paxLink ?: gnuLongLink ?: rawLink
            paxPath = null
            paxLink = null
            paxSize = null
            gnuLongName = null
            gnuLongLink = null

            if (entryName.isEmpty() || entryName == ".") {
                skipExact(input, size)
                skipPadding(input, size)
                continue
            }

            val outPath = rootPath.resolve(entryName).normalize()
            if (!outPath.startsWith(rootPath) || outPath == rootPath || hasSymlinkParent(rootPath, outPath)) {
                skipExact(input, size)
                skipPadding(input, size)
                continue
            }
            val outFile = outPath.toFile()

            when (typeFlag) {
                '5' -> {
                    outFile.mkdirs()
                    skipExact(input, size)
                    skipPadding(input, size)
                }
                '2' -> {
                    outFile.parentFile?.mkdirs()
                    if (!hasSymlinkParent(rootPath, outPath)) {
                        if (outFile.exists() || isSymlink(outFile)) outFile.delete()
                        Os.symlink(entryLink, outFile.absolutePath)
                    }
                    skipExact(input, size)
                    skipPadding(input, size)
                }
                '1' -> {
                    // Convert hardlinks into relative symlinks within rootPath so SELinux allows them.
                    outFile.parentFile?.mkdirs()
                    val cleanTarget = stripLeadingDotSlash(entryLink)
                    val targetPath = rootPath.resolve(cleanTarget).normalize()
                    if (targetPath.startsWith(rootPath) && targetPath != rootPath && outPath.parent != null) {
                        val relTarget = outPath.parent.relativize(targetPath).toString()
                        deferredSymlinks.add(outFile to relTarget)
                    }
                    skipExact(input, size)
                    skipPadding(input, size)
                }
                '0', '\u0000' -> {
                    outFile.parentFile?.mkdirs()
                    if (outFile.exists() || isSymlink(outFile)) outFile.delete()
                    FileOutputStream(outFile).use { fos ->
                        copyExact(input, fos, size)
                    }
                    skipPadding(input, size)
                    val safeMode = if (mode != 0) (mode and 0b111111111) else 0x1A4
                    runCatching { Os.chmod(outFile.absolutePath, safeMode) }
                }
                else -> {
                    // Skip unsupported special entries (FIFOs, device nodes, GNU sparse, etc.).
                    skipExact(input, size)
                    skipPadding(input, size)
                }
            }

            count++
            if (onProgress != null && count % 1500 == 0) {
                onProgress("已解压 $count 个运行时文件…")
            }
        }

        for ((linkFile, relTarget) in deferredSymlinks) {
            if (hasSymlinkParent(rootPath, linkFile.toPath().normalize())) continue
            if (linkFile.exists() || isSymlink(linkFile)) linkFile.delete()
            runCatching { Os.symlink(relTarget, linkFile.absolutePath) }
        }
    }

    private fun stripLeadingDotSlash(raw: String): String {
        var s = raw
        while (s.startsWith("./")) {
            s = s.substring(2)
        }
        return s.trimStart('/')
    }

    private fun hasSymlinkParent(rootPath: Path, outPath: Path): Boolean {
        val parent = outPath.parent ?: return false
        if (!parent.startsWith(rootPath)) return true
        val rel = rootPath.relativize(parent)
        var cur = rootPath
        for (part in rel) {
            cur = cur.resolve(part)
            if (Files.exists(cur, LinkOption.NOFOLLOW_LINKS) && Files.isSymbolicLink(cur)) {
                return true
            }
        }
        return false
    }

    private fun isSymlink(file: File): Boolean =
        runCatching { OsConstants.S_ISLNK(Os.lstat(file.absolutePath).st_mode) }.getOrDefault(false)

    private fun parsePaxRecords(data: ByteArray): Map<String, String> {
        val result = HashMap<String, String>()
        var pos = 0
        while (pos < data.size) {
            var sp = -1
            for (i in pos until data.size) {
                if (data[i] == ' '.code.toByte()) {
                    sp = i
                    break
                }
            }
            if (sp <= pos) break
            val lenStr = String(data, pos, sp - pos, StandardCharsets.US_ASCII)
            val recLen = lenStr.toIntOrNull() ?: break
            val headerBytes = (sp - pos) + 1
            if (recLen <= headerBytes || pos + recLen > data.size) break
            val recEnd = pos + recLen
            var valEnd = recEnd
            if (valEnd > sp + 1 && data[valEnd - 1] == '\n'.code.toByte()) {
                valEnd--
            }
            val body = String(data, sp + 1, valEnd - (sp + 1), StandardCharsets.UTF_8)
            val eq = body.indexOf('=')
            if (eq > 0) {
                result[body.substring(0, eq)] = body.substring(eq + 1)
            }
            pos = recEnd
        }
        return result
    }

    private fun readTarString(buf: ByteArray, off: Int, len: Int): String {
        var end = off
        val max = (off + len).coerceAtMost(buf.size)
        while (end < max && buf[end].toInt() != 0) end++
        return String(buf, off, end - off, StandardCharsets.UTF_8)
    }

    private fun parseOctal(buf: ByteArray, off: Int, len: Int): Long {
        var value = 0L
        var sawDigit = false
        val max = (off + len).coerceAtMost(buf.size)
        for (i in off until max) {
            val b = buf[i].toInt() and 0xFF
            if (b == 0 || b == ' '.code) {
                if (sawDigit) break
                continue
            }
            if (b in '0'.code..'7'.code) {
                sawDigit = true
                value = (value shl 3) or (b - '0'.code).toLong()
            } else {
                break
            }
        }
        return value
    }

    private fun isAllZero(buf: ByteArray): Boolean = buf.all { it.toInt() == 0 }

    private fun readFully(input: InputStream, buf: ByteArray, len: Int): Boolean {
        var total = 0
        while (total < len) {
            val n = input.read(buf, total, len - total)
            if (n < 0) {
                return if (total == 0) false else throw EOFException("Unexpected EOF in tar header")
            }
            total += n
        }
        return true
    }

    private fun readExactBytes(input: InputStream, size: Long): ByteArray {
        val baos = ByteArrayOutputStream(size.toInt().coerceAtLeast(0))
        copyExact(input, baos, size)
        return baos.toByteArray()
    }

    private fun copyExact(input: InputStream, out: java.io.OutputStream, size: Long) {
        val buf = ByteArray(16 * 1024)
        var remaining = size
        while (remaining > 0) {
            val toRead = minOf(buf.size.toLong(), remaining).toInt()
            val n = input.read(buf, 0, toRead)
            if (n < 0) throw EOFException("Unexpected EOF reading tar entry")
            out.write(buf, 0, n)
            remaining -= n
        }
    }

    private fun skipExact(input: InputStream, size: Long) {
        var remaining = size
        while (remaining > 0) {
            val skipped = input.skip(remaining)
            if (skipped <= 0) {
                if (input.read() < 0) break
                remaining -= 1
            } else {
                remaining -= skipped
            }
        }
    }

    private fun skipPadding(input: InputStream, size: Long) {
        val mod = (size % BLOCK_SIZE).toInt()
        if (mod != 0) skipExact(input, (BLOCK_SIZE - mod).toLong())
    }
}
