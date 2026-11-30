package com.example.shout.push

import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.IBinder

/**
 * Built without app/google-services.json: no push. Local notifications still work.
 * See README.md → "Push notifications (optional)".
 */
object Push {
    const val available = false

    fun register(context: Context, onToken: (String) -> Unit) = Unit

    suspend fun currentToken(): String? = null

    fun unregister() = Unit
}

/** Placeholder so the manifest entry resolves; disabled via manifest placeholder in this build. */
class ShoutMessagingService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null
}
