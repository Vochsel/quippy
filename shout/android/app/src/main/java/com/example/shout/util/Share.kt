package com.example.shout.util

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.core.net.toUri
import android.widget.Toast

object Share {
    fun text(context: Context, text: String, title: String = "Share") {
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, text)
        }
        context.startActivity(Intent.createChooser(send, title))
    }

    fun copy(context: Context, label: String, text: String, toast: String = "Copied") {
        val cm = context.getSystemService(ClipboardManager::class.java) ?: return
        cm.setPrimaryClip(ClipData.newPlainText(label, text))
        Toast.makeText(context, toast, Toast.LENGTH_SHORT).show()
    }

    fun openBrowser(context: Context, url: String) {
        try {
            context.startActivity(Intent(Intent.ACTION_VIEW, url.toUri()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: Exception) {
            Toast.makeText(context, "No browser to open that link", Toast.LENGTH_SHORT).show()
        }
    }

    fun inviteText(groupName: String, baseUrl: String, code: String) =
        "Join $groupName on Shout: $baseUrl/j/$code (code $code)"
}
