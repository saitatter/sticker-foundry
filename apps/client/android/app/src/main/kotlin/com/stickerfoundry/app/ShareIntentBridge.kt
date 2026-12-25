package com.stickerfoundry.app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/** Receives images, videos, and .wastickers archives shared into the Android app. */
class ShareIntentBridge(private val activity: Activity) {
    private val executor = Executors.newSingleThreadExecutor()
    private val pending = mutableListOf<Map<String, Any>>()
    private val permitted = ConcurrentHashMap<String, File>()
    private var channel: MethodChannel? = null
    private val directory get() = File(activity.cacheDir, "shared")

    fun attach(methodChannel: MethodChannel) {
        channel = methodChannel
    }

    fun handles(method: String) =
        method in setOf("consumeSharedItems", "readSharedItem", "releaseSharedItem", "clearSharedItems")

    /** Removes files that an earlier run of the app never used. */
    fun removeStale() = executor.execute {
        val oldest = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
        directory.listFiles()?.filter { it.lastModified() < oldest }?.forEach { it.delete() }
    }

    fun onIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action ?: return
        val uris = when (action) {
            Intent.ACTION_SEND -> listOfNotNull(streamExtra(intent))
            Intent.ACTION_SEND_MULTIPLE -> streamExtraList(intent)
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            else -> emptyList()
        }.take(30)
        if (uris.isEmpty()) return
        val fallbackMime = intent.type ?: "application/octet-stream"
        executor.execute {
            directory.mkdirs()
            val staged = mutableListOf<Map<String, Any>>()
            for (uri in uris) {
                val id = UUID.randomUUID().toString()
                val file = File(directory, id)
                try {
                    val mime = activity.contentResolver.getType(uri) ?: fallbackMime
                    val name = resolveName(uri, mime)
                    val lower = name.lowercase()
                    val isWastickers = lower.endsWith(".wastickers")
                    val isVideo = mime.startsWith("video/") || lower.endsWith(".mp4") || lower.endsWith(".mov") || lower.endsWith(".webm")
                    val isImage = mime.startsWith("image/") || lower.endsWith(".png") || lower.endsWith(".jpg") || lower.endsWith(".jpeg") || lower.endsWith(".webp") || lower.endsWith(".gif")
                    require(isWastickers || isVideo || isImage) { "Unsupported file type" }
                    val maxBytes = if (isVideo || isWastickers) 20L * 1024 * 1024 else 10L * 1024 * 1024
                    var written = 0L
                    activity.contentResolver.openInputStream(uri)?.use { input ->
                        file.outputStream().use { output ->
                            val buf = ByteArray(8192)
                            while (true) {
                                val count = input.read(buf)
                                if (count < 0) break
                                written += count
                                require(written <= maxBytes) { "Shared file exceeds size limit" }
                                output.write(buf, 0, count)
                            }
                        }
                    }
                    require(written > 0) { "Shared file is empty" }
                    permitted[id] = file
                    staged.add(mapOf("id" to id, "name" to name, "mimeType" to mime, "size" to written))
                } catch (_: Exception) {
                    // Keep the valid items and tell the user how many were skipped.
                    file.delete()
                    staged.add(mapOf("skipped" to true))
                }
            }
            if (staged.isNotEmpty()) {
                synchronized(pending) { pending.addAll(staged) }
                activity.runOnUiThread { channel?.invokeMethod("sharedItemsAvailable", null) }
            }
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "consumeSharedItems" -> {
                val items = synchronized(pending) {
                    val copy = pending.toList()
                    pending.clear()
                    copy
                }
                result.success(items)
            }
            "readSharedItem" -> executor.execute {
                try {
                    val id = call.argument<String>("id") ?: error("Missing shared item")
                    val file = permitted[id] ?: error("Shared item is no longer available")
                    val bytes = file.readBytes()
                    activity.runOnUiThread { result.success(bytes) }
                } catch (e: Exception) {
                    activity.runOnUiThread { result.error("SHARE", e.message, null) }
                }
            }
            "releaseSharedItem" -> executor.execute {
                call.argument<String>("id")?.let { permitted.remove(it)?.delete() }
                activity.runOnUiThread { result.success(null) }
            }
            "clearSharedItems" -> executor.execute {
                synchronized(pending) { pending.clear() }
                for (file in permitted.values) file.delete()
                permitted.clear()
                activity.runOnUiThread { result.success(null) }
            }
        }
    }

    private fun resolveName(uri: Uri, mime: String): String {
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val found = cursor.getString(0)
                if (!found.isNullOrBlank()) return found
            }
        }
        val segment = uri.lastPathSegment?.substringAfterLast('/')
        if (!segment.isNullOrBlank() && segment.contains('.')) return segment
        val ext = when {
            mime == "image/webp" -> "webp"
            mime == "image/gif" -> "gif"
            mime == "image/jpeg" -> "jpg"
            mime.startsWith("video/") -> "mp4"
            else -> "png"
        }
        return "shared.$ext"
    }

    @Suppress("DEPRECATION")
    private fun streamExtra(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun streamExtraList(intent: Intent): List<Uri> =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java) ?: emptyList()
        else intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM) ?: emptyList()
}
