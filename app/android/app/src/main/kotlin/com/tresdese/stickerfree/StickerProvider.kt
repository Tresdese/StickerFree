package com.tresdese.stickerfree

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.res.AssetFileDescriptor
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Expone a WhatsApp los paquetes que Rust deja completos en files/export/<id>/meta.json.
 * Rutas y columnas según el ejemplo oficial de WhatsApp para Android:
 *   metadata, metadata/<id>, stickers/<id>, stickers_asset/<id>/<archivo>
 */
class StickerProvider : ContentProvider() {
    companion object {
        fun authority(context: Context) = "${context.packageName}.stickercontentprovider"
    }

    private val exportDir get() = File(context!!.filesDir, "export")

    override fun onCreate() = true

    private fun packs(): List<JSONObject> =
        (exportDir.listFiles() ?: emptyArray())
            .filter { it.isDirectory && !it.name.startsWith(".") }
            .sortedBy { it.name }
            .mapNotNull {
                runCatching {
                    val obj = JSONObject(File(it, "meta.json").readText())
                    if (obj.optString("identifier").isEmpty()) null else obj
                }.getOrNull()
            }

    private fun pack(id: String?) =
        if (id.isNullOrEmpty()) null else packs().firstOrNull { it.optString("identifier") == id }

    override fun query(
        uri: Uri,
        projection: Array<String>?,
        selection: String?,
        args: Array<String>?,
        sort: String?,
    ): Cursor? {
        val seg = uri.pathSegments
        return when (seg.firstOrNull()) {
            "metadata" -> packCursor(if (seg.size > 1) listOfNotNull(pack(seg[1])) else packs())
            "stickers" -> stickerCursor(pack(seg.getOrNull(1)))
            else -> null
        }
    }

    private fun packCursor(list: List<JSONObject>): Cursor {
        val c = MatrixCursor(
            arrayOf(
                "sticker_pack_identifier", "sticker_pack_name", "sticker_pack_publisher", "sticker_pack_icon",
                "android_play_store_link", "ios_app_download_link", "sticker_pack_publisher_email",
                "sticker_pack_publisher_website", "sticker_pack_privacy_policy_website",
                "sticker_pack_license_agreement_website", "image_data_version",
                "whatsapp_will_not_cache_stickers", "animated_sticker_pack",
            ),
        )
        for (p in list) {
            c.addRow(
                arrayOf<Any>(
                    p.optString("identifier"), p.optString("name"), p.optString("publisher"), p.optString("tray"),
                    "", "", "", "", "", "", p.optString("version", "1"), 0,
                    if (p.optBoolean("animated", false)) 1 else 0,
                ),
            )
        }
        return c
    }

    private fun stickerCursor(p: JSONObject?): Cursor {
        val c = MatrixCursor(arrayOf("sticker_file_name", "sticker_emoji", "sticker_accessibility_text"))
        val stickers = p?.optJSONArray("stickers") ?: return c
        for (i in 0 until stickers.length()) {
            val s = stickers.optJSONObject(i) ?: continue
            val emojis = s.optJSONArray("emojis") ?: JSONArray()
            val emojiStr = (0 until emojis.length()).mapNotNull { emojis.optString(it).ifEmpty { null } }.joinToString(",")
            c.addRow(arrayOf<Any>(s.optString("file"), emojiStr, ""))
        }
        return c
    }

    override fun openAssetFile(uri: Uri, mode: String): AssetFileDescriptor? {
        val seg = uri.pathSegments
        if (seg.size != 3 || seg[0] != "stickers_asset" || seg[1].startsWith(".")) return null
        val root = exportDir.canonicalFile
        val file = File(File(root, seg[1]), seg[2]).canonicalFile
        // Solo archivos dentro de export/<id>/: nada de rutas con «..».
        if (file.parentFile?.parentFile != root || !file.isFile) return null
        return AssetFileDescriptor(
            ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY),
            0,
            AssetFileDescriptor.UNKNOWN_LENGTH,
        )
    }

    override fun getType(uri: Uri): String? {
        val auth = authority(context!!)
        return when (uri.pathSegments.firstOrNull()) {
            "metadata" -> if (uri.pathSegments.size > 1) {
                "vnd.android.cursor.item/vnd.$auth.metadata"
            } else {
                "vnd.android.cursor.dir/vnd.$auth.metadata"
            }
            "stickers" -> "vnd.android.cursor.dir/vnd.$auth.stickers"
            "stickers_asset" -> if (uri.lastPathSegment?.endsWith(".png") == true) "image/png" else "image/webp"
            else -> null
        }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = throw UnsupportedOperationException()
    override fun delete(uri: Uri, selection: String?, args: Array<String>?): Int = throw UnsupportedOperationException()
    override fun update(uri: Uri, values: ContentValues?, selection: String?, args: Array<String>?): Int =
        throw UnsupportedOperationException()
}
