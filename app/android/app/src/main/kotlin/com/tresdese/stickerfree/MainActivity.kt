package com.tresdese.stickerfree

import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.tresdese.stickerfree/platform"
        private const val PICK_PHOTOS = 1
        private const val ADD_PACK = 2
        private const val MAX_SIDE = 1024
        private const val TAG = "StickerFree"
    }

    private var pendingPick: MethodChannel.Result? = null
    private var pendingWhatsApp: MethodChannel.Result? = null
    private var addingId: String = ""

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDataDir" -> result.success(filesDir.path)
                    "pickPhotos" -> startPickPhotos(result)
                    "addToWhatsApp" -> {
                        val id = call.argument<String>("id") ?: ""
                        val name = call.argument<String>("name") ?: ""
                        startAddToWhatsApp(id, name, result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startPickPhotos(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("BUSY", "Ya hay un selector abierto", null)
            return
        }
        pendingPick = result
        val intent = if (Build.VERSION.SDK_INT >= 33) {
            Intent(MediaStore.ACTION_PICK_IMAGES)
                .setType("image/*")
                .putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, MediaStore.getPickImagesMaxLimit())
        } else {
            Intent(Intent.ACTION_GET_CONTENT)
                .setType("image/*")
                .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, PICK_PHOTOS)
        } catch (e: ActivityNotFoundException) {
            pendingPick = null
            result.error("NO_PICKER", "No se encontró un selector de fotos en este dispositivo", null)
        }
    }

    private fun startAddToWhatsApp(id: String, name: String, result: MethodChannel.Result) {
        if (pendingWhatsApp != null) {
            result.error("BUSY", "Ya hay una importación en curso", null)
            return
        }
        pendingWhatsApp = result
        addingId = id
        val intent = Intent("com.whatsapp.intent.action.ENABLE_STICKER_PACK")
            .putExtra("sticker_pack_id", id)
            .putExtra("sticker_pack_authority", StickerProvider.authority(this))
            .putExtra("sticker_pack_name", name)
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, ADD_PACK)
        } catch (e: ActivityNotFoundException) {
            pendingWhatsApp = null
            result.success(mapOf("status" to "none", "message" to ""))
        }
    }

    @Deprecated("FlutterActivity delegates activity results here")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            PICK_PHOTOS -> {
                val callback = pendingPick ?: return
                pendingPick = null
                val uris = mutableListOf<Uri>()
                if (resultCode == RESULT_OK && data != null) {
                    val clip = data.clipData
                    if (clip != null) {
                        for (i in 0 until clip.itemCount) uris += clip.getItemAt(i).uri
                    } else {
                        data.data?.let { uris += it }
                    }
                }
                if (uris.isEmpty()) {
                    callback.success(mapOf("paths" to emptyList<String>(), "failed" to 0))
                    return
                }
                Thread {
                    val paths = mutableListOf<String>()
                    var failed = 0
                    uris.forEachIndexed { i, uri ->
                        val p = importPhoto(uri, i)
                        if (p != null) paths += p else failed++
                    }
                    runOnUiThread {
                        callback.success(mapOf("paths" to paths, "failed" to failed))
                    }
                }.start()
            }
            ADD_PACK -> {
                val callback = pendingWhatsApp ?: return
                pendingWhatsApp = null
                val error = data?.getStringExtra("validation_error")
                val resp = when {
                    resultCode == RESULT_OK -> {
                        val added = isAdded(addingId)
                        mapOf("status" to if (added) "ok" else "unverified", "message" to "")
                    }
                    error != null -> mapOf("status" to "error", "message" to error)
                    else -> mapOf("status" to "cancel", "message" to "")
                }
                callback.success(resp)
            }
        }
    }

    /** Copia la foto como PNG (máximo 1024 px, orientación corregida, conservando alfa). */
    private fun importPhoto(uri: Uri, n: Int): String? = try {
        val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(contentResolver, uri)) { decoder, info, _ ->
            val side = maxOf(info.size.width, info.size.height)
            if (side > MAX_SIDE) {
                val tw = maxOf(1, info.size.width * MAX_SIDE / side)
                val th = maxOf(1, info.size.height * MAX_SIDE / side)
                decoder.setTargetSize(tw, th)
            }
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
        val dir = File(filesDir, "import").apply { mkdirs() }
        val file = File(dir, "${System.nanoTime()}_$n.png")
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        file.path
    } catch (e: Exception) {
        Log.w(TAG, "No se pudo importar una foto", e)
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
