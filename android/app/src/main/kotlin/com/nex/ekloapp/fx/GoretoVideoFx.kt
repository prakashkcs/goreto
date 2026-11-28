package com.nex.ekloapp.fx

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.PointF
import android.opengl.GLES20
import android.opengl.GLUtils
import android.os.SystemClock
import android.util.Log
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetectorOptions
import com.google.mlkit.vision.face.FaceLandmark
import im.zego.zego_express_engine.IZegoFlutterCustomVideoProcessHandler
import im.zego.zego_express_engine.ZGFlutterPublishChannel
import im.zego.zego_express_engine.ZGFlutterVideoFrameParam
import im.zego.zego_express_engine.ZegoCustomVideoProcessManager
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

/**
 * Face stickers in live streams and video calls (Zego custom video
 * pre-processing, GL texture on Zego's own GL thread).
 *
 * Every camera frame: copy into our output texture, and if a sticker is set
 * draw it as a textured quad placed by the eyes, then hand the texture back to
 * Zego, so viewers / the other caller get the effect in the stream.
 * Eyes come from ML Kit on a small read-back copy every 3rd frame (async).
 *
 * The sticker image is the same sprite the reels camera uploads
 * (lib/camera_fx/stickers.dart renderStickerSprite): drawn in a fixed face
 * frame, with eye A / eye B positions in sprite pixels.
 */
object GoretoVideoFx : IZegoFlutterCustomVideoProcessHandler {
    private const val TAG = "GoretoVideoFx"
    private const val DETECT_W = 180

    // ── sticker (set from Flutter, any thread) ──────────────────────────────
    @Volatile private var pendingSprite: Bitmap? = null
    @Volatile private var spriteDirty = false
    @Volatile private var spriteA = PointF()
    @Volatile private var spriteB = PointF()
    private var spriteW = 0
    private var spriteH = 0
    private var spriteTex = 0

    fun setSticker(path: String, ax: Float, ay: Float, bx: Float, by: Float) {
        val bmp = BitmapFactory.decodeFile(path) ?: return
        spriteA = PointF(ax, ay)
        spriteB = PointF(bx, by)
        pendingSprite = bmp
        spriteDirty = true
    }

    fun clearSticker() {
        pendingSprite = null
        spriteDirty = true
        eyes = null
    }

    // ── GL resources (Zego's GL thread only) ────────────────────────────────
    private var copyProg = 0
    private var spriteProg = 0
    private var fbo = 0
    private var outTex = 0
    private var outW = 0
    private var outH = 0
    private var smallFbo = 0
    private var smallTex = 0
    private var smallH = 0
    private var releaseRequested = false

    private val quadPos: FloatBuffer = floatBuf(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f))
    private val quadUv: FloatBuffer = floatBuf(floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 1f, 1f))
    private val spritePos: FloatBuffer = floatBuf(FloatArray(8))
    private val spriteUv: FloatBuffer = floatBuf(floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 1f, 1f))

    // ── face tracking ───────────────────────────────────────────────────────
    private val detector by lazy {
        FaceDetection.getClient(
            FaceDetectorOptions.Builder()
                .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_FAST)
                .setLandmarkMode(FaceDetectorOptions.LANDMARK_MODE_ALL)
                .setMinFaceSize(0.15f)
                .build()
        )
    }
    private val detecting = AtomicBoolean(false)
    private var frame = 0L

    /** Eyes in "upright" image space, normalized 0..1: ax, ay, bx, by. */
    @Volatile private var eyes: FloatArray? = null
    @Volatile private var lastSeen = 0L

    /** Read-back rows come bottom-up; whether flipping them gives an upright face. */
    @Volatile private var flipRows = true
    private var misses = 0

    // ── Zego callbacks ──────────────────────────────────────────────────────
    override fun onStart(channel: ZGFlutterPublishChannel) {
        frame = 0
        eyes = null
    }

    override fun onStop(channel: ZGFlutterPublishChannel) {
        releaseRequested = true
    }

    override fun onCapturedUnprocessedRawData(
        data: ByteBuffer, dataLength: IntArray, param: ZGFlutterVideoFrameParam,
        referenceTimeMillisecond: Long, channel: ZGFlutterPublishChannel
    ) { /* GL texture mode only */ }

    override fun getCustomVideoProcessInputSurfaceTexture(
        width: Int, height: Int, channel: ZGFlutterPublishChannel
    ) = null

    override fun onCapturedUnprocessedTextureData(
        textureID: Int, width: Int, height: Int, referenceTimeMillisecond: Long,
        channel: ZGFlutterPublishChannel
    ) {
        val mgr = ZegoCustomVideoProcessManager.getInstance()
        try {
            if (releaseRequested) releaseGl()
            ensureGl(width, height)
            if (spriteDirty) uploadSprite()

            val prevFbo = IntArray(1)
            GLES20.glGetIntegerv(GLES20.GL_FRAMEBUFFER_BINDING, prevFbo, 0)
            val prevViewport = IntArray(4)
            GLES20.glGetIntegerv(GLES20.GL_VIEWPORT, prevViewport, 0)

            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, fbo)
            GLES20.glViewport(0, 0, width, height)
            GLES20.glDisable(GLES20.GL_BLEND)
            drawTexture(copyProg, textureID, quadPos, quadUv)

            if (spriteTex != 0) {
                frame++
                if (frame % 3 == 0L && detecting.compareAndSet(false, true)) {
                    detectAsync(textureID, width, height)
                }
                val e = eyes
                if (e != null && SystemClock.uptimeMillis() - lastSeen < 500) {
                    GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, fbo)
                    GLES20.glViewport(0, 0, width, height)
                    drawSprite(e, width, height)
                }
            }

            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, prevFbo[0])
            GLES20.glViewport(prevViewport[0], prevViewport[1], prevViewport[2], prevViewport[3])
            mgr.sendProcessedTextureData(outTex, width, height, referenceTimeMillisecond, channel)
        } catch (t: Throwable) {
            Log.w(TAG, "process failed, passing frame through: ${t.message}")
            mgr.sendProcessedTextureData(textureID, width, height, referenceTimeMillisecond, channel)
        }
    }

    // ── detection ───────────────────────────────────────────────────────────
    private fun detectAsync(textureID: Int, width: Int, height: Int) {
        // Small copy of the frame -> RGBA pixels (GL thread), ML Kit off-thread.
        val sw = DETECT_W
        val sh = (DETECT_W.toLong() * height / width).toInt().coerceAtLeast(2) and 1.inv()
        if (smallTex == 0 || smallH != sh) createSmallTarget(sw, sh)
        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, smallFbo)
        GLES20.glViewport(0, 0, sw, sh)
        drawTexture(copyProg, textureID, quadPos, quadUv)
        val buf = ByteBuffer.allocateDirect(sw * sh * 4).order(ByteOrder.nativeOrder())
        GLES20.glReadPixels(0, 0, sw, sh, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, buf)
        buf.rewind()

        val flip = flipRows
        val bmp = Bitmap.createBitmap(sw, sh, Bitmap.Config.ARGB_8888)
        bmp.copyPixelsFromBuffer(buf)
        val upright = if (flip) {
            val m = android.graphics.Matrix().apply { preScale(1f, -1f) }
            Bitmap.createBitmap(bmp, 0, 0, sw, sh, m, false).also { bmp.recycle() }
        } else bmp

        detector.process(InputImage.fromBitmap(upright, 0))
            .addOnSuccessListener { faces ->
                val f = faces.maxByOrNull { it.boundingBox.width() * it.boundingBox.height() }
                val l = f?.getLandmark(FaceLandmark.LEFT_EYE)?.position
                val r = f?.getLandmark(FaceLandmark.RIGHT_EYE)?.position
                if (l != null && r != null) {
                    misses = 0
                    var a = floatArrayOf(l.x / sw, l.y / sh)
                    var b = floatArrayOf(r.x / sw, r.y / sh)
                    if (a[0] > b[0]) { val t = a; a = b; b = t }
                    val cur = floatArrayOf(a[0], a[1], b[0], b[1])
                    val prev = eyes
                    eyes = if (prev == null) cur else FloatArray(4) { prev[it] + (cur[it] - prev[it]) * 0.6f }
                    lastSeen = SystemClock.uptimeMillis()
                } else if (++misses >= 6) {
                    // Wrong orientation guess (or nobody there): try the other one.
                    misses = 0
                    flipRows = !flipRows
                    eyes = null
                }
            }
            .addOnCompleteListener {
                upright.recycle()
                detecting.set(false)
            }
    }

    // ── drawing ─────────────────────────────────────────────────────────────
    private fun drawSprite(e: FloatArray, w: Int, h: Int) {
        // Eyes in upright pixel space (y down).
        val dax = e[0] * w; val day = e[1] * h
        val dbx = e[2] * w; val dby = e[3] * h
        val sa = spriteA; val sb = spriteB
        val s = hypot(dbx - dax, dby - day) / hypot(sb.x - sa.x, sb.y - sa.y).coerceAtLeast(1e-3f)
        val ang = atan2(dby - day, dbx - dax) - atan2(sb.y - sa.y, sb.x - sa.x)
        val c = cos(ang) * s; val sn = sin(ang) * s
        fun map(x: Float, y: Float): FloatArray {
            val ux = c * (x - sa.x) - sn * (y - sa.y) + dax
            val uy = sn * (x - sa.x) + c * (y - sa.y) + day
            // upright space -> GL target (NDC). Upright row 0 is the top of the
            // face; it is GL's top when rows were flipped for detection.
            val glY = if (flipRows) h - uy else uy
            return floatArrayOf(ux / w * 2f - 1f, glY / h * 2f - 1f)
        }
        // Corners in strip order matching spriteUv: (0,0) (1,0) (0,1) (1,1) =
        // sprite top-left, top-right, bottom-left, bottom-right.
        val tl = map(0f, 0f); val tr = map(spriteW.toFloat(), 0f)
        val bl = map(0f, spriteH.toFloat()); val br = map(spriteW.toFloat(), spriteH.toFloat())
        spritePos.clear()
        spritePos.put(tl).put(tr).put(bl).put(br).position(0)
        GLES20.glEnable(GLES20.GL_BLEND)
        GLES20.glBlendFunc(GLES20.GL_ONE, GLES20.GL_ONE_MINUS_SRC_ALPHA) // premultiplied
        drawTexture(spriteProg, spriteTex, spritePos, spriteUv)
        GLES20.glDisable(GLES20.GL_BLEND)
    }

    private fun drawTexture(prog: Int, tex: Int, pos: FloatBuffer, uv: FloatBuffer) {
        GLES20.glUseProgram(prog)
        val aPos = GLES20.glGetAttribLocation(prog, "aPos")
        val aUv = GLES20.glGetAttribLocation(prog, "aUv")
        GLES20.glEnableVertexAttribArray(aPos)
        GLES20.glVertexAttribPointer(aPos, 2, GLES20.GL_FLOAT, false, 0, pos)
        GLES20.glEnableVertexAttribArray(aUv)
        GLES20.glVertexAttribPointer(aUv, 2, GLES20.GL_FLOAT, false, 0, uv)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, tex)
        GLES20.glUniform1i(GLES20.glGetUniformLocation(prog, "uTex"), 0)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        GLES20.glDisableVertexAttribArray(aPos)
        GLES20.glDisableVertexAttribArray(aUv)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0)
    }

    // ── setup ───────────────────────────────────────────────────────────────
    private const val VS = """
        attribute vec2 aPos; attribute vec2 aUv; varying vec2 vUv;
        void main() { vUv = aUv; gl_Position = vec4(aPos, 0.0, 1.0); }
    """
    private const val FS_COPY = """
        precision mediump float; varying vec2 vUv; uniform sampler2D uTex;
        void main() { gl_FragColor = texture2D(uTex, vUv); }
    """

    private fun ensureGl(w: Int, h: Int) {
        if (copyProg == 0) {
            copyProg = program(VS, FS_COPY)
            spriteProg = program(VS, FS_COPY)
        }
        if (outTex == 0 || w != outW || h != outH) {
            if (outTex != 0) GLES20.glDeleteTextures(1, intArrayOf(outTex), 0)
            if (fbo != 0) GLES20.glDeleteFramebuffers(1, intArrayOf(fbo), 0)
            outTex = newTexture(w, h)
            fbo = newFbo(outTex)
            outW = w; outH = h
        }
    }

    private fun createSmallTarget(w: Int, h: Int) {
        if (smallTex != 0) GLES20.glDeleteTextures(1, intArrayOf(smallTex), 0)
        if (smallFbo != 0) GLES20.glDeleteFramebuffers(1, intArrayOf(smallFbo), 0)
        smallTex = newTexture(w, h)
        smallFbo = newFbo(smallTex)
        smallH = h
    }

    private fun uploadSprite() {
        spriteDirty = false
        if (spriteTex != 0) {
            GLES20.glDeleteTextures(1, intArrayOf(spriteTex), 0)
            spriteTex = 0
        }
        val bmp = pendingSprite ?: return
        val t = IntArray(1)
        GLES20.glGenTextures(1, t, 0)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, t[0])
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
        GLUtils.texImage2D(GLES20.GL_TEXTURE_2D, 0, bmp, 0) // premultiplied alpha
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0)
        spriteTex = t[0]
        spriteW = bmp.width
        spriteH = bmp.height
    }

    private fun releaseGl() {
        releaseRequested = false
        val tex = intArrayOf(outTex, smallTex, spriteTex).filter { it != 0 }.toIntArray()
        if (tex.isNotEmpty()) GLES20.glDeleteTextures(tex.size, tex, 0)
        val fbs = intArrayOf(fbo, smallFbo).filter { it != 0 }.toIntArray()
        if (fbs.isNotEmpty()) GLES20.glDeleteFramebuffers(fbs.size, fbs, 0)
        if (copyProg != 0) GLES20.glDeleteProgram(copyProg)
        if (spriteProg != 0) GLES20.glDeleteProgram(spriteProg)
        outTex = 0; smallTex = 0; spriteTex = 0; fbo = 0; smallFbo = 0
        copyProg = 0; spriteProg = 0; outW = 0; outH = 0; smallH = 0
        spriteDirty = pendingSprite != null // re-upload in the next GL context
    }

    private fun newTexture(w: Int, h: Int): Int {
        val t = IntArray(1)
        GLES20.glGenTextures(1, t, 0)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, t[0])
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, w, h, 0,
            GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, null)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0)
        return t[0]
    }

    private fun newFbo(tex: Int): Int {
        val f = IntArray(1)
        GLES20.glGenFramebuffers(1, f, 0)
        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, f[0])
        GLES20.glFramebufferTexture2D(GLES20.GL_FRAMEBUFFER, GLES20.GL_COLOR_ATTACHMENT0,
            GLES20.GL_TEXTURE_2D, tex, 0)
        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
        return f[0]
    }

    private fun program(vs: String, fs: String): Int {
        fun shader(type: Int, src: String): Int {
            val s = GLES20.glCreateShader(type)
            GLES20.glShaderSource(s, src)
            GLES20.glCompileShader(s)
            val ok = IntArray(1)
            GLES20.glGetShaderiv(s, GLES20.GL_COMPILE_STATUS, ok, 0)
            if (ok[0] == 0) throw IllegalStateException("shader: " + GLES20.glGetShaderInfoLog(s))
            return s
        }
        val p = GLES20.glCreateProgram()
        GLES20.glAttachShader(p, shader(GLES20.GL_VERTEX_SHADER, vs))
        GLES20.glAttachShader(p, shader(GLES20.GL_FRAGMENT_SHADER, fs))
        GLES20.glLinkProgram(p)
        return p
    }

    private fun floatBuf(a: FloatArray): FloatBuffer =
        ByteBuffer.allocateDirect(a.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().apply {
            put(a); position(0)
        }
}
