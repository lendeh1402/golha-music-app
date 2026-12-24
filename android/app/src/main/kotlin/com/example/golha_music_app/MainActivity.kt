package com.example.golha_music_app

import android.content.ContentUris
import android.content.ContentValues
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import org.json.JSONArray
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

class MainActivity : AudioServiceActivity() {
    private val channelName = "golha.music/storage"
    private val relativeFolder = Environment.DIRECTORY_MUSIC + "/Golha/"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "list" -> result.success(listDownloads())
                        "loadFavorites" -> result.success(loadFavorites())
                        "saveFavorites" -> {
                            val favorites = call.argument<List<String>>("favorites") ?: emptyList()
                            result.success(saveFavorites(favorites))
                        }
                        "save" -> {
                            val id = call.argument<String>("id")
                            val sourcePath = call.argument<String>("sourcePath")
                            if (id.isNullOrBlank() || sourcePath.isNullOrBlank()) {
                                result.error("INVALID_ARGS", "شناسه یا مسیر فایل نامعتبر است", null)
                            } else {
                                result.success(saveDownload(id, sourcePath))
                            }
                        }
                        "delete" -> {
                            val uri = call.argument<String>("uri")
                            if (uri.isNullOrBlank()) {
                                result.error("INVALID_ARGS", "نشانی فایل نامعتبر است", null)
                            } else {
                                result.success(contentResolver.delete(android.net.Uri.parse(uri), null, null) > 0)
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("GOLHA_STORAGE_ERROR", e.message ?: "خطای ذخیره‌سازی", null)
                }
            }
    }


    private fun favoritesCollection() =
        MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)

    private fun findFavoritesUri(): android.net.Uri? {
        val collection = favoritesCollection()
        contentResolver.query(
            collection,
            arrayOf(MediaStore.Downloads._ID),
            "\${MediaStore.Downloads.RELATIVE_PATH}=? AND \${MediaStore.Downloads.DISPLAY_NAME}=?",
            arrayOf(relativeFolder, "golha_favorites.json"),
            "\${MediaStore.Downloads._ID} DESC"
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                return ContentUris.withAppendedId(
                    collection,
                    cursor.getLong(cursor.getColumnIndexOrThrow(MediaStore.Downloads._ID))
                )
            }
        }
        return null
    }

    private fun loadFavorites(): List<String>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw IOException("Persistent storage requires Android 10 or later")
        }
        val uri = findFavoritesUri() ?: return null
        val raw = contentResolver.openInputStream(uri)?.bufferedReader()?.use { it.readText() }
            ?: throw IOException("Could not read favorites")
        val json = JSONArray(raw)
        return (0 until json.length()).mapNotNull { index ->
            json.optString(index).takeIf { it.isNotBlank() }
        }
    }

    private fun saveFavorites(favorites: List<String>): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw IOException("Persistent storage requires Android 10 or later")
        }
        val collection = favoritesCollection()
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, "golha_favorites.json")
            put(MediaStore.Downloads.MIME_TYPE, "application/json")
            put(MediaStore.Downloads.RELATIVE_PATH, relativeFolder)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(collection, values)
            ?: throw IOException("Could not create favorites file")
        try {
            val payload = JSONArray(favorites).toString()
            contentResolver.openOutputStream(uri, "w")?.use { output ->
                output.write(payload.toByteArray(Charsets.UTF_8))
                output.flush()
            } ?: throw IOException("Could not write favorites")
            val completed = ContentValues().apply {
                put(MediaStore.Downloads.IS_PENDING, 0)
            }
            if (contentResolver.update(uri, completed, null, null) <= 0) {
                throw IOException("Could not publish favorites")
            }
            val projection = arrayOf(MediaStore.Downloads._ID)
            contentResolver.query(
                collection,
                projection,
                "\${MediaStore.Downloads.RELATIVE_PATH}=? AND \${MediaStore.Downloads.DISPLAY_NAME}=?",
                arrayOf(relativeFolder, "golha_favorites.json"),
                null
            )?.use { cursor ->
                val idColumn = cursor.getColumnIndexOrThrow(MediaStore.Downloads._ID)
                val stale = mutableListOf<android.net.Uri>()
                while (cursor.moveToNext()) {
                    val candidate = ContentUris.withAppendedId(collection, cursor.getLong(idColumn))
                    if (candidate != uri) stale.add(candidate)
                }
                stale.forEach { contentResolver.delete(it, null, null) }
            }
            return true
        } catch (e: Exception) {
            contentResolver.delete(uri, null, null)
            throw e
        }
    }

    private fun listDownloads(): List<Map<String, String>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw IOException("ذخیره‌سازی پوشه مشترک به Android 10 یا بالاتر نیاز دارد")
        }
        val collection = MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val projection = arrayOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.DISPLAY_NAME
        )
        val found = mutableListOf<Map<String, String>>()
        contentResolver.query(
            collection,
            projection,
            "${MediaStore.Audio.Media.RELATIVE_PATH}=?",
            arrayOf(relativeFolder),
            "${MediaStore.Audio.Media.DISPLAY_NAME} ASC"
        )?.use { cursor ->
            val idColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
            val nameColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DISPLAY_NAME)
            while (cursor.moveToNext()) {
                val name = cursor.getString(nameColumn) ?: continue
                val match = Regex("^golha_(.+)\\.mp3$", RegexOption.IGNORE_CASE).matchEntire(name) ?: continue
                val contentUri = ContentUris.withAppendedId(collection, cursor.getLong(idColumn))
                found.add(mapOf("id" to match.groupValues[1], "uri" to contentUri.toString()))
            }
        }
        return found
    }

    private fun saveDownload(trackId: String, sourcePath: String): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw IOException("ذخیره‌سازی پایدار به Android 10 یا بالاتر نیاز دارد")
        }
        val source = File(sourcePath)
        if (!source.isFile || source.length() <= 0L) {
            throw IOException("فایل موقت دانلود موجود یا معتبر نیست")
        }

        val collection = MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val values = ContentValues().apply {
            put(MediaStore.Audio.Media.DISPLAY_NAME, "golha_$trackId.mp3")
            put(MediaStore.Audio.Media.MIME_TYPE, "audio/mpeg")
            put(MediaStore.Audio.Media.RELATIVE_PATH, relativeFolder)
            put(MediaStore.Audio.Media.IS_PENDING, 1)
        }
        val newUri = contentResolver.insert(collection, values)
            ?: throw IOException("ایجاد فایل در پوشه Music/Golha ممکن نشد")

        try {
            contentResolver.openOutputStream(newUri, "w")?.use { output ->
                source.inputStream().use { input -> input.copyTo(output) }
            } ?: throw IOException("باز کردن فایل مقصد ممکن نشد")

            val completed = ContentValues().apply {
                put(MediaStore.Audio.Media.IS_PENDING, 0)
            }
            if (contentResolver.update(newUri, completed, null, null) <= 0) {
                throw IOException("تکمیل ذخیره‌سازی فایل ناموفق بود")
            }

            // Only after the new copy is fully published, remove older duplicates
            // with the same stable track filename.
            val projection = arrayOf(MediaStore.Audio.Media._ID)
            contentResolver.query(
                collection,
                projection,
                "${MediaStore.Audio.Media.RELATIVE_PATH}=? AND ${MediaStore.Audio.Media.DISPLAY_NAME}=?",
                arrayOf(relativeFolder, "golha_$trackId.mp3"),
                null
            )?.use { cursor ->
                val idColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
                val stale = mutableListOf<android.net.Uri>()
                while (cursor.moveToNext()) {
                    val candidate = ContentUris.withAppendedId(collection, cursor.getLong(idColumn))
                    if (candidate != newUri) stale.add(candidate)
                }
                stale.forEach { contentResolver.delete(it, null, null) }
            }
            return newUri.toString()
        } catch (e: Exception) {
            contentResolver.delete(newUri, null, null)
            throw e
        }
    }
}
