package com.nex.ekloapp

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Vibrator
import android.os.VibratorManager
import android.view.WindowManager
import android.widget.Button
import android.widget.ImageView
import android.widget.TextView
import android.app.Activity
import java.net.URL
import java.util.concurrent.Executors

class NearbyAlertActivity : Activity() {

    companion object {
        const val EXTRA_SENDER_ID     = "sender_id"
        const val EXTRA_SENDER_NAME   = "sender_name"
        const val EXTRA_SENDER_AVATAR = "sender_avatar"

        const val EXTRA_DISTANCE = "sender_distance"

        fun createIntent(context: Context, data: Map<String, String>): Intent {
            return Intent(context, NearbyAlertActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_NO_USER_ACTION or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(EXTRA_SENDER_ID,     data["sender_id"]     ?: "")
                putExtra(EXTRA_SENDER_NAME,   data["sender_name"]   ?: "Someone")
                putExtra(EXTRA_SENDER_AVATAR, data["sender_avatar"] ?: "")
                putExtra(EXTRA_DISTANCE,      data["distance"]      ?: data["sender_distance"] ?: "")
            }
        }
    }

    private val executor = Executors.newSingleThreadExecutor()
    private val handler  = Handler(Looper.getMainLooper())
    private var ringPlayer: MediaPlayer? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Show over lock screen and wake the display
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                        WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                        WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
            )
        }

        setContentView(R.layout.activity_nearby_alert)

        // Soft-blur the backdrop photo (Android 12+) and pulse the radar rings.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                findViewById<ImageView>(R.id.ivBackground).setRenderEffect(
                    android.graphics.RenderEffect.createBlurEffect(
                        40f, 40f, android.graphics.Shader.TileMode.CLAMP))
            } catch (_: Exception) {}
        }
        startRadarPulse(findViewById(R.id.ringOuter), 0L)
        startRadarPulse(findViewById(R.id.ringInner), 700L)

        val senderId     = intent.getStringExtra(EXTRA_SENDER_ID)     ?: ""
        val senderName   = intent.getStringExtra(EXTRA_SENDER_NAME)   ?: "Someone"
        val senderAvatar = intent.getStringExtra(EXTRA_SENDER_AVATAR) ?: ""
        val distance     = intent.getStringExtra(EXTRA_DISTANCE)      ?: ""

        findViewById<TextView>(R.id.tvSenderName).text = senderName

        // Show distance in subtitle when available
        val distView = findViewById<TextView>(R.id.tvDistance)
        distView.text = when {
            distance.isNotEmpty() -> "is $distance away from you"
            else                  -> "is near you right now"
        }

        // Load avatar in background
        if (senderAvatar.isNotEmpty()) {
            executor.execute {
                try {
                    val bmp = BitmapFactory.decodeStream(URL(senderAvatar).openStream())
                    handler.post {
                        findViewById<ImageView>(R.id.ivSenderAvatar).setImageBitmap(bmp)
                        findViewById<ImageView>(R.id.ivBackground).setImageBitmap(bmp)
                    }
                } catch (_: Exception) {}
            }
        }

        // "Say Hi" — full-width green pill button
        findViewById<Button>(R.id.btnConnect).setOnClickListener {
            stopRing()
            val mainIntent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra("action",         "open_nearby_alert")
                putExtra("sender_id",      senderId)
                putExtra("sender_name",    senderName)
                putExtra("sender_avatar",  senderAvatar)
            }
            startActivity(mainIntent)
            dismissNotification()
            finish()
        }

        // "Not now" — outlined secondary pill
        findViewById<Button>(R.id.btnIgnore).setOnClickListener {
            stopRing()
            dismissNotification()
            finish()
        }

        // Close button (top-left)
        findViewById<android.widget.FrameLayout>(R.id.btnClose).setOnClickListener {
            dismissNotification()
            finish()
        }

        // Auto-dismiss after 30 s
        handler.postDelayed({
            if (!isFinishing) {
                stopRing()
                dismissNotification()
                finish()
            }
        }, 30_000)

        // Ring once we're fully on-screen (no spoken name — removed on request)
        startRing()
    }

    /** Ring grows and fades out on a loop, like a radar ping. */
    private fun startRadarPulse(view: android.view.View?, delayMs: Long) {
        view ?: return
        val anim = android.animation.AnimatorSet().apply {
            playTogether(
                android.animation.ObjectAnimator.ofFloat(view, "scaleX", 0.75f, 1.12f).apply {
                    repeatCount = android.animation.ValueAnimator.INFINITE
                },
                android.animation.ObjectAnimator.ofFloat(view, "scaleY", 0.75f, 1.12f).apply {
                    repeatCount = android.animation.ValueAnimator.INFINITE
                },
                android.animation.ObjectAnimator.ofFloat(view, "alpha", 0.95f, 0.15f).apply {
                    repeatCount = android.animation.ValueAnimator.INFINITE
                },
            )
            duration = 1600L
            startDelay = delayMs
            interpolator = android.view.animation.DecelerateInterpolator()
        }
        anim.start()
    }

    private fun startRing() {
        try {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            ringPlayer = MediaPlayer().apply {
                setAudioAttributes(attrs)
                val afd = resources.openRawResourceFd(R.raw.nearby)
                setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
                afd.close()
                isLooping = true
                prepare()
                start()
            }
            // Companion vibrate pattern
            val vib = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            }
            val pattern = longArrayOf(0, 250, 100, 250, 100, 250)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vib.vibrate(android.os.VibrationEffect.createWaveform(pattern, -1))
            } else {
                @Suppress("DEPRECATION")
                vib.vibrate(pattern, -1)
            }
        } catch (_: Exception) {}
    }

    private fun stopRing() {
        try {
            ringPlayer?.takeIf { it.isPlaying }?.stop()
            ringPlayer?.release()
        } catch (_: Exception) {}
        ringPlayer = null
    }

    private fun dismissNotification() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(CallFirebaseMessagingService.NEARBY_NOTIFICATION_ID)
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        stopRing()
        super.onDestroy()
        executor.shutdown()
    }
}
