package com.tresdese.stickerfree

import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.tresdese.stickerfree/platform"
        private const val PICK_PHOTOS = 1
        private const val ADD_PACK = 2
        private const val EXPORT_BACKUP = 3
        private const val IMPORT_BACKUP = 4
        private const val MAX_SIDE = 1024
        private const val TAG = "StickerFree"
    }

    private var pendingPick: MethodChannel.Result? = null
    private var pendingWhatsApp: MethodChannel.Result? = null
    private var pendingBackup: MethodChannel.Result? = null
    private var addingId: String = ""
    @Volatile
    private var cancelExtract: Boolean = false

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
                    "videoFrame" -> {
                        val path = call.argument<String>("path") ?: ""
                        val timeMs = (call.argument<Number>("timeMs")?.toLong() ?: 0L)
                        Thread {
                            val bytes = readVideoFrame(path, timeMs)
                            runOnUiThread { result.success(bytes) }
                        }.start()
                    }
                    "extractVideo" -> {
                        val path = call.argument<String>("path") ?: ""
                        val startMs = (call.argument<Number>("startMs")?.toLong() ?: 0L)
                        val endMs = (call.argument<Number>("endMs")?.toLong() ?: 6000L)
                        Thread {
                            val outPath = extractVideoRange(path, startMs, endMs)
                            runOnUiThread { result.success(outPath) }
                        }.start()
                    }
                    "deleteTempFile" -> {
                        val path = call.argument<String>("path") ?: ""
                        deleteIfImportTemp(path)
                        result.success(null)
                    }
                    "cancelVideoExtract" -> {
                        cancelExtract = true
                        result.success(null)
                    }
                    "exportBackup" -> startExportBackup(result)
                    "pickBackup" -> startImportBackup(result)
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
            // Sin setType: permite elegir fotos, GIFs, WebP y videos en el selector nativo.
            Intent(MediaStore.ACTION_PICK_IMAGES)
                .putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, MediaStore.getPickImagesMaxLimit())
        } else {
            Intent(Intent.ACTION_GET_CONTENT)
                .setType("*/*")
                .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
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

    private fun startExportBackup(result: MethodChannel.Result) {
        if (pendingBackup != null) {
            result.error("BUSY", "Ya hay un respaldo en curso", null)
            return
        }
        pendingBackup = result
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/zip")
            .putExtra(Intent.EXTRA_TITLE, "StickerFree-respaldo.zip")
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, EXPORT_BACKUP)
        } catch (e: ActivityNotFoundException) {
            pendingBackup = null
            result.error("NO_PICKER", "No se pudo abrir el selector para guardar", null)
        }
    }

    private fun startImportBackup(result: MethodChannel.Result) {
        if (pendingBackup != null) {
            result.error("BUSY", "Ya hay una importación en curso", null)
            return
        }
        pendingBackup = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/zip")
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, IMPORT_BACKUP)
        } catch (e: ActivityNotFoundException) {
            pendingBackup = null
            result.error("NO_PICKER", "No se pudo abrir el selector de archivos", null)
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
                    callback.success(
                        mapOf(
                            "paths" to emptyList<String>(),
                            "failed" to 0,
                            "videos" to emptyList<Map<String, Any>>(),
                        ),
                    )
                    return
                }
                Thread {
                    val paths = mutableListOf<String>()
                    val videos = mutableListOf<Map<String, Any>>()
                    var failed = 0
                    uris.forEachIndexed { i, uri ->
                        when (val imported = importMedia(uri, i)) {
                            is ImportedMedia.Ready -> paths += imported.path
                            is ImportedMedia.LongVideo -> videos += mapOf(
                                "path" to imported.path,
                                "durationMs" to imported.durationMs,
                            )
                            null -> failed++
                        }
                    }
                    runOnUiThread {
                        callback.success(
                            mapOf(
                                "paths" to paths,
                                "failed" to failed,
                                "videos" to videos,
                            ),
                        )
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
            EXPORT_BACKUP -> {
                val callback = pendingBackup ?: return
                pendingBackup = null
                val uri = if (resultCode == RESULT_OK) data?.data else null
                if (uri == null) {
                    callback.success(false)
                    return
                }
                Thread {
                    val ok = writeBackupZip(uri)
                    runOnUiThread {
                        if (ok) callback.success(true)
                        else callback.error("EXPORT_ERR", "No se pudo crear el archivo de respaldo", null)
                    }
                }.start()
            }
            IMPORT_BACKUP -> {
                val callback = pendingBackup ?: return
                pendingBackup = null
                val uri = if (resultCode == RESULT_OK) data?.data else null
                if (uri == null) {
                    callback.success(null)
                    return
                }
                Thread {
                    val dir = extractBackupZip(uri)
                    runOnUiThread {
                        if (dir != null) callback.success(dir)
                        else callback.error("IMPORT_ERR", "No se pudo leer el archivo de respaldo", null)
                    }
                }.start()
            }
        }
    }

    private sealed class ImportedMedia {
        data class Ready(val path: String) : ImportedMedia()
        data class LongVideo(val path: String, val durationMs: Long) : ImportedMedia()
    }

    /**
     * Importa una foto (PNG ≤1024 px), GIF/WebP animado (copia cruda para Rust),
     * video corto ≤6 s (extrae fotogramas directo) o video largo >6 s (copia temporal para recortar).
     */
    private fun importMedia(uri: Uri, n: Int): ImportedMedia? = try {
        val dir = File(filesDir, "import").apply { mkdirs() }
        val mime = contentResolver.getType(uri)?.lowercase() ?: ""
        when {
            mime == "image/gif" || mime == "image/webp" -> {
                val ext = if (mime == "image/gif") "gif" else "webp"
                val file = File(dir, "${System.nanoTime()}_$n.$ext")
                contentResolver.openInputStream(uri)?.use { input ->
                    file.outputStream().use { input.copyTo(it) }
                } ?: return null
                ImportedMedia.Ready(file.path)
            }
            mime.startsWith("video/") -> stageVideo(uri, dir, n)
            else -> {
                val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(contentResolver, uri)) { decoder, info, _ ->
                    val side = maxOf(info.size.width, info.size.height)
                    if (side > MAX_SIDE) {
                        val tw = maxOf(1, info.size.width * MAX_SIDE / side)
                        val th = maxOf(1, info.size.height * MAX_SIDE / side)
                        decoder.setTargetSize(tw, th)
                    }
                    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                }
                val file = File(dir, "${System.nanoTime()}_$n.png")
                file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
                ImportedMedia.Ready(file.path)
            }
        }
    } catch (e: Exception) {
        Log.w(TAG, "No se pudo importar un archivo", e)
        null
    }

    private fun stageVideo(uri: Uri, importDir: File, n: Int): ImportedMedia? {
        val file = File(importDir, "src_${System.nanoTime()}_$n.mp4")
        contentResolver.openInputStream(uri)?.use { input ->
            file.outputStream().use { input.copyTo(it) }
        } ?: return null
        val retriever = MediaMetadataRetriever()
        val durMs = try {
            retriever.setDataSource(file.path)
            retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
        } catch (e: Exception) {
            Log.w(TAG, "No se pudo leer la duración del video", e)
            0L
        } finally {
            runCatching { retriever.release() }
        }
        if (durMs <= 0L) {
            file.delete()
            return null
        }
        if (durMs <= 6_000L) {
            val framesDir = extractVideoRange(file.path, 0L, durMs) ?: return null
            return ImportedMedia.Ready(framesDir)
        }
        return ImportedMedia.LongVideo(file.path, durMs)
    }

    private fun readVideoFrame(path: String, timeMs: Long): ByteArray? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(path)
            val bmp = retriever.getScaledFrameAtTime(
                timeMs * 1000L,
                MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                320,
                320,
            ) ?: return null
            val out = java.io.ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.JPEG, 80, out)
            bmp.recycle()
            out.toByteArray()
        } catch (e: Exception) {
            null
        } finally {
            runCatching { retriever.release() }
        }
    }

    private fun saveScaledFrameJpeg(bmp: Bitmap, outFile: File) {
        val side = maxOf(bmp.width, bmp.height)
        val scaled = if (side > 512) {
            val w = maxOf(1, bmp.width * 512 / side)
            val h = maxOf(1, bmp.height * 512 / side)
            Bitmap.createScaledBitmap(bmp, w, h, true)
        } else {
            bmp
        }
        outFile.outputStream().use { scaled.compress(Bitmap.CompressFormat.JPEG, 85, it) }
        if (scaled !== bmp) scaled.recycle()
    }

    private fun extractVideoRange(path: String, startMs: Long, endMs: Long): String? {
        cancelExtract = false
        val importDir = File(filesDir, "import").apply { mkdirs() }
        val outDir = File(importDir, "vid_${System.nanoTime()}").apply { mkdirs() }
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(path)
            val durMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: 0L
            val totalFrames = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)
                ?.toIntOrNull() ?: 0
            val safeStart = maxOf(0L, startMs)
            val clampedEnd = minOf(if (durMs > 0L) minOf(endMs, durMs) else endMs, safeStart + 6_000L)
            val spanMs = maxOf(1L, clampedEnd - safeStart)
            // 8 fps (máx. 48 fotogramas en 6 s): fluido para stickers, rápido de extraer y cabe en 500 KB.
            val targetFrames = maxOf(2, (spanMs / 125L).toInt().coerceAtMost(48))
            var idx = 0

            if (totalFrames > 0 && durMs > 0L) {
                // Decodificación secuencial por bloques (API 28+): evita re-decodificar desde el keyframe en cada frame.
                val startFrame = ((safeStart * totalFrames) / durMs).toInt().coerceIn(0, totalFrames - 1)
                val endFrame = ((clampedEnd * totalFrames) / durMs).toInt().coerceIn(startFrame + 1, totalFrames)
                val stride = maxOf(1, (endFrame - startFrame) / targetFrames)
                var pos = startFrame
                while (pos < endFrame && idx < 60 && !cancelExtract) {
                    val count = minOf(12, endFrame - pos)
                    val chunk = retriever.getFramesAtIndex(pos, count)
                    for (i in chunk.indices) {
                        val bmp = chunk[i]
                        if (!cancelExtract && (pos + i - startFrame) % stride == 0 && idx < 60) {
                            saveScaledFrameJpeg(bmp, File(outDir, String.format("%04d.jpg", idx)))
                            idx++
                        }
                        bmp.recycle()
                    }
                    pos += count
                }
            } else {
                // Respaldo si el contenedor no reporta el conteo de fotogramas.
                val stepMs = maxOf(125L, spanMs / targetFrames)
                var tMs = safeStart
                while (tMs < clampedEnd && idx < 60 && !cancelExtract) {
                    val bmp = retriever.getScaledFrameAtTime(
                        tMs * 1000L,
                        MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                        512,
                        512,
                    )
                    if (bmp != null) {
                        if (!cancelExtract) {
                            saveScaledFrameJpeg(bmp, File(outDir, String.format("%04d.jpg", idx)))
                            idx++
                        }
                        bmp.recycle()
                    }
                    tMs += stepMs
                }
            }

            if (cancelExtract || idx == 0) {
                outDir.deleteRecursively()
                null
            } else {
                val delayMs = (spanMs / idx).coerceIn(50L, 500L)
                File(outDir, "delay.txt").writeText(delayMs.toString())
                outDir.path
            }
        } catch (e: Exception) {
            Log.w(TAG, "No se pudieron extraer fotogramas del video", e)
            outDir.deleteRecursively()
            null
        } finally {
            runCatching { retriever.release() }
            deleteIfImportTemp(path)
        }
    }

    private fun writeBackupZip(uri: Uri): Boolean = try {
        contentResolver.openOutputStream(uri)?.use { os ->
            ZipOutputStream(os).use { zos ->
                fun addFile(file: File, entryName: String) {
                    if (!file.isFile) return
                    zos.putNextEntry(ZipEntry(entryName))
                    file.inputStream().use { it.copyTo(zos) }
                    zos.closeEntry()
                }
                addFile(File(filesDir, "library.json"), "library.json")
                for (sub in listOf("photos", "thumbs")) {
                    val folder = File(filesDir, sub)
                    folder.listFiles()?.forEach { f ->
                        if (f.isFile) addFile(f, "$sub/${f.name}")
                    }
                }
            }
        } ?: return false
        true
    } catch (e: Exception) {
        Log.w(TAG, "Error al exportar respaldo", e)
        false
    }

    private fun extractBackupZip(uri: Uri): String? {
        val importDir = File(filesDir, "import").apply { mkdirs() }
        val outDir = File(importDir, "backup_${System.nanoTime()}").apply { mkdirs() }
        return try {
            val rootCanon = outDir.canonicalFile
            contentResolver.openInputStream(uri)?.use { ins ->
                ZipInputStream(ins).use { zis ->
                    var entry = zis.nextEntry
                    while (entry != null) {
                        val name = entry.name
                        val allowed = name == "library.json" ||
                            name.startsWith("photos/") ||
                            name.startsWith("thumbs/")
                        if (!entry.isDirectory && allowed && !name.contains("..")) {
                            val target = File(rootCanon, name).canonicalFile
                            if (target.path.startsWith(rootCanon.path + File.separator)) {
                                target.parentFile?.mkdirs()
                                target.outputStream().use { zis.copyTo(it) }
                            }
                        }
                        zis.closeEntry()
                        entry = zis.nextEntry
                    }
                }
            } ?: run {
                outDir.deleteRecursively()
                return null
            }
            outDir.path
        } catch (e: Exception) {
            Log.w(TAG, "Error al leer respaldo", e)
            outDir.deleteRecursively()
            null
        }
    }

    private fun deleteIfImportTemp(path: String) {
        if (path.isEmpty()) return
        val importRoot = File(filesDir, "import").canonicalFile
        val f = File(path).canonicalFile
        if (f.parentFile == importRoot) {
            f.delete()
        }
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
