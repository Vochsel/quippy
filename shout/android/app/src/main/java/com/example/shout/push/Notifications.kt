package com.example.shout.push

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.example.shout.MainActivity
import com.example.shout.R

object Notifications {
    const val EXTRA_GID = "gid"
    const val EXTRA_SID = "sid"

    fun channelId(context: Context) = context.getString(R.string.channel_messages_id)

    fun createChannel(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        val ch = NotificationChannel(
            channelId(context),
            context.getString(R.string.channel_messages_name),
            NotificationManager.IMPORTANCE_HIGH,
        ).apply { description = context.getString(R.string.channel_messages_desc) }
        nm.createNotificationChannel(ch)
    }

    fun canPost(context: Context): Boolean =
        Build.VERSION.SDK_INT < 33 ||
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    /** Intent that opens a space (or a group's lounge when [sid] is null). */
    fun openIntent(context: Context, gid: String?, sid: String?): Intent =
        Intent(context, MainActivity::class.java).apply {
            action = "com.example.shout.OPEN_${gid}_$sid"
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (gid != null) putExtra(EXTRA_GID, gid)
            if (sid != null) putExtra(EXTRA_SID, sid)
        }

    /** Shows a message/app notification, threaded per space. */
    fun show(context: Context, title: String, body: String, gid: String?, sid: String?) {
        if (!canPost(context)) return
        val pi = PendingIntent.getActivity(
            context, (sid ?: gid ?: "shout").hashCode(),
            openIntent(context, gid, sid),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val n = NotificationCompat.Builder(context, channelId(context))
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(ContextCompat.getColor(context, R.color.shout_orange))
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setGroup(sid ?: gid ?: "shout")
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(pi)
            .build()
        try {
            NotificationManagerCompat.from(context).notify((System.currentTimeMillis() % Int.MAX_VALUE).toInt(), n)
        } catch (_: SecurityException) {
            // Permission revoked between the check and the post.
        }
    }
}
