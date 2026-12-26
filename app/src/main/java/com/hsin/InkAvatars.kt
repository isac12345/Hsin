package com.hsin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.DashPathEffect
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader

/**
 * Gambar Hsin untuk orb dan panel melayang (aset yang sama dengan aplikasi: av0..av3 per beban, avS untuk Suhsin).
 * Dibaca sekali dari assets lalu disimpan. Bila gambar tidak ada, yang digambar hanya cakram tinta dengan cincin.
 * Hanya dipakai dari thread UI.
 */
internal object InkAvatars {
    private val bmps = arrayOfNulls<Bitmap>(5)
    private val tried = BooleanArray(5)
    private val p = Paint(Paint.ANTI_ALIAS_FLAG)
    private val clip = Path()
    private val src = Rect()
    private val dst = RectF()
    private var scrimH = -1f
    private var scrim: LinearGradient? = null
    private const val BONE = 0xFFEBE7DC.toInt()

    private fun get(ctx: Context, i: Int): Bitmap? {
        if (!tried[i]) {
            tried[i] = true
            val n = if (i == 4) "avS" else "av$i"
            bmps[i] = try {
                val o = BitmapFactory.Options()
                o.inJustDecodeBounds = true
                ctx.assets.open("img/$n.webp").use { BitmapFactory.decodeStream(it, null, o) }
                var s = 1
                while (o.outWidth / (s * 2) >= 192) s *= 2
                val o2 = BitmapFactory.Options()
                o2.inSampleSize = s
                o2.inPreferredConfig = Bitmap.Config.ARGB_8888
                ctx.assets.open("img/$n.webp").use { BitmapFactory.decodeStream(it, null, o2) }
            } catch (_: Throwable) { null }
        }
        return bmps[i]
    }

    /** idx: -1 tidak beradaptasi (pudar), 0..3 beban, 4 Suhsin. dashed: FPS rendah (cincin putus-putus). */
    fun draw(ctx: Context, c: Canvas, cx: Float, cy: Float, r: Float, idx: Int, dashed: Boolean, hair: Float, rings: Boolean = true) {
        p.reset(); p.isAntiAlias = true
        p.style = Paint.Style.FILL
        p.color = 0xFF0E0E0E.toInt()
        c.drawCircle(cx, cy, r, p)
        val bmp = get(ctx, idx.coerceIn(0, 4))
        if (bmp != null) {
            clip.reset()
            clip.addCircle(cx, cy, r - hair * 2f, Path.Direction.CW)
            c.save()
            c.clipPath(clip)
            val sq = Math.min(bmp.width, bmp.height)
            src.set((bmp.width - sq) / 2, (bmp.height - sq) / 2, (bmp.width + sq) / 2, (bmp.height + sq) / 2)
            dst.set(cx - r, cy - r, cx + r, cy + r)
            p.alpha = if (idx < 0) 150 else 255
            c.drawBitmap(bmp, src, dst, p)
            p.alpha = 255
            // bayangan tinta di bawah supaya angka FPS terbaca di atas gambar apa pun
            if (scrim == null || scrimH != r) {
                scrimH = r
                scrim = LinearGradient(0f, 0.15f * r, 0f, r, 0x00000000, 0xD8000000.toInt(), Shader.TileMode.CLAMP)
            }
            c.save()
            c.translate(cx, cy)
            p.shader = scrim
            c.drawRect(-r, 0.15f * r, r, r, p)
            p.shader = null
            c.restore()
            c.restore()
        }
        p.style = Paint.Style.STROKE
        p.color = BONE
        p.strokeWidth = if (idx == 4 && rings) hair * 3.2f else hair * 2f
        if (dashed) p.pathEffect = DashPathEffect(floatArrayOf(hair * 5f, hair * 4f), 0f)
        c.drawCircle(cx, cy, r - hair, p)
        p.pathEffect = null
        if (idx == 4 && rings) {   // Suhsin: cincin kedua yang tipis
            p.strokeWidth = hair
            c.drawCircle(cx, cy, r - hair * 6f, p)
        }
    }

    private val medal = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val shaders = arrayOfNulls<android.graphics.BitmapShader>(5)
    private val matrix = android.graphics.Matrix()

    /** Orb "Medali": gambar mengisi penuh lingkaran (diperbesar 14% supaya sapuan kuasnya pas di tepi). Tepi halus lewat shader. */
    fun drawMedal(ctx: Context, c: Canvas, cx: Float, cy: Float, r: Float, idx: Int, alpha: Int) {
        val i = idx.coerceIn(0, 4)
        val bmp = get(ctx, i)
        medal.shader = null
        medal.color = BONE
        medal.alpha = alpha
        c.drawCircle(cx, cy, r, medal)
        if (bmp == null) return
        val sh = shaders[i] ?: android.graphics.BitmapShader(bmp, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).also { shaders[i] = it }
        val k = 2f * r * 1.14f / Math.min(bmp.width, bmp.height)
        matrix.setScale(k, k)
        matrix.postTranslate(cx - bmp.width * k / 2f, cy - bmp.height * k / 2f)
        sh.setLocalMatrix(matrix)
        medal.shader = sh
        medal.alpha = if (idx < 0) alpha * 3 / 5 else alpha
        c.drawCircle(cx, cy, r, medal)
        medal.shader = null
    }
}
