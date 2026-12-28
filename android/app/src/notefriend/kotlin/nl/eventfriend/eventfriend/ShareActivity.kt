package nl.eventfriend.eventfriend

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.widget.Toast
import org.json.JSONObject
import java.io.File
import java.util.UUID
import kotlin.concurrent.thread

/**
 * Doel voor "Delen" vanuit andere apps. Heeft zelf geen beeld: zet de inhoud
 * in ShareInbox en haalt daarna NoteFriend naar voren.
 *
 * Een los tussenscherm, omdat Android een deelactie in de taak van de andere
 * app start. MainActivity zou dan een tweede keer draaien naast de eerste, met
 * dezelfde opslag open. Het lezen gebeurt hier, want de toestemming voor de
 * foto's vervalt zodra dit scherm sluit.
 */
class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val dir = File(ShareInbox.root(this), UUID.randomUUID().toString())
        thread {
            val ok = try {
                save(dir)
            } catch (e: Throwable) { // ook: te weinig geheugen
                false
            }
            runOnUiThread {
                if (!ok || isFinishing) {
                    dir.deleteRecursively()
                    if (!ok) Toast.makeText(this, "Dit kan NoteFriend niet bewaren", Toast.LENGTH_LONG).show()
                } else {
                    // Zelfde start als het app-icoon, dus altijd dezelfde taak.
                    startActivity(
                        packageManager.getLaunchIntentForPackage(packageName)!!
                            .putExtra(ShareInbox.EXTRA, true)
                            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    )
                }
                finish()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun streams(): List<Uri> = when (intent.action) {
        Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
        Intent.ACTION_SEND_MULTIPLE ->
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.filterNotNull() ?: emptyList()
        else -> emptyList()
    }.filter {
        // Alleen wat de andere app echt deelt, nooit eigen bestanden.
        it.scheme == "content" && it.authority?.startsWith(packageName) != true
    }

    private fun save(dir: File): Boolean {
        dir.mkdirs()
        val uris = streams()
        var text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.trim() ?: ""
        val title = intent.getCharSequenceExtra(Intent.EXTRA_SUBJECT)?.toString()?.trim() ?: ""
        var images = 0
        var failed = 0
        if (intent.type?.startsWith("text/") == true) {
            // Een tekstbestand in plaats van losse tekst.
            if (text.isEmpty() && uris.isNotEmpty()) {
                contentResolver.openInputStream(uris[0])?.use { s ->
                    val buffer = ByteArray(200_000)
                    var n = 0
                    while (n < buffer.size) {
                        val r = s.read(buffer, n, buffer.size - n)
                        if (r < 0) break
                        n += r
                    }
                    text = String(buffer, 0, n, Charsets.UTF_8).trim()
                }
            }
        } else {
            for (uri in uris.take(MAX_IMAGES)) {
                try {
                    val bitmap = read(uri)
                    File(dir, "$images.jpg").outputStream().use {
                        check(onWhite(bitmap).compress(Bitmap.CompressFormat.JPEG, 80, it))
                    }
                    images++
                } catch (e: Throwable) {
                    failed++
                }
            }
            failed += maxOf(0, uris.size - MAX_IMAGES)
        }
        if (text.isEmpty() && title.isEmpty() && images == 0) return false
        val meta = JSONObject()
            .put("title", title).put("text", text).put("images", images).put("failed", failed)
        // Als laatste en in één keer: pas dan telt de map mee.
        val tmp = File(dir, "meta.tmp")
        tmp.writeText(meta.toString())
        return tmp.renameTo(File(dir, ShareInbox.META))
    }

    /** Zelfde formaat als foto's die je in de app kiest: hooguit 1800 breed. */
    private fun read(uri: Uri): Bitmap {
        if (Build.VERSION.SDK_INT >= 28) {
            return ImageDecoder.decodeBitmap(ImageDecoder.createSource(contentResolver, uri)) { d, info, _ ->
                d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                val w = info.size.width
                if (w > MAX_WIDTH) d.setTargetSize(MAX_WIDTH, maxOf(1, (info.size.height.toLong() * MAX_WIDTH / w).toInt()))
            }
        }
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        contentResolver.openInputStream(uri)!!.use { BitmapFactory.decodeStream(it, null, options) }
        options.inJustDecodeBounds = false
        options.inSampleSize = 1
        while (options.outWidth / (options.inSampleSize * 2) >= MAX_WIDTH) options.inSampleSize *= 2
        val raw = contentResolver.openInputStream(uri)!!.use { BitmapFactory.decodeStream(it, null, options) }!!
        val degrees = try {
            contentResolver.openInputStream(uri)!!.use {
                when (ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                    ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                    ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                    else -> 0f
                }
            }
        } catch (e: Exception) {
            0f
        }
        val width = if (degrees % 180f == 0f) raw.width else raw.height
        val scale = minOf(1f, MAX_WIDTH.toFloat() / width)
        if (degrees == 0f && scale == 1f) return raw
        val matrix = Matrix().apply { postScale(scale, scale); postRotate(degrees) }
        return Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true)
    }

    /** JPEG kent geen doorzichtigheid: anders wordt een schermafbeelding zwart. */
    private fun onWhite(b: Bitmap): Bitmap {
        if (!b.hasAlpha()) return b
        val out = Bitmap.createBitmap(b.width, b.height, Bitmap.Config.ARGB_8888)
        Canvas(out).apply { drawColor(Color.WHITE); drawBitmap(b, 0f, 0f, null) }
        return out
    }

    private companion object {
        const val MAX_WIDTH = 1800
        const val MAX_IMAGES = 20
    }
}
