package com.nex.ekloapp

import android.app.ActivityManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import java.net.URL
import java.util.concurrent.Executors

/**
 * Native FCM service — intercepts ALL incoming FCM messages so notifications
 * appear even when the app is fully killed (Flutter's background isolate is
 * not reliable on OEM devices).
 *
 * Routing:
 *   incoming_call  → full-screen IncomingCallActivity + ringtone
 *   nearby         → high-priority tray notification (nearby channel)
 *   anything else  → high-priority tray notification (general channel)
 *
 * When the app is in the foreground Flutter's onMessage handler shows the
 * in-app banner, so we skip the tray for non-call types to avoid duplicates.
 */
class CallFirebaseMessagingService : FirebaseMessagingService() {

    companion object {
        const val CALL_CHANNEL_ID    = "call_v1"
        const val NEARBY_CHANNEL_ID  = "nearby_v1"
        const val GENERAL_CHANNEL_ID = "general_v1"
        const val CALL_NOTIFICATION_ID    = 999999
        const val NEARBY_NOTIFICATION_ID  = 999998
        const val GENERAL_NOTIFICATION_ID = 999997
        // Calls older than this are dropped silently — the caller has long since
        // hung up and ringing the receiver now would be misleading.
        const val STALE_CALL_THRESHOLD_MS = 60_000L

        /** Call this from Application.onCreate() so channels exist before any FCM notification arrives. */
        fun createAllChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

            // Call channel
            if (nm.getNotificationChannel(CALL_CHANNEL_ID) == null) {
                val ringtoneUri = Uri.parse("android.resource://${context.packageName}/raw/ringtone")
                val audioAttr = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                NotificationChannel(CALL_CHANNEL_ID, "Incoming Calls", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Full-screen incoming call alerts"
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 500, 200, 500, 200, 500)
                    setSound(ringtoneUri, audioAttr)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }.also { nm.createNotificationChannel(it) }
            }

            // General notifications channel
            if (nm.getNotificationChannel(GENERAL_CHANNEL_ID) == null) {
                val audioAttr = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                NotificationChannel(GENERAL_CHANNEL_ID, "Notifications", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "General Goreto notifications"
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 250, 100, 250)
                    setSound(Uri.parse("android.resource://${context.packageName}/raw/notify"), audioAttr)
                    lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                }.also { nm.createNotificationChannel(it) }
            }

            // Nearby alerts channel
            if (nm.getNotificationChannel(NEARBY_CHANNEL_ID) == null) {
                val audioAttr = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                NotificationChannel(NEARBY_CHANNEL_ID, "Nearby Alerts", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Alerts when someone is nearby"
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 250, 100, 250)
                    setSound(Uri.parse("android.resource://${context.packageName}/raw/nearby"), audioAttr)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }.also { nm.createNotificationChannel(it) }
            }
        }
    }

    private val executor = Executors.newSingleThreadExecutor()

    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        val data   = remoteMessage.data
        val type   = data["type"]
        val action = data["action"]

        val isCall = (type == "incoming_call" || action == "incoming_call")
        if (isCall) {
            // Drop calls that arrived too late to be relevant. OEM battery
            // restrictions (especially Realme/Oppo/Xiaomi) can delay data-only
            // FCM delivery by minutes — showing a "ringing" UI for a call the
            // caller hung up on long ago is worse than no UI at all.
            val age = System.currentTimeMillis() - remoteMessage.sentTime
            if (remoteMessage.sentTime > 0 && age > STALE_CALL_THRESHOLD_MS) {
                return
            }

            // If the Dart engine is alive and the app is visible, let Flutter's
            // onMessage path show the in-app ringing dialog instead. Posting a
            // system call UI on top would duplicate the alert and steal taps
            // (notification Accept becomes a no-op because MainActivity is
            // already on top).
            if (isAppInForeground()) {
                return
            }

            // Promote this process to foreground so the OS doesn't kill us
            // mid-handle on aggressive battery managers, and so we can hold a
            // wake lock through the ring-out window.
            try {
                val svc = Intent(this, IncomingCallForegroundService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(svc)
                } else {
                    startService(svc)
                }
            } catch (_: Exception) {}

            // Primary path: hand the call to Android Telecom so the OS shows
            // the same native incoming-call UI WhatsApp/Messenger use. This
            // bypasses doze and most OEM kill-switches because the call is
            // treated as a first-class telephony event.
            val telecomAccepted = EkloConnectionService.addIncomingCall(this, data)
            if (telecomAccepted) {
                return
            }

            // Fallback path: classic notification + IncomingCallActivity.
            handleCallMessage(data)
            return
        }

        // Dismiss the incoming-call notification and signal IncomingCallActivity to finish.
        val isCancelled = (type == "call_cancelled" || action == "call_cancelled")
        if (isCancelled) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.cancel(CALL_NOTIFICATION_ID)
            IncomingCallForegroundService.stop(this)
            // Tear down the Telecom self-managed Connection so the OS stops
            // showing the ongoing-call indicator and considers the call done.
            try {
                EkloConnectionService.activeIncoming?.let { conn ->
                    conn.setDisconnected(
                        android.telecom.DisconnectCause(
                            android.telecom.DisconnectCause.REMOTE,
                        ),
                    )
                    conn.destroy()
                }
                EkloConnectionService.activeIncoming = null
            } catch (_: Exception) {}
            // Broadcast so IncomingCallActivity can finish itself
            val broadcast = Intent("com.nex.ekloapp.CALL_CANCELLED").apply {
                putExtra("call_id", data["call_id"] ?: "")
                setPackage(packageName)
            }
            sendBroadcast(broadcast)
            return
        }

        // Non-call: only show tray when app is not in foreground.
        // Flutter's onMessage already handles the in-app banner.
        if (!isAppInForeground()) {
            handleRegularMessage(data, type ?: "notification")
        }
    }

    // ──────────────────────────────────────────────────────────────
    // Foreground check
    // ──────────────────────────────────────────────────────────────

    private fun isAppInForeground(): Boolean {
        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val processes = am.runningAppProcesses ?: return false
        return processes.any {
            it.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND &&
                    it.processName == packageName
        }
    }

    // ──────────────────────────────────────────────────────────────
    // Incoming call
    // ──────────────────────────────────────────────────────────────

    private fun handleCallMessage(data: Map<String, String>) {
        ensureCallChannel()

        val callerName  = data["caller_full_name"] ?: data["caller_name"] ?: "Unknown"
        val callerAvatar = data["caller_avatar"] ?: ""
        val callType    = data["type"]      ?: "video"
        val callId      = data["call_id"]   ?: "0"
        val callUuid    = data["call_uuid"] ?: ""
        val callerId    = data["caller_id"] ?: ""
        val isRandom    = data["is_random"] ?: "false"

        val callIntent = IncomingCallActivity.createIntent(
            this,
            mapOf(
                "caller_name"   to callerName,
                "caller_avatar" to callerAvatar,
                "type"          to callType,
                "call_id"       to callId,
                "call_uuid"     to callUuid,
                "caller_id"     to callerId,
                "is_random"     to isRandom
            )
        )

        val flags = pendingIntentFlags()
        val fullScreenPi = PendingIntent.getActivity(this, CALL_NOTIFICATION_ID,     callIntent, flags)
        val contentPi    = PendingIntent.getActivity(this, CALL_NOTIFICATION_ID + 1, callIntent, flags)

        // Decline: BroadcastReceiver so it fires without opening the app.
        val declineIntent = Intent(CallActionReceiver.ACTION_DECLINE).apply {
            setPackage(packageName)
            putExtra(CallActionReceiver.EXTRA_CALL_ID, callId)
        }
        val declinePi = PendingIntent.getBroadcast(this, CALL_NOTIFICATION_ID + 2, declineIntent, flags)

        // Accept opens MainActivity directly. Android 12+ blocks starting an
        // activity from a receiver fired by a notification ("trampoline"), so
        // the old broadcast-based Accept silently did nothing.
        val acceptIntent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            putExtra("action",        "accept_call")
            putExtra("call_id",       callId)
            putExtra("call_uuid",     callUuid)
            putExtra("caller_id",     callerId)
            putExtra("caller_name",   callerName)
            putExtra("caller_avatar", callerAvatar)
            putExtra("type",          callType)
            putExtra("is_random",     isRandom)
        }
        val acceptPi = PendingIntent.getActivity(this, CALL_NOTIFICATION_ID + 3, acceptIntent, flags)

        val builder = NotificationCompat.Builder(this, CALL_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_goreto)
            .setContentTitle(callerName)
            .setContentText(
                if (isRandom == "true") "🎲 Random video call · someone new"
                else if (callType == "audio") "Incoming Audio Call" else "Incoming Video Call")
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setAutoCancel(false)
            .setSound(Uri.parse("android.resource://$packageName/raw/ringtone"))
            .setVibrate(longArrayOf(0, 500, 200, 500, 200, 500))
            .setFullScreenIntent(fullScreenPi, true)
            .setContentIntent(contentPi)
            .addAction(R.drawable.ic_call_accept, "Accept",  acceptPi)
            .addAction(R.drawable.ic_call_end,    "Decline", declinePi)
            .setTimeoutAfter(60_000)

        // Show immediately so the notification never misses its window.
        // OEM battery managers can kill the service process seconds after
        // onMessageReceived() returns — waiting for a network avatar download
        // risks a silent miss.
        showNotification(CALL_NOTIFICATION_ID, builder.build())

        // Update large icon with the caller's avatar in the background (best-effort).
        if (callerAvatar.isNotEmpty()) {
            executor.execute {
                try {
                    val bmp = BitmapFactory.decodeStream(URL(callerAvatar).openStream())
                    builder.setLargeIcon(bmp)
                    showNotification(CALL_NOTIFICATION_ID, builder.build())
                } catch (_: Exception) {}
            }
        }
    }

    // ──────────────────────────────────────────────────────────────
    // Regular notifications (nearby / chat / follow / etc.)
    // ──────────────────────────────────────────────────────────────

    private fun handleRegularMessage(data: Map<String, String>, type: String) {
        // notif_title/notif_body are sent for data-only payloads (nearby) to
        // avoid OneSignal's FCMBroadcastReceiver auto-rendering a duplicate
        // tray notification. Fall back to title/body for legacy/notification-
        // payload messages.
        val title = data["notif_title"] ?: data["title"] ?: when (type) {
            "nearby"           -> "Someone is nearby!"
            "chat", "message"  -> "New Message"
            else               -> "Goreto"
        }
        val body         = data["notif_body"] ?: data["body"] ?: ""
        val senderAvatar = data["sender_avatar"] ?: ""

        // Chat: one notification per person with a Reply box (Messenger style).
        if (type == "chat" && !data["sender_id"].isNullOrEmpty()) {
            ensureRegularChannels()
            ChatNotifications.onIncoming(this, data)
            return
        }

        val isNearby  = (type == "nearby")
        val channelId = if (isNearby) NEARBY_CHANNEL_ID  else GENERAL_CHANNEL_ID
        val soundName = if (isNearby) "nearby"           else "notify"
        val notifId   = if (isNearby) NEARBY_NOTIFICATION_ID else GENERAL_NOTIFICATION_ID

        ensureRegularChannels()

        // Nearby: full-screen overlay (same mechanism as incoming calls)
        if (isNearby) {
            val nearbyIntent = NearbyAlertActivity.createIntent(this, data)
            val nearbyPi = PendingIntent.getActivity(this, notifId, nearbyIntent, pendingIntentFlags())

            val builder = NotificationCompat.Builder(this, channelId)
                .setSmallIcon(R.drawable.ic_stat_goreto)
                .setContentTitle(title)
                .setContentText(body)
                // MAX priority so the full-screen intent is eligible to take
                // over the screen (heads-up otherwise). FSI launches full-screen
                // when the device is locked / screen-off; on an actively-used
                // unlocked device Android downgrades it to heads-up by design.
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .setFullScreenIntent(nearbyPi, true)
                .setContentIntent(nearbyPi)
                .setVibrate(longArrayOf(0, 250, 100, 250))

            // Show notification immediately (activates full-screen intent)
            showNotification(notifId, builder.build())

            // Also launch the activity directly for devices where FSI may not fire
            try { startActivity(nearbyIntent) } catch (_: Exception) {}

            // Update large icon in background (best-effort)
            if (senderAvatar.isNotEmpty()) {
                executor.execute {
                    try {
                        val bmp = BitmapFactory.decodeStream(URL(senderAvatar).openStream())
                        builder.setLargeIcon(bmp)
                        showNotification(notifId, builder.build())
                    } catch (_: Exception) {}
                }
            }
            return
        }

        // Non-nearby: standard tray notification. The tap must carry where the
        // notification points (post / profile / chat) — it used to carry only
        // the type, so tapping "X commented" just opened the app on Home.
        val tapIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("action", "open_notification")
            putExtra("notification_type", type)
            for (key in listOf("type", "reference_id", "post_id", "sender_id",
                               "sender_name", "sender_avatar", "comment_id", "action_type")) {
                data[key]?.let { putExtra("n_$key", it) }
            }
            data["action"]?.let { putExtra("n_action", it) }
        }

        // Unique request code per target so two notifications don't share one
        // PendingIntent (FLAG_UPDATE_CURRENT would overwrite the first's extras).
        val reqCode = (type + (data["reference_id"] ?: "") + (data["sender_id"] ?: "")).hashCode()
        val tapPi = PendingIntent.getActivity(this, reqCode, tapIntent, pendingIntentFlags())

        val builder = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.drawable.ic_stat_goreto)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setSound(Uri.parse("android.resource://$packageName/raw/$soundName"))
            .setVibrate(longArrayOf(0, 250, 100, 250))
            .setContentIntent(tapPi)

        if (senderAvatar.isNotEmpty()) {
            executor.execute {
                try {
                    val bmp = BitmapFactory.decodeStream(URL(senderAvatar).openStream())
                    builder.setLargeIcon(bmp)
                } catch (_: Exception) {}
                showNotification(notifId, builder.build())
            }
        } else {
            showNotification(notifId, builder.build())
        }
    }

    // ──────────────────────────────────────────────────────────────
    // Helpers
    // ──────────────────────────────────────────────────────────────

    private fun pendingIntentFlags() =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        else
            PendingIntent.FLAG_UPDATE_CURRENT

    private fun showNotification(id: Int, notification: Notification) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(id, notification)
    }

    private fun ensureCallChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CALL_CHANNEL_ID) != null) return

        val ringtoneUri = Uri.parse("android.resource://$packageName/raw/ringtone")
        val audioAttr = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        NotificationChannel(CALL_CHANNEL_ID, "Incoming Calls", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Full-screen incoming call alerts"
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 500, 200, 500, 200, 500)
            setSound(ringtoneUri, audioAttr)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }.also { nm.createNotificationChannel(it) }
    }

    private fun ensureRegularChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val audioAttr = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        if (nm.getNotificationChannel(GENERAL_CHANNEL_ID) == null) {
            NotificationChannel(GENERAL_CHANNEL_ID, "Notifications", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "General Goreto notifications"
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 250, 100, 250)
                setSound(Uri.parse("android.resource://$packageName/raw/notify"), audioAttr)
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            }.also { nm.createNotificationChannel(it) }
        }

        if (nm.getNotificationChannel(NEARBY_CHANNEL_ID) == null) {
            NotificationChannel(NEARBY_CHANNEL_ID, "Nearby Alerts", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Alerts when someone is nearby"
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 250, 100, 250)
                setSound(Uri.parse("android.resource://$packageName/raw/nearby"), audioAttr)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }.also { nm.createNotificationChannel(it) }
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        executor.shutdown()
    }
}
