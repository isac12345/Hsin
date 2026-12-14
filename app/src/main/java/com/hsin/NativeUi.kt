package com.hsin

import android.content.Context
import android.content.res.AssetManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.opengl.GLSurfaceView
import android.os.SystemClock
import android.view.MotionEvent
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import java.nio.ByteBuffer
import java.nio.ByteOrder
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10

/** Jembatan ke mesin C++ (libhsinui.so). Semua panggilan ke sini dilakukan di thread GL. */
object Native {
    init { System.loadLibrary("hsinui") }
    external fun surfaceCreated(am: AssetManager): Boolean
    external fun surfaceChanged(w: Int, h: Int)
    external fun drawFrame(nanos: Long): Int
    external fun touch(type: Int, x: Float, y: Float, nanos: Long)
    external fun setImage(slot: Int, w: Int, h: Int, buf: ByteBuffer)
    external fun setGameIcon(pkg: String, w: Int, h: Int, buf: ByteBuffer)
    external fun push(text: ByteArray)
    external fun pollCmds(): ByteArray
    external fun setInsets(l: Float, t: Float, r: Float, b: Float)
    external fun setDark(d: Boolean)
    external fun back(): Boolean
    external fun gotoTab(tab: Int)
}

private class Img(val slot: Int, val w: Int, val h: Int, val buf: ByteBuffer)
private class Icon(val w: Int, val h: Int, val buf: ByteBuffer)

// Cache seluruh proses: bila Activity dibuat ulang (mis. dimatikan sistem saat game berat jalan) GlView baru langsung
// punya gambar & ikon, jadi tidak ada jeda cincin kosong / ikon hilang sebelum dimuat ulang.
private val images = ArrayList<Img>()
private val icons = HashMap<String, Icon>()

/** Seluruh tampilan HSIN digambar oleh mesin C++ di permukaan GLES3 ini. */
class GlView(ctx: Context, private val onCommands: (String) -> Unit) : GLSurfaceView(ctx), UiSink {
    @Volatile private var surfaceReady = false
    @Volatile private var dark = false

    init {
        setEGLContextClientVersion(3)
        setEGLConfigChooser(8, 8, 8, 8, 0, 0)
        preserveEGLContextOnPause = true
        setRenderer(Rend())
        renderMode = RENDERMODE_WHEN_DIRTY
        isFocusable = true
        ViewCompat.setOnApplyWindowInsetsListener(this) { _, ins ->
            val i = ins.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            val l = i.left.toFloat(); val t = i.top.toFloat(); val r = i.right.toFloat(); val b = i.bottom.toFloat()
            queueEvent { Native.setInsets(l, t, r, b) }
            requestRender()
            ins
        }
    }

    /** Muat gambar latar dari assets/img (urutan slot sama dengan enum IMG_* di C++). */
    fun loadImages(am: AssetManager) {
        if (synchronized(images) { images.isNotEmpty() }) { queueEvent { sendImages() }; requestRender(); return }
        val names = listOf("bgMode", "bgGame", "bgSet", "av0", "av1", "av2", "av3", "avS")
        val out = ArrayList<Img>()
        for ((slot, n) in names.withIndex()) {
            try {
                val o = BitmapFactory.Options()
                o.inPreferredConfig = Bitmap.Config.ARGB_8888
                o.inScaled = false
                val bmp = am.open("img/$n.webp").use { BitmapFactory.decodeStream(it, null, o) } ?: continue
                val buf = ByteBuffer.allocateDirect(bmp.width * bmp.height * 4).order(ByteOrder.nativeOrder())
                bmp.copyPixelsToBuffer(buf)
                buf.rewind()
                out.add(Img(slot, bmp.width, bmp.height, buf))
                bmp.recycle()
            } catch (_: Throwable) { }
        }
        synchronized(images) { images.clear(); images.addAll(out) }
        queueEvent { sendImages() }
        requestRender()
    }

    private fun sendImages() {
        if (!surfaceReady) return
        synchronized(images) { for (i in images) { i.buf.rewind(); Native.setImage(i.slot, i.w, i.h, i.buf) } }
    }

    /** Sudah ada ikon game ini di cache (tidak perlu dimuat ulang dari PackageManager). */
    override fun hasGameIcon(pkg: String): Boolean = synchronized(icons) { icons.containsKey(pkg) }

    /** Ikon asli game terpasang untuk kartu Game. Disimpan supaya dikirim ulang bila permukaan GL dibuat ulang. */
    override fun setGameIcon(pkg: String, bmp: Bitmap) {
        val buf = ByteBuffer.allocateDirect(bmp.width * bmp.height * 4).order(ByteOrder.nativeOrder())
        bmp.copyPixelsToBuffer(buf)
        buf.rewind()
        val ic = Icon(bmp.width, bmp.height, buf)
        synchronized(icons) { icons[pkg] = ic }
        queueEvent { if (surfaceReady) Native.setGameIcon(pkg, ic.w, ic.h, ic.buf) }
        requestRender()
    }

    private fun sendIcons() {
        if (!surfaceReady) return
        synchronized(icons) { for ((k, i) in icons) { i.buf.rewind(); Native.setGameIcon(k, i.w, i.h, i.buf) } }
    }

    fun setDarkMode(d: Boolean) {
        dark = d
        queueEvent { Native.setDark(d) }
        requestRender()
    }

    /** Kirim teks status ke mesin (thread mana pun). */
    override fun pushText(text: String) {
        val b = text.toByteArray(Charsets.UTF_8)
        queueEvent { Native.push(b) }
        requestRender()
    }

    fun goTab(tab: Int) { queueEvent { Native.gotoTab(tab) }; requestRender() }

    /** Tombol kembali: true bila mesin memakainya (menutup sheet). Dipanggil dari thread utama. */
    fun handleBack(): Boolean {
        val latch = java.util.concurrent.CountDownLatch(1)
        var used = false
        queueEvent { used = Native.back(); latch.countDown() }
        requestRender()
        return try { latch.await(300, java.util.concurrent.TimeUnit.MILLISECONDS) && used } catch (_: InterruptedException) { false }
    }

    override fun onTouchEvent(ev: MotionEvent): Boolean {
        val type = when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> 0
            MotionEvent.ACTION_MOVE -> 1
            MotionEvent.ACTION_UP -> 2
            MotionEvent.ACTION_CANCEL -> 3
            else -> return true
        }
        if (type == 1) {
            for (h in 0 until ev.historySize) {
                val hx = ev.getHistoricalX(h); val hy = ev.getHistoricalY(h)
                val ht = ev.getHistoricalEventTime(h) * 1_000_000L
                queueEvent { Native.touch(1, hx, hy, ht) }
            }
        }
        val x = ev.x; val y = ev.y; val t = ev.eventTime * 1_000_000L
        queueEvent { Native.touch(type, x, y, t) }
        requestRender()
        return true
    }

    private inner class Rend : GLSurfaceView.Renderer {
        override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) {
            surfaceReady = Native.surfaceCreated(context.assets)
            Native.setDark(dark)
            sendImages()
            sendIcons()
        }

        override fun onSurfaceChanged(gl: GL10?, w: Int, h: Int) { Native.surfaceChanged(w, h) }

        override fun onDrawFrame(gl: GL10?) {
            val want = Native.drawFrame(System.nanoTime())
            val raw = Native.pollCmds()
            if (raw.isNotEmpty()) {
                val s = String(raw, Charsets.UTF_8)
                post { onCommands(s) }
            }
            if (want >= 2) requestRender() else if (want == 1) postDelayed({ requestRender() }, 33L)
        }
    }
}
