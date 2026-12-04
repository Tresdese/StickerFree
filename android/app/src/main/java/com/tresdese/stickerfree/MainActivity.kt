package com.tresdese.stickerfree

import android.app.NativeActivity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import java.io.File

/**
 * Pegamento mínimo con Android. La interfaz y toda la lógica están en Rust (libstickerfree.so);
 * aquí solo se abre el selector de fotos y se pide a WhatsApp que añada un paquete.
 */
class MainActivity : NativeActivity() {
    companion object {
        // NativeActivity carga la biblioteca con dlopen; esta carga registra los métodos `external`.
        init { System.loadLibrary("stickerfree") }

        private const val PICK_PHOTOS = 1
        private const val ADD_PACK = 2
        private const val MAX_SIDE = 1024
    }

    private external fun nativeOnPhotos(paths: Array<String>)
    private external fun nativeOnWhatsApp(status: String, message: String)

    private var addingId = ""

    /** Llamado desde Rust. */
    fun pickPhotos() = runOnUiThread {
        val intent = if (Build.VERSION.SDK_INT >= 33) {
            Intent(MediaStore.ACTION_PICK_IMAGES)
                .putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, MediaStore.getPickImagesMaxLimit())
        } else {
            Intent(Intent.ACTION_GET_CONTENT).setType("image/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        startActivityForResult(intent, PICK_PHOTOS)
    }

    /** Llamado desde Rust cuando los archivos del paquete ya están completos. */
    fun addToWhatsApp(id: String, name: String) = runOnUiThread {
        addingId = id
        val intent = Intent("com.whatsapp.intent.action.ENABLE_STICKER_PACK")
            .putExtra("sticker_pack_id", id)
            .putExtra("sticker_pack_authority", StickerProvider.authority(this))
            .putExtra("sticker_pack_name", name)
        try {
            startActivityForResult(intent, ADD_PACK)
        } catch (e: ActivityNotFoundException) {
            nativeOnWhatsApp("none", "")
        }
    }

    @Deprecated("NativeActivity no ofrece la API de resultados de AndroidX")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            PICK_PHOTOS -> {
                val uris = mutableListOf<Uri>()
                if (resultCode == RESULT_OK && data != null) {
                    val clip = data.clipData
                    if (clip != null) for (i in 0 until clip.itemCount) uris += clip.getItemAt(i).uri
                    else data.data?.let { uris += it }
                }
                // Decodificar fotos grandes fuera del hilo principal.
                Thread {
                    val paths = uris.mapIndexedNotNull { i, uri -> importPhoto(uri, i) }
                    nativeOnPhotos(paths.toTypedArray())
                }.start()
            }
            ADD_PACK -> {
                val error = data?.getStringExtra("validation_error")
                when {
                    resultCode == RESULT_OK -> nativeOnWhatsApp(if (isAdded(addingId)) "ok" else "unverified", "")
                    error != null -> nativeOnWhatsApp("error", error)
                    else -> nativeOnWhatsApp("cancel", "")
                }
            }
        }
    }

    /** Copia la foto como PNG (como mucho 1024 px, orientación corregida) en la carpeta privada. */
    private fun importPhoto(uri: Uri, n: Int): String? = try {
        val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(contentResolver, uri)) { decoder, info, _ ->
            val side = maxOf(info.size.width, info.size.height)
            if (side > MAX_SIDE) {
                decoder.setTargetSize(info.size.width * MAX_SIDE / side, info.size.height * MAX_SIDE / side)
            }
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
        val dir = File(filesDir, "import").apply { mkdirs() }
        val file = File(dir, "${System.nanoTime()}_$n.png")
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        file.path
    } catch (e: Exception) {
        null
    }

    /** Solo se informa «Añadido» si WhatsApp lo confirma. */
    private fun isAdded(id: String): Boolean = listOf("com.whatsapp", "com.whatsapp.w4b").any { pkg ->
        try {
            val uri = Uri.parse("content://$pkg.provider.sticker_whitelist_check/is_whitelisted").buildUpon()
                .appendQueryParameter("authority", StickerProvider.authority(this))
                .appendQueryParameter("identifier", id)
                .build()
            contentResolver.query(uri, null, null, null, null)?.use {
                it.moveToFirst() && it.getInt(it.getColumnIndexOrThrow("result")) == 1
            } ?: false
        } catch (e: Exception) {
            false
        }
    }
}
