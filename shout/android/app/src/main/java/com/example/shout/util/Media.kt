package com.example.shout.util

import android.content.Context
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.OpenableColumns
import com.example.shout.data.Media
import com.example.shout.data.ShoutApi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.RequestBody
import okio.BufferedSink
import okio.source

/** Picks → bytes → `POST /api/media?group=` → a [Media] ready to attach to a message or an action param. */
object MediaUpload {

    suspend fun upload(
        context: Context, api: ShoutApi, gid: String, uri: Uri,
        onProgress: (Float) -> Unit = {},
    ): Media = withContext(Dispatchers.IO) {
        val cr = context.contentResolver
        val mime = cr.getType(uri) ?: guessMime(uri)
        val size = querySize(context, uri)
        if (size > 100L * 1024 * 1024) throw com.example.shout.data.ShoutException("That file is over 100 MB.")
        val body = UriRequestBody(context, uri, mime.toMediaTypeOrNull(), size, onProgress)
        val r = api.uploadMedia(gid, body)
        val isVideo = r.type == "video" || mime.startsWith("video/")
        var width: Int? = null
        var height: Int? = null
        var duration: Long? = null
        runCatching {
            if (isVideo) {
                val mmr = MediaMetadataRetriever()
                try {
                    mmr.setDataSource(context, uri)
                    val w = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()
                    val h = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()
                    val rot = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
                    if (rot == 90 || rot == 270) { width = h; height = w } else { width = w; height = h }
                    duration = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
                } finally {
                    mmr.release()
                }
            } else {
                val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                cr.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, opts) }
                if (opts.outWidth > 0) { width = opts.outWidth; height = opts.outHeight }
            }
        }
        Media(
            url = r.url,
            type = if (isVideo) "video" else "image",
            mime = r.mime.ifBlank { mime },
            size = if (r.size > 0) r.size else size,
            width = width, height = height, durationMs = duration,
        )
    }

    private fun guessMime(uri: Uri): String {
        val p = uri.toString().lowercase()
        return when {
            p.endsWith(".mp4") -> "video/mp4"
            p.endsWith(".mov") -> "video/quicktime"
            p.endsWith(".webm") -> "video/webm"
            p.endsWith(".png") -> "image/png"
            p.endsWith(".gif") -> "image/gif"
            p.endsWith(".webp") -> "image/webp"
            else -> "image/jpeg"
        }
    }

    fun querySize(context: Context, uri: Uri): Long {
        runCatching {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { c ->
                if (c.moveToFirst() && !c.isNull(0)) return c.getLong(0)
            }
        }
        runCatching {
            context.contentResolver.openAssetFileDescriptor(uri, "r")?.use { if (it.length > 0) return it.length }
        }
        return -1L
    }

    /** Streams the picked file instead of holding up to 100 MB in memory. */
    private class UriRequestBody(
        private val context: Context,
        private val uri: Uri,
        private val type: MediaType?,
        private val length: Long,
        private val onProgress: (Float) -> Unit,
    ) : RequestBody() {
        override fun contentType() = type
        override fun contentLength() = length
        override fun writeTo(sink: BufferedSink) {
            val input = context.contentResolver.openInputStream(uri) ?: throw java.io.IOException("Can't open file")
            input.source().use { src ->
                var total = 0L
                val buf = okio.Buffer()
                while (true) {
                    val n = src.read(buf, 64 * 1024)
                    if (n == -1L) break
                    sink.write(buf, n)
                    total += n
                    if (length > 0) onProgress((total.toFloat() / length).coerceIn(0f, 1f))
                }
            }
        }
    }
}
