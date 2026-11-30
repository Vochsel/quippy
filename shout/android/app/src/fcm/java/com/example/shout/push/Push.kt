package com.example.shout.push

import android.content.Context
import android.util.Log
import com.example.shout.ShoutApp
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlin.coroutines.resume

/** Firebase Cloud Messaging: compiled only when app/google-services.json exists. */
object Push {
    const val available = true

    fun register(context: Context, onToken: (String) -> Unit) {
        FirebaseMessaging.getInstance().isAutoInitEnabled = true
        FirebaseMessaging.getInstance().token
            .addOnSuccessListener { token -> if (!token.isNullOrBlank()) onToken(token) }
            .addOnFailureListener { e -> Log.w("Push", "FCM token failed: ${e.message}") }
    }

    /** The current FCM token, if Firebase has one. */
    suspend fun currentToken(): String? = kotlinx.coroutines.suspendCancellableCoroutine { cont ->
        FirebaseMessaging.getInstance().token
            .addOnSuccessListener { if (cont.isActive) cont.resume(it) }
            .addOnFailureListener { if (cont.isActive) cont.resume(null) }
    }

    /** Notifications off: drop the token so the server's pushes go nowhere. */
    fun unregister() {
        FirebaseMessaging.getInstance().isAutoInitEnabled = false
        FirebaseMessaging.getInstance().deleteToken()
    }
}

class ShoutMessagingService : FirebaseMessagingService() {

    override fun onNewToken(token: String) {
        val c = (application as ShoutApp).container
        c.scope.launch {
            val s = c.session.awaitLoaded()
            if (s.signedIn && s.notifications) runCatching { c.api.registerDevice(token) }
        }
    }

    /** Called for every message while we're in the foreground (and for data-only ones always). */
    override fun onMessageReceived(message: RemoteMessage) {
        val c = (application as ShoutApp).container
        val gid = message.data["gid"]
        val sid = message.data["sid"]
        c.refreshSignal.tryEmit(Unit)
        c.scope.launch {
            val s = c.session.session.first { it != null }!!
            if (!s.notifications) return@launch
            if (sid != null && (sid in s.mutedSpaces || c.activeSpace.value == sid)) return@launch
            val title = message.notification?.title ?: message.data["title"] ?: "Shout"
            val body = message.notification?.body ?: message.data["body"] ?: return@launch
            Notifications.show(this@ShoutMessagingService, title, body, gid, sid)
        }
    }
}
