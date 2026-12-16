package com.cangjie.novel.cangjie_app

import android.content.res.AssetManager
import android.system.Os
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.nio.charset.StandardCharsets
import java.util.zip.GZIPInputStream

/**
 * Pure-Kotlin streaming .tar.gz extractor supporting PAX (`x`/`g`) and GNU (`L`/`K`)
 * long names/symlinks, Unix file permissions, and symlink creation outside PRoot.
 */
object TarGzExtractor {
    private const val BLOCK_SIZE = 512

    fun extractAssetTarGz(
        assets: AssetManager,
        assetPath: String,
        targetDir: File,
        onProgress: ((String) -> Unit)? = null,
    ) {
        targetDir.mkdirs()
        assets.open(assetPath).use { raw ->
            GZIPInputStream(BufferedInputStream(raw, 64 * 1024), 64 * 1024).use { gz ->
                extractTarStream(gz, targetDir, onProgress)
            }
        }
    }

    private fun extractTarStream(
        input: InputStream,
        targetDir: File,
        onProgress: ((String) -> Unit)?,
    ) {
        val header = ByteArray(BLOCK_SIZE)
        var paxPath: String? = null
        var paxLink: String? = null
        var paxSize: Long? = null
        var gnuLongName: String? = null
        var gnuLongLink: String? = null
        var count = 0

        val deferredSymlinks = ArrayList<Pair<File, String>>()

        while (true) {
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

            if (typeFlag == 'x' || typeFlag == 'g') {
                val paxBytes = readExactBytes(input, size)
                skipPadding(input, size)
                val parsed = parsePaxRecords(paxBytes)
                if (typeFlag == 'x') {
                    paxPath = parsed["path"]
                    paxLink = parsed["linkpath"]
                    paxSize = parsed["size"]?.toLongOrNull()
                }
                continue
            }
            if (typeFlag == 'L') {
                gnuLongName = readExactBytes(input, size).toString(StandardCharsets.UTF_8).trimEnd('\u0000')
                skipPadding(input, size)
                continue
            }
            if (typeFlag == 'K') {
                gnuLongLink = readExactBytes(input, size).toString(StandardCharsets.UTF_8).trimEnd('\u0000')
                skipPadding(input, size)
                continue
            }

            val entryName = (paxPath ?: gnuLongName ?: defaultName).trimStart('/').removePrefix("./")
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

            val rootPath = targetDir.toPath().toAbsolutePath().normalize()
            val outPath = rootPath.resolve(entryName).normalize()
            if (!outPath.startsWith(rootPath)) {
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
                    if (outFile.exists() || isSymlink(outFile)) outFile.delete()
                    Os.symlink(entryLink, outFile.absolutePath)
                    skipExact(input, size)
                    skipPadding(input, size)
                }
                '1' -> {
                    // Fallback: convert any hardlink into relative symlink so SELinux allows it.
                    outFile.parentFile?.mkdirs()
                    val cleanTarget = entryLink.trimStart('/').removePrefix("./")
                    deferredSymlinks.add(outFile to File(targetDir, cleanTarget).absolutePath)
                    skipExact(input, size)
                    skipPadding(input, size)
                }
                else -> {
                    outFile.parentFile?.mkdirs()
                    if (outFile.exists() || isSymlink(outFile)) outFile.delete()
                    FileOutputStream(outFile).use { fos ->
                        copyExact(input, fos, size)
                    }
                    skipPadding(input, size)
                    val safeMode = if (mode != 0) (mode and 0b111111111) else 0x1A4
                    runCatching { Os.chmod(outFile.absolutePath, safeMode) }
                }
            }

            count++
            if (onProgress != null && count % 1500 == 0) {
                onProgress("已解压 $count 个运行时文件…")
            }
        }

        for ((linkFile, targetAbs) in deferredSymlinks) {
            if (linkFile.exists() || isSymlink(linkFile)) linkFile.delete()
            runCatching { Os.symlink(targetAbs, linkFile.absolutePath) }
        }
    }

    private fun isSymlink(file: File): Boolean =
        runCatching { Os.lstat(file.absolutePath); true }.getOrDefault(false)

    private fun parsePaxRecords(data: ByteArray): Map<String, String> {
        val result = HashMap<String, String>()
        val text = data.toString(StandardCharsets.UTF_8)
        var pos = 0
        while (pos < text.length) {
            val sp = text.indexOf(' ', pos)
            if (sp <= pos) break
            val recLen = text.substring(pos, sp).toIntOrNull() ?: break
            val recEnd = (pos + recLen).coerceAtMost(text.length)
            val body = text.substring(sp + 1, recEnd).trimEnd('\n')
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
        val max = (off + len).coerceAtMost(buf.size)
        for (i in off until max) {
            val b = buf[i].toInt() and 0xFF
            if (b == 0 || b == ' '.code) continue
            if (b in '0'.code..'7'.code) {
                value = (value shl 3) or (b - '0'.code).toLong()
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
