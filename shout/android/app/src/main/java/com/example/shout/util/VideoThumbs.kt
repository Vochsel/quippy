package com.example.shout.util

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.util.LruCache
import androidx.core.graphics.scale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * First-frame thumbnails for chat videos. MediaMetadataRetriever streams just enough of the
 * file over HTTP (the server supports Range) instead of downloading a whole 100 MB video.
 */
object VideoThumbs {
    private val cache = object : LruCache<String, Bitmap>(24 * 1024 * 1024) {
        override fun sizeOf(key: String, value: Bitmap) = value.byteCount
    }
    private val failed = HashSet<String>()
    private val lock = Mutex()

    fun cached(url: String): Bitmap? = cache.get(url)

    suspend fun load(url: String, headers: Map<String, String>): Bitmap? {
        cache.get(url)?.let { return it }
        if (url in failed) return null
        return lock.withLock {
            cache.get(url) ?: withContext(Dispatchers.IO) {
                val mmr = MediaMetadataRetriever()
                try {
                    mmr.setDataSource(url, headers)
                    val frame = mmr.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    val scaled = frame?.let { scaleDown(it, 640) }
                    if (scaled != null) cache.put(url, scaled) else failed.add(url)
                    scaled
                } catch (_: Exception) {
                    failed.add(url)
                    null
                } finally {
                    runCatching { mmr.release() }
                }
            }
        }
    }

    private fun scaleDown(b: Bitmap, max: Int): Bitmap {
        val longest = maxOf(b.width, b.height)
        if (longest <= max) return b
        val f = max.toFloat() / longest
        return b.scale((b.width * f).toInt(), (b.height * f).toInt())
    }
}
