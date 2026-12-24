package com.example.golha_music_app

import android.content.ContentUris
import android.content.ContentValues
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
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
