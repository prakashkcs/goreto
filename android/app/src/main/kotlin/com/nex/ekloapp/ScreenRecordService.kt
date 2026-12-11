package com.nex.ekloapp

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaRecorder
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.DisplayMetrics
import android.view.WindowManager
import androidx.core.app.NotificationCompat
import java.io.File
import java.nio.ByteBuffer

/**
 * Records the screen during a call (after both people agreed) into an mp4
 * without sound; the voices come from Agora's mixed recording and are joined
 * in by [mux]. Runs as a mediaProjection foreground service, as Android needs.
 */
class ScreenRecordService : Service() {

    companion object {
        const val EXTRA_CODE = "code"
        const val EXTRA_DATA = "data"
        private const val CHANNEL_ID = "call_recording_v1"
        private const val NOTIF_ID = 77001

        @Volatile var instance: ScreenRecordService? = null
        /** Called once recording has started (true) or failed (false). */
        @Volatile var onStarted: ((Boolean) -> Unit)? = null

        /** Joins the screen video and the mixed call audio into [out]. */
        fun mux(videoPath: String, audioPath: String, out: String): Boolean {
            var muxer: MediaMuxer? = null
            val vEx = MediaExtractor()
            val aEx = MediaExtractor()
            return try {
                vEx.setDataSource(videoPath)
                aEx.setDataSource(audioPath)
                val vTrack = (0 until vEx.trackCount).firstOrNull {
                    vEx.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
                } ?: return false
                val aTrack = (0 until aEx.trackCount).firstOrNull {
                    aEx.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
                } ?: return false
                vEx.selectTrack(vTrack)
                aEx.selectTrack(aTrack)
                val vFormat = vEx.getTrackFormat(vTrack)
                muxer = MediaMuxer(out, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                val vOut = muxer.addTrack(vFormat)
                val aOut = muxer.addTrack(aEx.getTrackFormat(aTrack))
                muxer.start()

                val buf = ByteBuffer.allocate(2 * 1024 * 1024)
                val info = MediaCodec.BufferInfo()
                var videoEndUs = 0L
                while (true) {
                    val size = vEx.readSampleData(buf, 0)
                    if (size < 0) break
                    info.set(0, size, vEx.sampleTime,
                        if (vEx.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0)
                            MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                    videoEndUs = maxOf(videoEndUs, vEx.sampleTime)
                    muxer.writeSampleData(vOut, buf, info)
                    vEx.advance()
                }
                while (true) {
                    val size = aEx.readSampleData(buf, 0)
                    if (size < 0) break
                    if (aEx.sampleTime > videoEndUs) break
                    info.set(0, size, aEx.sampleTime, 0)
                    muxer.writeSampleData(aOut, buf, info)
                    aEx.advance()
                }
                muxer.stop()
                true
            } catch (_: Exception) {
                try { File(out).delete() } catch (_: Exception) {}
                false
            } finally {
                try { muxer?.release() } catch (_: Exception) {}
                vEx.release()
                aEx.release()
            }
        }
    }

    private var projection: MediaProjection? = null
    private var recorder: MediaRecorder? = null
    private var display: VirtualDisplay? = null
    private var outPath: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        instance = this
        startInForeground()
        val code = intent?.getIntExtra(EXTRA_CODE, Activity.RESULT_CANCELED) ?: Activity.RESULT_CANCELED
        @Suppress("DEPRECATION")
        val data: Intent? = intent?.getParcelableExtra(EXTRA_DATA)
        val ok = data != null && begin(code, data)
        onStarted?.invoke(ok)
        onStarted = null
        if (!ok) shutdown()
        return START_NOT_STICKY
    }

    private fun startInForeground() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            nm.getNotificationChannel(CHANNEL_ID) == null) {
            nm.createNotificationChannel(NotificationChannel(
                CHANNEL_ID, "Call recording", NotificationManager.IMPORTANCE_LOW))
        }
        val n: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_goreto)
            .setContentTitle("Recording the call")
            .setContentText("Both of you agreed to this recording.")
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        } else {
            startForeground(NOTIF_ID, n)
        }
    }

    private fun begin(code: Int, data: Intent): Boolean {
        return try {
            val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            val mp = mpm.getMediaProjection(code, data) ?: return false
            projection = mp
            mp.registerCallback(object : MediaProjection.Callback() {
                override fun onStop() { finishRecording() }
            }, Handler(Looper.getMainLooper()))

            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            (getSystemService(Context.WINDOW_SERVICE) as WindowManager).defaultDisplay.getRealMetrics(metrics)
            // 720 px wide keeps files small and every phone's encoder happy.
            val scale = minOf(1f, 720f / metrics.widthPixels)
            val w = ((metrics.widthPixels * scale).toInt() / 2) * 2
            val h = ((metrics.heightPixels * scale).toInt() / 2) * 2

            val file = File(cacheDir, "call_screen_${System.currentTimeMillis()}.mp4")
            outPath = file.absolutePath
            val r = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(this)
                    else @Suppress("DEPRECATION") MediaRecorder()
            r.setVideoSource(MediaRecorder.VideoSource.SURFACE)
            r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            r.setVideoEncoder(MediaRecorder.VideoEncoder.H264)
            r.setVideoSize(w, h)
            r.setVideoFrameRate(30)
            r.setVideoEncodingBitRate(4_000_000)
            r.setOutputFile(file.absolutePath)
            r.prepare()
            recorder = r
            display = mp.createVirtualDisplay(
                "GoretoCallRecording", w, h, metrics.densityDpi,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, r.surface, null, null)
            r.start()
            true
        } catch (_: Exception) {
            false
        }
    }

    /** Stops and returns the video file, or null if nothing usable was recorded. */
    fun finishRecording(): String? {
        var path = outPath
        outPath = null
        try { recorder?.stop() } catch (_: Exception) {
            path?.let { File(it).delete() }
            path = null
        }
        try { recorder?.release() } catch (_: Exception) {}
        recorder = null
        try { display?.release() } catch (_: Exception) {}
        display = null
        try { projection?.stop() } catch (_: Exception) {}
        projection = null
        shutdown()
        return path
    }

    private fun shutdown() {
        instance = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION") stopForeground(true)
        }
        stopSelf()
    }

    override fun onDestroy() {
        if (recorder != null) finishRecording()
        instance = null
        super.onDestroy()
    }
}
