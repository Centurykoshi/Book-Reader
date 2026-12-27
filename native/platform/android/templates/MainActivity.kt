package com.centurykoshi.lumareader

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

/**
 * SAF bridges only a local path and never transfers book contents through a platform channel.
 * The picker grants read access solely to the user's selection. No storage permission needed.
 */
class MainActivity : FlutterActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private var channel: MethodChannel? = null
    private val area get() = File(cacheDir, "luma-imports")
    companion object {
        private const val CHANNEL = "art.luma.reader/bookPicker"
        private const val OPEN_BOOK = 43117
        private const val CHUNK = 64 * 1024
        private const val RESERVE = 16L * 1024 * 1024
        private const val DAY = 24L * 60 * 60 * 1000
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).also { c ->
            c.setMethodCallHandler { call, result ->
                when (call.method) {
                    "pick" -> {
                        if (pending != null) {
                            result.error("PICK_IN_PROGRESS", "A book picker is already open.", null)
                        } else {
                            pending = result
                            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "*/*"
                                putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/pdf", "application/epub+zip", "application/octet-stream"))
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            try {
                                @Suppress("DEPRECATION")
                                startActivityForResult(intent, OPEN_BOOK)
                            } catch (_: Exception) {
                                pending = null
                                result.error("PICK_UNAVAILABLE", "The system file picker is unavailable.", null)
                            }
                        }
                    }
                    "release" -> {
                        val path = call.argument<String>("path")
                        // No arbitrary caller path may be removed, even when canonicalization changes it.
                        val ok = try { release(path) } catch (_: IOException) { false }
                        result.success(ok)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        io.execute {
            try {
                val cutoff = System.currentTimeMillis() - DAY
                area.listFiles()?.filter { isOwnedDirectory(it) && it.lastModified() < cutoff }
                    ?.forEach { it.deleteRecursively() }
            } catch (_: Exception) { /* stale caches are also independently purgeable by Android */ }
        }
    }

    private fun isOwnedDirectory(dir: File): Boolean {
        if (!dir.name.matches(Regex("[a-f0-9-]{36}"))) return false
        val lexical = dir.absoluteFile
        return lexical == dir.canonicalFile && lexical.parentFile == area.canonicalFile && dir.isDirectory
    }
    private fun release(path: String?): Boolean {
        if (path == null) return false
        val file = File(path)
        val parent = file.parentFile ?: return false
        if (file.absoluteFile != file.canonicalFile || !isOwnedDirectory(parent)) return false
        return (!file.exists() || (file.isFile && file.delete())) && parent.delete()
    }
    private fun selectedInfo(uri: Uri): Pair<String, Long?> {
        val data = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)
            ?.use { cur ->
                if (!cur.moveToFirst()) null else
                    Pair(if (cur.isNull(0)) null else cur.getString(0),
                         if (cur.isNull(1)) null else cur.getLong(1).takeIf { it >= 0L })
            }
        val display = data?.first
        val safe = display.orEmpty().substringAfterLast('/').substringAfterLast('\\')
            .replace(Regex("[\\p{Cntrl}]"), "_").trim().trim('.').trim()
        val ext = safe.substringAfterLast('.', "").lowercase()
        val actual = when {
            ext == "pdf" || ext == "epub" -> ext
            contentResolver.getType(uri) == "application/pdf" -> "pdf"
            contentResolver.getType(uri) == "application/epub+zip" -> "epub"
            else -> throw IOException("Unsupported file type")
        }
        val stem = (if (ext == actual) safe.substringBeforeLast('.') else safe).take(48).trim().ifEmpty { "Book" }
        return Pair("$stem.$actual", data?.second)
    }
    @Deprecated("Android SAF still supports the activity result contract on FlutterActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != OPEN_BOOK) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val callback = pending ?: return
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pending = null
            callback.success(null)
            return
        }
        if (uri.scheme != "content") {
            pending = null
            callback.error("BOOK_URI_INVALID", "Choose the file through the system document picker.", null)
            return
        }
        io.execute {
            var dir: File? = null
            try {
                val (name, expected) = selectedInfo(uri)
                val owned = File(area, UUID.randomUUID().toString())
                check(owned.mkdirs()) { "Cannot create temporary import" }
                dir = owned
                // The core creates a second, permanent private file before releasing this cache.
                // Use actual available storage, not the old cloud-upload size limit.
                if (expected != null && expected > ((owned.usableSpace - RESERVE).coerceAtLeast(0L) / 2))
                    throw IOException("Not enough local space")
                val target = File(owned, name)
                val input = contentResolver.openInputStream(uri) ?: throw IOException("Unable to read")
                var copied = 0L
                var nextSpaceCheck = 0L
                input.use { src ->
                    target.outputStream().buffered(CHUNK).use { dst ->
                        val buf = ByteArray(CHUNK)
                        while (true) {
                            if (Thread.currentThread().isInterrupted) throw IOException("Cancelled")
                            val n = src.read(buf)
                            if (n < 0) break
                            if (n == 0) continue
                            if (copied >= nextSpaceCheck) {
                                if (owned.usableSpace < copied + RESERVE) throw IOException("Not enough local space")
                                nextSpaceCheck = copied + 4L * 1024 * 1024
                            }
                            dst.write(buf, 0, n)
                            copied += n
                        }
                    }
                }
                if (copied == 0L) throw IOException("Empty file")
                val resultPath = target.canonicalPath
                runOnUiThread {
                    if (pending === callback) {
                        pending = null
                        callback.success(resultPath)
                    } else {
                        owned.deleteRecursively()
                    }
                }
            } catch (_: Exception) {
                dir?.deleteRecursively()
                runOnUiThread {
                    if (pending === callback) {
                        pending = null
                        callback.error("BOOK_IMPORT_FAILED", "Couldn't read this book. Check your access and available storage.", null)
                    }
                }
            }
        }
    }
    override fun onDestroy() {
        pending?.error("PICK_CANCELLED", "The reader closed before the file selection finished.", null)
        pending = null
        channel?.setMethodCallHandler(null)
        channel = null
        io.shutdownNow()
        super.onDestroy()
    }
}
