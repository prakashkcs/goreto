package com.nex.ekloapp

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.android.installreferrer.api.InstallReferrerClient
import com.android.installreferrer.api.InstallReferrerStateListener
import com.android.installreferrer.api.ReferrerDetails
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {

    companion object {
        private const val CALL_CHANNEL     = "com.nex.ekloapp/call"
        private const val SPLASH_CHANNEL   = "com.nex.ekloapp/splash"
        private const val REFERRER_CHANNEL = "love_vibe/install_referrer"
        private const val SYSTEM_UI_CHANNEL = "com.nex.ekloapp/system_ui"
        private const val HAPTICS_CHANNEL = "com.nex.ekloapp/haptics"
        private const val RECORDER_CHANNEL = "com.nex.ekloapp/recorder"
        private const val DEVICE_CHANNEL = "com.nex.ekloapp/device"
        private const val REQ_SCREEN_CAPTURE = 7301
        private const val PREF_HIDE_NAV = "hide_nav_bar"
        var pendingCallIntent: Intent? = null
    }

    private var callChannel: MethodChannel? = null
    private var pendingRecordResult: MethodChannel.Result? = null
    private var flutterReady = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Dart calls this channel after its first painted frame so we know
        // Flutter's splash is actually on screen before releasing the native splash.
        // FlutterUiDisplayListener fires too early (before runApp / Firebase.init)
        // which caused a black flash.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SPLASH_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "flutterReady") {
                    flutterReady = true
                }
                result.success(null)
            }

        // Call recording (random calls, after both people agreed).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, RECORDER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        if (ScreenRecordService.instance != null) { result.success(true); return@setMethodCallHandler }
                        try {
                            val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE)
                                as android.media.projection.MediaProjectionManager
                            pendingRecordResult?.success(false)
                            pendingRecordResult = result
                            @Suppress("DEPRECATION")
                            startActivityForResult(mpm.createScreenCaptureIntent(), REQ_SCREEN_CAPTURE)
                        } catch (_: Exception) {
                            pendingRecordResult = null
                            result.success(false)
                        }
                    }
                    "stop" -> result.success(ScreenRecordService.instance?.finishRecording())
                    "mux" -> {
                        val v = call.argument<String>("video") ?: ""
                        val a = call.argument<String>("audio") ?: ""
                        val o = call.argument<String>("out") ?: ""
                        Thread {
                            val ok = ScreenRecordService.mux(v, a, o)
                            runOnUiThread { result.success(if (ok) o else null) }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }

        // Stable per-install-key device id (Settings.Secure.ANDROID_ID). It
        // survives reinstalls of this app, so a banned phone stays banned.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEVICE_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "androidId") {
                    val id = try {
                        Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
                    } catch (e: Exception) { null }
                    result.success(id)
                } else {
                    result.notImplemented()
                }
            }

        // Light, crisp haptics like iOS (Flutter's HapticFeedback is weak or
        // missing on many Android phones).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, HAPTICS_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "play") playHaptic(call.arguments as? String ?: "tick")
                result.success(null)
            }

        // Settings > General > Hide navigation bar.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SYSTEM_UI_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getHideNavBar" -> result.success(hideNavPref())
                    "setHideNavBar" -> {
                        val hide = call.arguments as? Boolean ?: true
                        getSharedPreferences("app_prefs", Context.MODE_PRIVATE)
                            .edit().putBoolean(PREF_HIDE_NAV, hide).apply()
                        hideNavigationBar()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // FLAG_SECURE toggle for subscriber-only content.
        SecureScreenChannel.register(flutterEngine, this)

        // Play Install Referrer — lets a freshly-installed app read the
        // referral code embedded in the Play Store install URL
        // (...&referrer=ref_CODE) so signup can auto-apply it.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, REFERRER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInstallReferrer" -> fetchInstallReferrer(result)
                    else -> result.notImplemented()
                }
            }

        callChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CALL_CHANNEL)
        callChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getPendingCallIntent" -> {
                    val pending = pendingCallIntent
                    if (pending != null && pending.getStringExtra("action") == "open_notification") {
                        pendingCallIntent = null
                        result.success(notificationTapData(pending))
                    } else if (pending != null) {
                        val action = pending.getStringExtra("action")
                        if (action != null) {
                            val data = mapOf(
                                "action" to action,
                                "call_id" to (pending.getStringExtra("call_id") ?: "0"),
                                "call_uuid" to (pending.getStringExtra("call_uuid") ?: ""),
                                "caller_id" to (pending.getStringExtra("caller_id") ?: ""),
                                "caller_name" to (pending.getStringExtra("caller_name") ?: ""),
                                "caller_avatar" to (pending.getStringExtra("caller_avatar") ?: ""),
                                "type" to (pending.getStringExtra("type") ?: "video"),
                                "is_random" to (pending.getStringExtra("is_random") ?: "false")
                            )
                            pendingCallIntent = null
                            result.success(data)
                        } else {
                            pendingCallIntent = null
                            result.success(null)
                        }
                    } else {
                        result.success(null)
                    }
                }
                // Android 14+ only lets calling/alarm apps use full-screen
                // intents by default. Without it the incoming-call screen and
                // the "someone is nearby" page shrink to a banner.
                "canUseFullScreenIntent" -> {
                    val ok = if (android.os.Build.VERSION.SDK_INT >= 34) {
                        (getSystemService(NOTIFICATION_SERVICE) as android.app.NotificationManager)
                            .canUseFullScreenIntent()
                    } else true
                    result.success(ok)
                }
                "openFullScreenIntentSettings" -> {
                    try {
                        val i = if (android.os.Build.VERSION.SDK_INT >= 34) {
                            Intent(android.provider.Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                                android.net.Uri.parse("package:$packageName"))
                        } else {
                            Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, packageName)
                        }
                        startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(true)
                    } catch (_: Exception) {
                        try {
                            startActivity(Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                android.net.Uri.parse("package:$packageName"))
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        } catch (_: Exception) {}
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Connect to the Play Install Referrer service and return the raw referrer
     * string (e.g. "ref_ABCDEF") to Dart. Replies exactly once on the UI thread
     * and never throws — on any failure it returns an empty referrer so the Dart
     * side simply finds no code.
     */
    private fun fetchInstallReferrer(result: MethodChannel.Result) {
        val replied = AtomicBoolean(false)
        fun reply(referrer: String) {
            if (replied.compareAndSet(false, true)) {
                runOnUiThread { result.success(mapOf("referrer" to referrer)) }
            }
        }
        try {
            val client = InstallReferrerClient.newBuilder(this).build()
            client.startConnection(object : InstallReferrerStateListener {
                override fun onInstallReferrerSetupFinished(responseCode: Int) {
                    try {
                        if (responseCode == InstallReferrerClient.InstallReferrerResponse.OK) {
                            val details: ReferrerDetails = client.installReferrer
                            reply(details.installReferrer ?: "")
                        } else {
                            reply("")
                        }
                    } catch (_: Exception) {
                        reply("")
                    } finally {
                        try { client.endConnection() } catch (_: Exception) {}
                    }
                }

                override fun onInstallReferrerServiceDisconnected() {
                    reply("")
                }
            })
        } catch (_: Exception) {
            reply("")
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val splashScreen = installSplashScreen()
        // Hold the native splash (plain #05030A background, no icon) until Flutter
        // renders its first frame. Without this, Flutter's first raw black frame
        // flashes between the native splash exit and the Dart splash widget drawing.
        // Exit the native splash on the first vsync. The icon is transparent
        // (splash_blank) so it is invisible. The activity windowBackground
        // (launch_background.xml) shows the app logo immediately instead,
        // and Flutter's SplashScreen picks it up seamlessly.
        splashScreen.setKeepOnScreenCondition { false }
        splashScreen.setOnExitAnimationListener { it.remove() }

        super.onCreate(savedInstanceState)

        window.decorView.setBackgroundColor(Color.parseColor("#05030A"))
        preferHighRefreshRate()
        hideNavigationBar()
        // If anything (Flutter's own system-UI calls, a plugin) brings the
        // navigation bar back for good, hide it again. A swipe-revealed bar is
        // transient and not reported as visible, so it is left alone.
        ViewCompat.setOnApplyWindowInsetsListener(window.decorView) { v, insets ->
            if (hideNavPref() && insets.isVisible(WindowInsetsCompat.Type.navigationBars())) {
                v.post { hideNavigationBar() }
            }
            ViewCompat.onApplyWindowInsets(v, insets)
        }

        requestFullScreenIntentPermission()
        requestBatteryOptimizationExemption()
        // Register Goreto as a self-managed phone account so incoming calls
        // can be presented through the native Android call UI. Idempotent —
        // Telecom de-dupes on the handle, so cheap to call every launch.
        EkloConnectionService.register(this)
        handleCallIntent(intent)
    }

    // Android 14+ requires USE_FULL_SCREEN_INTENT to be granted by the user
    // for the incoming-call full-screen activity to pop up automatically.
    // We redirect to Settings on every launch until the permission is granted —
    // a one-time prompt is not enough because users often dismiss it without acting.
    private fun requestFullScreenIntentPermission() {
        if (Build.VERSION.SDK_INT < 34) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.canUseFullScreenIntent()) return
        try {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                    Uri.parse("package:$packageName")
                )
            )
        } catch (_: Exception) {}
    }

    private fun requestBatteryOptimizationExemption() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
        if (pm.isIgnoringBatteryOptimizations(packageName)) return
        val prefs = getSharedPreferences("app_prefs", Context.MODE_PRIVATE)
        if (prefs.getBoolean("battery_opt_requested", false)) return
        prefs.edit().putBoolean("battery_opt_requested", true).apply()
        try {
            startActivity(
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:$packageName")
                )
            )
        } catch (_: Exception) {}
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleCallIntent(intent)
    }

    private fun handleCallIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.getStringExtra("action") ?: return

        when (action) {
            "accept_call", "decline_call" -> {
                // Drive the Telecom state machine first — without this the OS
                // ongoing-call indicator and self-managed Connection would stay
                // in RINGING even after the user answered in our UI.
                try {
                    val conn = EkloConnectionService.activeIncoming
                    if (conn != null) {
                        if (action == "accept_call") {
                            conn.setActive()
                        } else {
                            conn.setDisconnected(
                                android.telecom.DisconnectCause(
                                    android.telecom.DisconnectCause.REJECTED,
                                ),
                            )
                            conn.destroy()
                            EkloConnectionService.activeIncoming = null
                        }
                    }
                } catch (_: Exception) {}

                // Always tear down the call UI first so the user sees their tap
                // take effect — the Dart side will still fire the backend
                // accept/decline API on its next event-loop tick.
                dismissCallUi(intent.getStringExtra("call_id") ?: "")

                if (flutterReady && callChannel != null) {
                    val data = mapOf(
                        "action" to action,
                        "call_id" to (intent.getStringExtra("call_id") ?: "0"),
                        "call_uuid" to (intent.getStringExtra("call_uuid") ?: ""),
                        "caller_id" to (intent.getStringExtra("caller_id") ?: ""),
                        "caller_name" to (intent.getStringExtra("caller_name") ?: ""),
                        "caller_avatar" to (intent.getStringExtra("caller_avatar") ?: ""),
                        "type" to (intent.getStringExtra("type") ?: "video"),
                        "is_random" to (intent.getStringExtra("is_random") ?: "false")
                    )
                    callChannel?.invokeMethod("onCallAction", data)
                } else {
                    pendingCallIntent = intent
                }
            }
            "open_notification" -> {
                val data = notificationTapData(intent)
                if (flutterReady && callChannel != null) {
                    callChannel?.invokeMethod("onCallAction", data)
                } else {
                    pendingCallIntent = intent
                }
            }
            "open_nearby_alert" -> {
                val data = mapOf(
                    "action"         to action,
                    "sender_id"      to (intent.getStringExtra("sender_id")      ?: ""),
                    "sender_name"    to (intent.getStringExtra("sender_name")    ?: "Someone"),
                    "sender_avatar"  to (intent.getStringExtra("sender_avatar")  ?: "")
                )
                if (flutterReady && callChannel != null) {
                    callChannel?.invokeMethod("onCallAction", data)
                } else {
                    pendingCallIntent = intent
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
    }

    // Flutter re-applies its own system-UI flags in onPostResume, so the
    // navigation bar is hidden again after that, and whenever the app gets
    // focus back (after a dialog, the share sheet, the notification shade...).
    override fun onPostResume() {
        super.onPostResume()
        hideNavigationBar()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) hideNavigationBar()
    }

    /**
     * Hides the Back / Home / Recents bar (or the gesture pill) while Goreto
     * is open, unless turned off in Settings > General. The status bar stays. A swipe up from the bottom edge shows
     * the bar for a moment, so Back and Home are always reachable; it hides
     * again by itself.
     */
    private fun hideNavigationBar() {
        try {
            val controller = WindowCompat.getInsetsController(window, window.decorView)
            if (!hideNavPref()) {
                controller.show(WindowInsetsCompat.Type.navigationBars())
                return
            }
            controller.systemBarsBehavior =
                WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(WindowInsetsCompat.Type.navigationBars())
        } catch (_: Exception) {}
    }

    private fun playHaptic(kind: String) {
        try {
            val vibrator: android.os.Vibrator? = if (Build.VERSION.SDK_INT >= 31) {
                (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? android.os.VibratorManager)?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as? android.os.Vibrator
            }
            if (vibrator == null || !vibrator.hasVibrator()) return
            // Android 11+: haptic primitives at low strength, the softest
            // feel the phone can do (like iOS). Older phones: predefined.
            if (Build.VERSION.SDK_INT >= 30) {
                val low = android.os.VibrationEffect.Composition.PRIMITIVE_LOW_TICK
                val tick = android.os.VibrationEffect.Composition.PRIMITIVE_TICK
                val prim = if (vibrator.areAllPrimitivesSupported(low)) low else tick
                if (vibrator.areAllPrimitivesSupported(prim, tick)) {
                    val c = android.os.VibrationEffect.startComposition()
                    when (kind) {
                        "click" -> c.addPrimitive(tick, 0.55f)
                        "double" -> {
                            c.addPrimitive(prim, 0.7f)
                            c.addPrimitive(prim, 0.5f, 70)
                        }
                        "heavy" -> c.addPrimitive(tick, 0.8f)
                        // Feather-light detent felt while a finger drags a page.
                        "drag" -> c.addPrimitive(prim, 0.32f)
                        else -> c.addPrimitive(prim, 0.6f)
                    }
                    vibrator.vibrate(c.compose())
                    return
                }
            }
            when {
                Build.VERSION.SDK_INT >= 29 -> {
                    val effect = when (kind) {
                        "click" -> android.os.VibrationEffect.EFFECT_CLICK
                        "double" -> android.os.VibrationEffect.EFFECT_DOUBLE_CLICK
                        "heavy" -> android.os.VibrationEffect.EFFECT_HEAVY_CLICK
                        else -> android.os.VibrationEffect.EFFECT_TICK
                    }
                    vibrator.vibrate(android.os.VibrationEffect.createPredefined(effect))
                }
                Build.VERSION.SDK_INT >= 26 -> {
                    val (ms, amp) = when (kind) {
                        "click" -> 14L to 110
                        "double" -> 18L to 140
                        "heavy" -> 24L to 200
                        "drag" -> 5L to 40
                        else -> 8L to 70
                    }
                    vibrator.vibrate(android.os.VibrationEffect.createOneShot(ms, amp))
                }
                else -> {
                    @Suppress("DEPRECATION")
                    vibrator.vibrate(if (kind == "tick") 8L else 15L)
                }
            }
        } catch (_: Exception) {}
    }

    /** Settings > General > Hide navigation bar (on by default). */
    private fun hideNavPref(): Boolean =
        getSharedPreferences("app_prefs", Context.MODE_PRIVATE).getBoolean(PREF_HIDE_NAV, true)

    /**
     * Runs the app at the screen's highest refresh rate (90 / 120 Hz on
     * phones that have it) at the current resolution, so scrolling and
     * animations look smoother. Without this some phones keep apps at 60 Hz.
     */
    private fun preferHighRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            @Suppress("DEPRECATION")
            val display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display
                          else windowManager.defaultDisplay
            display ?: return
            val current = display.mode
            val best = display.supportedModes
                .filter {
                    it.physicalWidth == current.physicalWidth &&
                        it.physicalHeight == current.physicalHeight
                }
                .maxByOrNull { it.refreshRate } ?: return
            if (best.modeId == current.modeId) return
            val attrs = window.attributes
            attrs.preferredDisplayModeId = best.modeId
            window.attributes = attrs
        } catch (_: Exception) {}
    }

    /** Routing data from a tapped tray notification (see CallFirebaseMessagingService). */
    private fun notificationTapData(intent: Intent): Map<String, String> {
        val out = mutableMapOf("action" to "open_notification")
        for (key in listOf("type", "reference_id", "post_id", "sender_id", "sender_name",
                           "sender_avatar", "comment_id", "action_type", "action")) {
            intent.getStringExtra("n_$key")?.let { out["n_$key"] = it }
        }
        if (!out.containsKey("n_type")) {
            intent.getStringExtra("notification_type")?.let { out["n_type"] = it }
        }
        return out
    }

    /**
     * Tear down both the system-tray call notification and any open
     * IncomingCallActivity. Called when the user taps Accept/Decline on the
     * notification or the lock-screen call UI so they see immediate visual
     * feedback while the Dart side handles the backend API in parallel.
     */
    private fun dismissCallUi(callId: String) {
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.cancel(CallFirebaseMessagingService.CALL_NOTIFICATION_ID)
        } catch (_: Exception) {}
        IncomingCallForegroundService.stop(this)
        try {
            val broadcast = Intent("com.nex.ekloapp.CALL_CANCELLED").apply {
                putExtra("call_id", callId)
                setPackage(packageName)
            }
            sendBroadcast(broadcast)
        } catch (_: Exception) {}
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_SCREEN_CAPTURE) {
            val result = pendingRecordResult
            pendingRecordResult = null
            if (resultCode != RESULT_OK || data == null) {
                result?.success(false)
                return
            }
            ScreenRecordService.onStarted = { ok -> runOnUiThread { result?.success(ok) } }
            val svc = Intent(this, ScreenRecordService::class.java).apply {
                putExtra(ScreenRecordService.EXTRA_CODE, resultCode)
                putExtra(ScreenRecordService.EXTRA_DATA, data)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(svc) else startService(svc)
            } catch (_: Exception) {
                ScreenRecordService.onStarted = null
                result?.success(false)
            }
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

}
