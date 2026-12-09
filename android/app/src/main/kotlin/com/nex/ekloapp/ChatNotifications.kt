package com.nex.ekloapp

import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.app.RemoteInput
import androidx.core.graphics.drawable.IconCompat
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * Chat message notifications, Messenger style: one notification per person,
 * the last few messages stacked, and a "Reply" action that sends the answer
 * straight from the notification without opening the app.
 */
object ChatNotifications {
    const val KEY_REPLY = "chat_reply_text"
    const val ACTION_REPLY = "com.nex.ekloapp.CHAT_REPLY"
    const val EXTRA_SENDER_ID = "sender_id"
    const val EXTRA_SENDER_NAME = "sender_name"

    private data class Line(val text: String, val time: Long, val fromMe: Boolean)

    private val history = HashMap<String, MutableList<Line>>()
    private val avatars = HashMap<String, Bitmap>()
    private val names = HashMap<String, String>()
    private val io = Executors.newSingleThreadExecutor()

    fun notificationId(senderId: String): Int = 300000 + (senderId.hashCode() and 0xFFFF)

    /** A message arrived from [senderId] while the app was in the background. */
    fun onIncoming(context: Context, data: Map<String, String>) {
        val senderId = data["sender_id"] ?: return
        val name = data["sender_name"]?.takeIf { it.isNotBlank() }
            ?: names[senderId] ?: "New message"
        val text = data["notif_body"] ?: data["body"] ?: ""
        names[senderId] = name
        add(senderId, Line(text, System.currentTimeMillis(), false))

        val avatarUrl = data["sender_avatar"] ?: ""
        if (avatarUrl.startsWith("http") && avatars[senderId] == null) {
            io.execute {
                try {
                    val bmp = BitmapFactory.decodeStream(URL(avatarUrl).openStream())
                    if (bmp != null) avatars[senderId] = circle(bmp)
                } catch (_: Exception) {}
                post(context, senderId, data, alert = true)
            }
        } else {
            post(context, senderId, data, alert = true)
        }
    }

    private fun add(senderId: String, line: Line) {
        val list = history.getOrPut(senderId) { mutableListOf() }
        list.add(line)
        while (list.size > 7) list.removeAt(0)
    }

    private fun post(context: Context, senderId: String, data: Map<String, String>?, alert: Boolean,
                     note: String? = null) {
        val name = names[senderId] ?: "Goreto"
        val me = Person.Builder().setName("You").setKey("me").build()
        val them = Person.Builder()
            .setName(name)
            .setKey(senderId)
            .apply { avatars[senderId]?.let { setIcon(IconCompat.createWithBitmap(it)) } }
            .build()

        val style = NotificationCompat.MessagingStyle(me)
        for (l in history[senderId].orEmpty()) {
            style.addMessage(l.text, l.time, if (l.fromMe) me else them)
        }
        if (note != null) style.addMessage(note, System.currentTimeMillis(), null as Person?)

        // Tap → open this chat.
        val tapIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("action", "open_notification")
            putExtra("notification_type", "chat")
            putExtra("n_type", "chat")
            putExtra("n_sender_id", senderId)
            putExtra("n_sender_name", name)
            data?.get("sender_avatar")?.let { putExtra("n_sender_avatar", it) }
            data?.get("action")?.let { putExtra("n_action", it) }
        }
        val immutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
            PendingIntent.FLAG_IMMUTABLE else 0
        val id = notificationId(senderId)
        val tapPi = PendingIntent.getActivity(context, id, tapIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or immutable)

        // Reply → ChatReplyReceiver (must be MUTABLE so the typed text is added).
        val replyIntent = Intent(context, ChatReplyReceiver::class.java).apply {
            action = ACTION_REPLY
            setPackage(context.packageName)
            putExtra(EXTRA_SENDER_ID, senderId)
            putExtra(EXTRA_SENDER_NAME, name)
        }
        val mutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
            PendingIntent.FLAG_MUTABLE else 0
        val replyPi = PendingIntent.getBroadcast(context, id, replyIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or mutable)
        val remoteInput = RemoteInput.Builder(KEY_REPLY).setLabel("Reply to $name").build()
        val replyAction = NotificationCompat.Action.Builder(
            R.drawable.ic_stat_goreto, "Reply", replyPi)
            .addRemoteInput(remoteInput)
            .setAllowGeneratedReplies(true)
            .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
            .setShowsUserInterface(false)
            .build()

        val builder = NotificationCompat.Builder(context, CallFirebaseMessagingService.GENERAL_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_goreto)
            .setStyle(style)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setAutoCancel(true)
            .setContentIntent(tapPi)
            .addAction(replyAction)
            .setOnlyAlertOnce(!alert)
        avatars[senderId]?.let { builder.setLargeIcon(it) }
        if (alert) {
            builder.setSound(Uri.parse("android.resource://${context.packageName}/raw/notify"))
            builder.setVibrate(longArrayOf(0, 180, 80, 180))
        } else {
            builder.setSilent(true)
        }

        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try { nm.notify(id, builder.build()) } catch (_: Exception) {}
    }

    /** Sends [text] to [senderId] with the saved login, then updates the notification. */
    fun sendReply(context: Context, senderId: String, text: String, done: () -> Unit) {
        // Show the reply right away so the spinner on the notification stops.
        add(senderId, Line(text, System.currentTimeMillis(), true))
        post(context, senderId, null, alert = false)

        io.execute {
            var ok = false
            try {
                val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                val token = prefs.getString("flutter.app_token", null)
                    ?: prefs.getString("flutter.auth_token", null)
                val base = prefs.getString("flutter.api_base_url", null)
                    ?: "https://goreto.org/ekloadmin/api/v1/"
                if (!token.isNullOrEmpty()) {
                    ok = postJson(base, token, JSONObject().apply {
                        put("action", "send_message")
                        put("receiver_id", senderId)
                        put("type", "text")
                        put("content", text)
                    })
                    if (ok) {
                        postJson(base, token, JSONObject().apply {
                            put("action", "mark_read")
                            put("sender_id", senderId)
                        })
                    }
                }
            } catch (_: Exception) {}
            if (!ok) {
                post(context, senderId, null, alert = false, note = "Couldn't send. Tap to open the chat.")
            }
            done()
        }
    }

    private fun postJson(base: String, token: String, body: JSONObject): Boolean {
        val conn = URL("${base.trimEnd('/')}/chat.php").openConnection() as HttpURLConnection
        return try {
            conn.requestMethod = "POST"
            conn.doOutput = true
            conn.connectTimeout = 10_000
            conn.readTimeout = 10_000
            conn.setRequestProperty("Content-Type", "application/json")
            conn.setRequestProperty("Authorization", "Bearer $token")
            conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            val code = conn.responseCode
            val resp = (if (code in 200..299) conn.inputStream else conn.errorStream)
                ?.bufferedReader()?.use { it.readText() } ?: ""
            code in 200..299 && !resp.contains("\"status\":\"error\"")
        } catch (_: Exception) {
            false
        } finally {
            conn.disconnect()
        }
    }

    private fun circle(src: Bitmap): Bitmap {
        val size = minOf(src.width, src.height)
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        canvas.drawCircle(size / 2f, size / 2f, size / 2f, paint)
        paint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
        val left = (src.width - size) / 2
        val top = (src.height - size) / 2
        canvas.drawBitmap(src, Rect(left, top, left + size, top + size), Rect(0, 0, size, size), paint)
        return out
    }
}

/** Receives the text typed into a chat notification's "Reply" box. */
class ChatReplyReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ChatNotifications.ACTION_REPLY) return
        val senderId = intent.getStringExtra(ChatNotifications.EXTRA_SENDER_ID) ?: return
        val text = RemoteInput.getResultsFromIntent(intent)
            ?.getCharSequence(ChatNotifications.KEY_REPLY)?.toString()?.trim()
        if (text.isNullOrEmpty()) return
        val pending = goAsync()
        ChatNotifications.sendReply(context.applicationContext, senderId, text) {
            try { pending.finish() } catch (_: Exception) {}
        }
    }
}
