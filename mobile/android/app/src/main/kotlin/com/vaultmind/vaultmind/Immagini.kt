package com.vaultmind.vaultmind

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorSpace
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.Rect
import android.graphics.RectF
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.RandomAccessFile
import java.nio.channels.FileChannel
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Le immagini per il backup dentro una foto (`lib/foto.dart`): da file a pixel
 * RGBA, e da pixel a JPG.
 *
 * Qui e non in Dart perche' `dart:ui` decodifica sulla scheda grafica, e una
 * foto piu' larga di quanto quella sa tenere la restituisce rimpicciolita
 * senza dirlo: nel nostro caso, un backup che non si legge piu'.
 *
 * I pixel passano a Dart in un file della cache, mappato in memoria: 49 MB per
 * una foto normale, che sul canale diventerebbero tre copie nello heap di
 * Java, che non le tiene.
 */
object Immagini {

    /** Una foto da 50 megapixel ne pesa una ventina: oltre non e' una foto. */
    private const val MASSIMO = 64L * 1024 * 1024

    /** Le nostre arrivano a 6048: oltre, i pixel sono solo memoria sprecata. */
    private const val LATO_LETTURA = 8192

    class TroppoGrande : Exception()

    /** Il posto da cui arriva non risponde (un cloud senza rete, un permesso
     *  negato): il file puo' essere buonissimo, e va detto. */
    class NonLeggibile(causa: Exception) : Exception(causa.message, causa)

    /** Sul telefono non c'e' piu' posto. */
    class Spazio(causa: Exception? = null) : Exception(causa?.message, causa)

    /** La cartella di lavoro, vuota e col nome nuovo: chi esce e rientra
     *  subito non deve trovarsi i pixel di un lavoro lasciato a meta'. Dentro
     *  la cache, che non finisce in un backup di Android ne' nel FileProvider. */
    fun cartella(c: Context): File {
        val tutte = File(c.cacheDir, "foto")
        tutte.deleteRecursively()
        return File(tutte, "${System.nanoTime()}").apply { mkdirs() }
    }

    /** I byte del file com'e': ricomprimerlo cancellerebbe il backup. */
    fun copia(da: InputStream, a: File) {
        var tutto = 0L
        a.outputStream().use { fuori ->
            val pezzo = ByteArray(64 * 1024)
            while (true) {
                val n = try { da.read(pezzo) } catch (e: Exception) { throw NonLeggibile(e) }
                if (n < 0) break
                tutto += n
                if (tutto > MASSIMO) throw TroppoGrande()
                try { fuori.write(pezzo, 0, n) } catch (e: IOException) { throw Spazio(e) }
            }
        }
    }

    /** Larghezza e altezza come si vede a schermo, cioe' gia' raddrizzata. */
    fun misure(f: File): List<Int> {
        if (Build.VERSION.SDK_INT >= 28) {
            // Un solo pixel: interessa la misura, e che si apra davvero.
            var m = listOf(0, 0)
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(f)) { d, info, _ ->
                m = listOf(info.size.width, info.size.height)
                d.setTargetSize(1, 1)
                d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                d.setOnPartialImageListener { true }
            }.recycle()
            return m
        }
        val o = misura(f)
        return if (giro(f).second) listOf(o.outHeight, o.outWidth)
        else listOf(o.outWidth, o.outHeight)
    }

    /**
     * Decodifica [da] e scrive i pixel RGBA in [a]. Con [w] e [h] la foto
     * riempie quella misura e quello che avanza si ritaglia; con 0 resta della
     * misura che ha, che e' quello che serve per rileggere un backup.
     */
    fun pixel(da: File, a: File, w: Int, h: Int): List<Int> {
        val b = if (Build.VERSION.SDK_INT >= 28) moderna(da, w, h) else antica(da, w, h)
        try {
            val byte = b.width.toLong() * b.height * 4
            check(b.rowBytes == b.width * 4)
            RandomAccessFile(a, "rw").use {
                // Il posto si prenota davvero: un file solo allungato e poi
                // mappato, a disco pieno, non da' un errore ma chiude l'app.
                try {
                    Os.posix_fallocate(it.fd, 0, byte)
                } catch (e: ErrnoException) {
                    if (e.errno == OsConstants.ENOSPC) throw Spazio(e)
                    it.setLength(byte)
                }
                b.copyPixelsToBuffer(it.channel.map(FileChannel.MapMode.READ_WRITE, 0, byte))
            }
            return listOf(b.width, b.height)
        } finally {
            b.recycle()
        }
    }

    /** I pixel di [da] in un JPG. I pixel sono opachi, quindi la
     *  premoltiplicazione dell'alfa non li tocca. */
    fun jpeg(da: File, w: Int, h: Int, a: File) {
        val b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        try {
            b.setHasAlpha(false)
            RandomAccessFile(da, "rw").use {
                check(it.length() == w.toLong() * h * 4)
                b.copyPixelsFromBuffer(
                    it.channel.map(FileChannel.MapMode.READ_WRITE, 0, it.length()))
            }
            // `compress` non dice perche' non ce l'ha fatta: a questo punto i
            // pixel ci sono, quindi e' la scrittura.
            val ok = a.outputStream().use { b.compress(Bitmap.CompressFormat.JPEG, 95, it) }
            if (!ok) throw Spazio()
        } finally {
            b.recycle()
        }
    }

    /** Vero se dentro [uri] c'e' proprio [f], riletto da la'. */
    fun uguali(c: Context, uri: Uri, f: File): Boolean =
        c.contentResolver.openInputStream(uri)!!.buffered().use { la ->
            f.inputStream().buffered().use { qui ->
                var stessi = true
                while (stessi) {
                    val x = qui.read()
                    stessi = x == la.read()
                    if (x < 0) break
                }
                stessi
            }
        }

    // ------------------------------------------------ Android 9 e successivi

    /** `ImageDecoder` raddrizza da solo secondo l'EXIF (HEIC compreso), porta
     *  in sRGB e rimpicciolisce mentre decodifica. */
    @androidx.annotation.RequiresApi(28)
    private fun moderna(f: File, w: Int, h: Int): Bitmap {
        val b = ImageDecoder.decodeBitmap(ImageDecoder.createSource(f)) { d, info, _ ->
            val iw = info.size.width
            val ih = info.size.height
            d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            d.isMutableRequired = true
            d.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
            // Un file tagliato a meta' si apre lo stesso, col fondo grigio: a
            // dire che il backup e' rovinato ci pensa chi lo legge.
            d.setOnPartialImageListener { true }
            if (w > 0) {
                val k = max(w.toDouble() / iw, h.toDouble() / ih)
                val tw = max(w, (iw * k).roundToInt())
                val th = max(h, (ih * k).roundToInt())
                d.setTargetSize(tw, th)
                val x = (tw - w) / 2
                val y = (th - h) / 2
                d.crop = Rect(x, y, x + w, y + h)
            } else {
                d.setTargetSampleSize(riduzione(max(iw, ih), LATO_LETTURA))
            }
        }
        // Le foto a 10 bit escono in un altro formato.
        val piatta = if (b.config == Bitmap.Config.ARGB_8888) b
        else b.copy(Bitmap.Config.ARGB_8888, true).also { b.recycle() }
        return suBianco(piatta)
    }

    /** Un PNG trasparente, senza, diventerebbe nero dove non c'e' niente. */
    private fun suBianco(b: Bitmap): Bitmap {
        if (b.hasAlpha()) Canvas(b).drawColor(Color.WHITE, PorterDuff.Mode.DST_OVER)
        return b
    }

    // ------------------------------------------------------- Android 7 e 8

    private fun misura(f: File) = BitmapFactory.Options().apply {
        inJustDecodeBounds = true
        BitmapFactory.decodeFile(f.path, this)
        if (outWidth <= 0 || outHeight <= 0) throw IllegalArgumentException("non e' un'immagine")
    }

    /** La piu' piccola potenza di due che porta [lato] entro [tetto]. */
    private fun riduzione(lato: Int, tetto: Int): Int {
        var s = 1
        while (lato / s > tetto) s *= 2
        return s
    }

    /** La trasformazione dell'EXIF, e se scambia larghezza e altezza. */
    private fun giro(f: File): Pair<Matrix, Boolean> {
        val o = try {
            ExifInterface(f.path).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)
        } catch (e: Exception) {
            1
        }
        val m = Matrix()
        when (o) {
            2 -> m.setScale(-1f, 1f)
            3 -> m.setRotate(180f)
            4 -> m.setScale(1f, -1f)
            5 -> { m.setRotate(90f); m.postScale(-1f, 1f) }
            6 -> m.setRotate(90f)
            7 -> { m.setRotate(-90f); m.postScale(-1f, 1f) }
            8 -> m.setRotate(-90f)
        }
        return Pair(m, o in 5..8)
    }

    private fun antica(f: File, w: Int, h: Int): Bitmap {
        val o = misura(f)
        val (m, scambia) = giro(f)
        val lungo = max(o.outWidth, o.outHeight)
        val opzioni = BitmapFactory.Options().apply {
            inSampleSize = riduzione(lungo, if (w > 0) max(w, h) * 2 - 1 else LATO_LETTURA)
            inPreferredConfig = Bitmap.Config.ARGB_8888
            if (Build.VERSION.SDK_INT >= 26)
                inPreferredColorSpace = ColorSpace.get(ColorSpace.Named.SRGB)
        }
        val b = BitmapFactory.decodeFile(f.path, opzioni)
            ?: throw IllegalArgumentException("non e' un'immagine")
        val bw = if (scambia) b.height else b.width
        val bh = if (scambia) b.width else b.height
        val fw = if (w > 0) w else bw
        val fh = if (w > 0) h else bh
        // Il riquadro girato torna con l'angolo in 0,0, poi si allarga fino a
        // coprire e si centra.
        val r = RectF(0f, 0f, b.width.toFloat(), b.height.toFloat())
        m.mapRect(r)
        m.postTranslate(-r.left, -r.top)
        val k = max(fw.toFloat() / bw, fh.toFloat() / bh)
        m.postScale(k, k)
        m.postTranslate((fw - bw * k) / 2, (fh - bh * k) / 2)
        try {
            val fuori = Bitmap.createBitmap(fw, fh, Bitmap.Config.ARGB_8888)
            Canvas(fuori).apply {
                drawColor(Color.WHITE)
                // Senza filtro quando i pixel restano quelli: rileggendo un
                // backup non se ne deve muovere nessuno.
                drawBitmap(b, m, if (w > 0) Paint(Paint.FILTER_BITMAP_FLAG) else null)
            }
            return fuori
        } finally {
            b.recycle()
        }
    }
}
