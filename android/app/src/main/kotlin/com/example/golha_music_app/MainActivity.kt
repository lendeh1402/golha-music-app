package com.example.golha_music_app

import android.content.ContentUris
import android.content.ContentValues
import android.os.Build
import android.os.Environment
import android.media.audiofx.Visualizer
import android.content.pm.PackageManager
import android.Manifest
import android.app.AlertDialog
import android.provider.MediaStore
import org.json.JSONArray
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

class MainActivity : AudioServiceActivity() {
    private val visualizerChannelName = "golha.music/visualizer"
    private var visualizerChannel: MethodChannel? = null
    private var audioVisualizer: Visualizer? = null
    private var pendingVisualizerResult: MethodChannel.Result? = null
    private var pendingAudioSessionId: Int? = null
    private val visualizerPermissionRequest = 4817

    private fun releaseAudioVisualizer() {
        try {
            audioVisualizer?.enabled = false
            audioVisualizer?.release()
        } catch (_: Exception) { }
        audioVisualizer = null
    }

    private fun startAudioVisualizer(sessionId: Int): Boolean {
        releaseAudioVisualizer()
        return try {
            val visualizer = Visualizer(sessionId)
            visualizer.captureSize = Visualizer.getCaptureSizeRange()[1]
            visualizer.setDataCaptureListener(
                object : Visualizer.OnDataCaptureListener {
                    override fun onWaveFormDataCapture(visualizer: Visualizer?, waveform: ByteArray?, samplingRate: Int) { }
                    override fun onFftDataCapture(visualizer: Visualizer?, fft: ByteArray?, samplingRate: Int) {
                        if (fft == null || fft.size < 8) return
                        val bins = fft.size / 2
                        val bands = ArrayList<Double>(48)
                        for (band in 0 until 48) {
                            val start = (1.0 + Math.pow((bins - 2).toDouble(), band / 48.0)).toInt().coerceIn(1, bins - 1)
                            val end = (1.0 + Math.pow((bins - 2).toDouble(), (band + 1) / 48.0)).toInt().coerceIn(start + 1, bins)
                            var peak = 0.0
                            for (bin in start until end) {
                                val real = fft[2 * bin].toInt()
                                val imaginary = fft[2 * bin + 1].toInt()
                                val magnitude = Math.sqrt((real * real + imaginary * imaginary).toDouble())
                                if (magnitude > peak) peak = magnitude
                            }
                            bands.add((Math.log10(1.0 + peak) / 2.2).coerceIn(0.025, 1.0))
                        }
                        runOnUiThread { visualizerChannel?.invokeMethod("data", bands) }
                    }
                },
                (Visualizer.getMaxCaptureRate() / 2).coerceAtLeast(1000),
                false,
                true
            )
            visualizer.enabled = true
            audioVisualizer = visualizer
            true
        } catch (_: Exception) {
            releaseAudioVisualizer()
            false
        }
    }

    private val visualizerPreferences by lazy {
        getSharedPreferences("golha_visualizer_preferences", MODE_PRIVATE)
    }

    private fun handleVisualizerStart(
        sessionId: Int,
        result: MethodChannel.Result,
        userInitiated: Boolean = false
    ) {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            // Automatic playback-state updates must never keep reopening this dialog.
            if (!userInitiated &&
                visualizerPreferences.getBoolean("permission_prompt_handled", false)
            ) {
                result.success(false)
                return
            }
            AlertDialog.Builder(this)
                .setTitle("دسترسی لازم برای رقص نور")
                .setMessage("گلها فقط برای تحلیل لحظه‌ای صدای خروجی پخش‌کننده و هماهنگ‌کردن رقص نور به این دسترسی نیاز دارد. هیچ صدایی ضبط یا ذخیره نمی‌شود.")
                .setNegativeButton("فعلاً نه") { _, _ ->
                    visualizerPreferences.edit().putBoolean("permission_prompt_handled", true).apply()
                    result.success(false)
                }
                .setPositiveButton("ادامه") { _, _ ->
                    visualizerPreferences.edit().putBoolean("permission_prompt_handled", true).apply()
                    pendingVisualizerResult = result
                    pendingAudioSessionId = sessionId
                    requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), visualizerPermissionRequest)
                }
                .setOnCancelListener {
                    visualizerPreferences.edit().putBoolean("permission_prompt_handled", true).apply()
                    result.success(false)
                }
                .show()
            return
        }
        visualizerPreferences.edit().putBoolean("permission_prompt_handled", true).apply()
        result.success(startAudioVisualizer(sessionId))
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == visualizerPermissionRequest) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            val sessionId = pendingAudioSessionId
            val result = pendingVisualizerResult
            pendingAudioSessionId = null
            pendingVisualizerResult = null
            result?.success(granted && sessionId != null && startAudioVisualizer(sessionId))
        }
    }

    override fun onDestroy() {
        releaseAudioVisualizer()
        super.onDestroy()
    }
    private val channelName = "golha.music/storage"
    private val relativeFolder = Environment.DIRECTORY_MUSIC + "/Golha/"
    // Android 10+ restricts arbitrary JSON files in Music; Documents is allowed.
    private val favoritesRelativeFolder = Environment.DIRECTORY_DOCUMENTS + "/Golha/"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        visualizerChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, visualizerChannelName)
        visualizerChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val sessionId = call.argument<Int>("audioSessionId")
                    if (sessionId == null || sessionId <= 0) result.success(false)
                    else handleVisualizerStart(sessionId, result)
                }
                "requestAccess" -> {
                    val sessionId = call.argument<Int>("audioSessionId")
                    if (sessionId == null || sessionId <= 0) result.success(false)
                    else handleVisualizerStart(sessionId, result, userInitiated = true)
                }
                "stop" -> {
                    releaseAudioVisualizer()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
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


    // Favorites JSON is a general document stored in Documents/Golha.
    // MediaStore.Files is the correct collection for this arbitrary shared folder.
    private fun favoritesCollection() =
        MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)

    private fun findFavoritesUri(collection: android.net.Uri): android.net.Uri? {
        contentResolver.query(
            collection,
            arrayOf(MediaStore.MediaColumns._ID),
            "${MediaStore.MediaColumns.RELATIVE_PATH}=? AND ${MediaStore.MediaColumns.DISPLAY_NAME}=?",
            arrayOf(favoritesRelativeFolder, "golha_favorites.json"),
            "${MediaStore.MediaColumns._ID} DESC"
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                return ContentUris.withAppendedId(
                    collection,
                    cursor.getLong(cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID))
                )
            }
        }
        return null
    }

    private fun loadFavorites(): List<String>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw IOException("Persistent storage requires Android 10 or later")
        }
        val uri = findFavoritesUri(favoritesCollection())
            ?: findFavoritesUri(MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY))
            ?: return null
        val raw = contentResolver.openInputStream(uri)?.bufferedReader()?.use { it.readText() }
            ?: throw IOException("فایل پشتیبان علاقه‌مندی‌ها قابل خواندن نیست")
        val json = JSONArray(raw)
        return (0 until json.length()).mapNotNull { index ->
            json.optString(index).takeIf { it.isNotBlank() }
        }
    }

    private fun saveFavorites(favorites: List<String>): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw IOException("ذخیره‌سازی دائمی به Android 10 یا بالاتر نیاز دارد")
        }
        val collection = favoritesCollection()
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, "golha_favorites.json")
            put(MediaStore.MediaColumns.MIME_TYPE, "application/json")
            put(MediaStore.MediaColumns.RELATIVE_PATH, favoritesRelativeFolder)
        }
        // Publish directly without IS_PENDING: some device MediaStore providers
        // reject pending-state transitions for non-media JSON documents.
        val uri = contentResolver.insert(collection, values)
            ?: throw IOException("MediaStore نتوانست فایل JSON را در Documents/Golha ایجاد کند")
        try {
            val payload = JSONArray(favorites.distinct()).toString()
            contentResolver.openOutputStream(uri, "w")?.use { output ->
                output.write(payload.toByteArray(Charsets.UTF_8))
                output.flush()
            } ?: throw IOException("باز کردن فایل JSON برای نوشتن ناموفق بود")

            val savedRaw = contentResolver.openInputStream(uri)?.bufferedReader()?.use { it.readText() }
                ?: throw IOException("فایل JSON ایجاد شد اما برای بررسی دوباره باز نشد")
            val savedJson = JSONArray(savedRaw)
            val savedFavorites = (0 until savedJson.length()).mapNotNull { index ->
                savedJson.optString(index).takeIf { it.isNotBlank() }
            }
            if (savedFavorites != favorites.distinct()) {
                throw IOException("محتوای فایل JSON پس از ذخیره با فهرست علاقه‌مندی‌ها برابر نیست")
            }

            // Only remove older copies after the new file has been verified.
            contentResolver.query(
                collection,
                arrayOf(MediaStore.MediaColumns._ID),
                "${MediaStore.MediaColumns.RELATIVE_PATH}=? AND ${MediaStore.MediaColumns.DISPLAY_NAME}=?",
                arrayOf(favoritesRelativeFolder, "golha_favorites.json"),
                null
            )?.use { cursor ->
                val idColumn = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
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
            throw IOException("ذخیره فایل علاقه‌مندی‌ها ناموفق بود: ${e.message ?: e.javaClass.simpleName}", e)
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
            val copiedBytes = contentResolver.openOutputStream(newUri, "w")?.use { output ->
                source.inputStream().use { input -> input.copyTo(output) }
            } ?: throw IOException("باز کردن فایل مقصد ممکن نشد")
            if (copiedBytes <= 0L || copiedBytes != source.length()) {
                throw IOException("حجم فایل ذخیره‌شده با فایل دانلودشده برابر نیست")
            }

            val completed = ContentValues().apply {
                put(MediaStore.Audio.Media.IS_PENDING, 0)
            }
            if (contentResolver.update(newUri, completed, null, null) <= 0) {
                throw IOException("تکمیل ذخیره‌سازی فایل ناموفق بود")
            }

            // Verify the published MediaStore entry itself before reporting success.
            val verifyProjection = arrayOf(
                MediaStore.Audio.Media.SIZE,
                MediaStore.Audio.Media.DISPLAY_NAME,
                MediaStore.Audio.Media.RELATIVE_PATH,
                MediaStore.Audio.Media.IS_PENDING
            )
            val verified = contentResolver.query(newUri, verifyProjection, null, null, null)?.use { cursor ->
                if (!cursor.moveToFirst()) {
                    false
                } else {
                    val size = cursor.getLong(cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE))
                    val name = cursor.getString(cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DISPLAY_NAME))
                    val path = cursor.getString(cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.RELATIVE_PATH))
                    val pending = cursor.getInt(cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.IS_PENDING))
                    size == copiedBytes &&
                        name == "golha_$trackId.mp3" &&
                        path == relativeFolder &&
                        pending == 0
                }
            } ?: false
            if (!verified) {
                throw IOException("فایل در حافظه مشترک گوشی تأیید نشد؛ دانلود موفق محسوب نمی‌شود")
            }

            // Only after the new copy is fully published and verified, remove older duplicates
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
