package com.example.shout

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.example.shout.push.Notifications
import com.example.shout.ui.ShoutRoot

class MainActivity : ComponentActivity() {

    private val container get() = (application as ShoutApp).container

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (savedInstanceState == null) handleIntent(intent)
        setContent { ShoutRoot(container) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        container.hub.nudgeAll()
    }

    private fun handleIntent(intent: Intent?) {
        parseDeepLink(intent)?.let { container.deepLink.value = it }
    }

    companion object {
        /** Notification extras (`gid`/`sid`), `shout://join/<CODE>`, `shout://space/<gid>/<sid>`, `https://host/j/<CODE>`. */
        fun parseDeepLink(intent: Intent?): DeepLink? {
            intent ?: return null
            val gid = intent.getStringExtra(Notifications.EXTRA_GID)
            if (!gid.isNullOrBlank()) {
                return DeepLink.OpenSpace(gid, intent.getStringExtra(Notifications.EXTRA_SID)?.takeIf { it.isNotBlank() })
            }
            val data: Uri = intent.data ?: return null
            val segs = data.pathSegments.orEmpty()
            return when (data.scheme?.lowercase()) {
                "shout" -> when (data.host?.lowercase()) {
                    "join" -> segs.firstOrNull()?.let { DeepLink.Join(cleanCode(it)) }
                    "space" -> if (segs.isNotEmpty()) DeepLink.OpenSpace(segs[0], segs.getOrNull(1)) else null
                    else -> null
                }
                "http", "https" -> {
                    val i = segs.indexOf("j")
                    if (i >= 0 && i + 1 < segs.size) DeepLink.Join(cleanCode(segs[i + 1])) else null
                }
                else -> null
            }
        }

        fun cleanCode(raw: String) = raw.uppercase().filter { it.isLetterOrDigit() }.take(6)
    }
}
