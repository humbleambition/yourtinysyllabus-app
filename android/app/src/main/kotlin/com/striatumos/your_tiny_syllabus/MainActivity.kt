package com.striatumos.your_tiny_syllabus

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val OAUTH_CHANNEL = "com.striatumos.yourtinysyllabus/oauth"
        private const val SHARE_CHANNEL = "com.striatumos.yourtinysyllabus/share_intake"
        private const val AUDIO_CHANNEL = "com.striatumos.yourtinysyllabus/studio_audio"
        private const val REQ_RECORD_AUDIO = 4102
    }

    private var shareChannel: MethodChannel? = null
    private var pendingSharePayload: Map<String, Any?>? = null

    private var pendingOAuthResult: MethodChannel.Result? = null
    private var pendingOAuthScheme: String? = null
    private var oauthInFlight = false
    private val mainHandler = Handler(Looper.getMainLooper())

    private var mediaRecorder: MediaRecorder? = null
    private var activeRecordingPath: String? = null
    private var recordingStartedAtMs: Long = 0L
    private var pendingRecordPath: String? = null
    private var pendingRecordResult: MethodChannel.Result? = null

    private var voicePlayer: MediaPlayer? = null
    private var musicPlayer: MediaPlayer? = null
    private val sfxPlayers = mutableSetOf<MediaPlayer>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractSharePayload(intent)?.let { pendingSharePayload = it }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, OAUTH_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "startAuthSession") {
                    startOAuthSession(call, result)
                } else {
                    result.notImplemented()
                }
            }

        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL)
        shareChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getInitialSharedMedia") {
                val payload = pendingSharePayload
                pendingSharePayload = null
                result.success(payload)
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_CHANNEL)
            .setMethodCallHandler { call, result ->
                handleStudioAudioCall(call, result)
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)

        val data = intent.data
        val expectedScheme = pendingOAuthScheme
        if (data != null && expectedScheme != null && data.scheme == expectedScheme) {
            val cb = pendingOAuthResult
            pendingOAuthResult = null
            pendingOAuthScheme = null
            oauthInFlight = false
            cb?.success(data.toString())
            return
        }

        extractSharePayload(intent)?.let { payload ->
            val ch = shareChannel
            if (ch != null) {
                ch.invokeMethod("onSharedMediaReceived", payload)
            } else {
                pendingSharePayload = payload
            }
        }
    }

    override fun onResume() {
        super.onResume()
        if (oauthInFlight && pendingOAuthResult != null) {
            mainHandler.postDelayed({
                if (oauthInFlight && pendingOAuthResult != null) {
                    val cb = pendingOAuthResult
                    pendingOAuthResult = null
                    pendingOAuthScheme = null
                    oauthInFlight = false
                    cb?.error("CANCELLED", "Google sign-in was cancelled.", null)
                }
            }, 400)
        }
    }

    override fun onDestroy() {
        stopAllStudioAudio()
        super.onDestroy()
    }

    private fun startOAuthSession(call: MethodCall, result: MethodChannel.Result) {
        val url = call.argument<String>("url")
        val scheme = call.argument<String>("callbackScheme") ?: "yourtinysyllabus"
        if (url.isNullOrBlank()) {
            result.error("INVALID_ARGS", "Missing OAuth authorization URL.", null)
            return
        }
        pendingOAuthResult?.error("CANCELLED", "Superseded by a new sign-in session.", null)
        pendingOAuthResult = result
        pendingOAuthScheme = scheme
        oauthInFlight = true
        try {
            val browserIntent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
            browserIntent.addCategory(Intent.CATEGORY_BROWSABLE)
            startActivity(browserIntent)
        } catch (err: Exception) {
            pendingOAuthResult = null
            pendingOAuthScheme = null
            oauthInFlight = false
            result.error("BROWSER_UNAVAILABLE", err.message ?: "Could not open browser for sign-in.", null)
        }
    }

    private fun extractSharePayload(intent: Intent?): Map<String, Any?>? {
        if (intent == null) return null
        val action = intent.action ?: return null
        val mime = intent.type ?: ""
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) {
            return null
        }
        if (!mime.startsWith("image/") && !mime.startsWith("video/") && mime != "*/*") {
            return null
        }

        val uris = mutableListOf<Uri>()
        if (action == Intent.ACTION_SEND) {
            val single = getParcelableExtraCompat(intent, Intent.EXTRA_STREAM)
            if (single != null) uris.add(single)
        } else if (action == Intent.ACTION_SEND_MULTIPLE) {
            val many = getParcelableArrayListExtraCompat(intent, Intent.EXTRA_STREAM)
            if (many != null) uris.addAll(many)
        }

        if (uris.isEmpty()) return null
        val sharedItems = mutableListOf<Map<String, Any?>>()
        for (uri in uris) {
            copySharedUriToCache(uri, mime)?.let { sharedItems.add(it) }
        }
        if (sharedItems.isEmpty()) return null

        val extraText = intent.getStringExtra(Intent.EXTRA_TEXT)
        return mapOf(
            "items" to sharedItems,
            "text" to (extraText ?: "")
        )
    }

    @Suppress("DEPRECATION")
    private fun getParcelableExtraCompat(intent: Intent, key: String): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(key, Uri::class.java)
        } else {
            intent.getParcelableExtra(key)
        }
    }

    @Suppress("DEPRECATION")
    private fun getParcelableArrayListExtraCompat(intent: Intent, key: String): ArrayList<Uri>? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(key, Uri::class.java)
        } else {
            intent.getParcelableArrayListExtra(key)
        }
    }

    private fun copySharedUriToCache(uri: Uri, fallbackMime: String): Map<String, Any?>? {
        return try {
            val resolvedMime = contentResolver.getType(uri) ?: fallbackMime
            val displayName = queryDisplayName(uri) ?: defaultFilenameForMime(resolvedMime)
            val safeName = displayName.replace(Regex("[^A-Za-z0-9._-]"), "_")
            val intakeDir = File(cacheDir, "shared_intake").apply { mkdirs() }
            val dest = File(intakeDir, "${System.currentTimeMillis()}_$safeName")
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(dest).use { output ->
                    input.copyTo(output)
                }
            } ?: return null
            mapOf(
                "path" to dest.absolutePath,
                "filename" to displayName,
                "mimeType" to resolvedMime
            )
        } catch (_: Exception) {
            null
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) cursor.getString(idx) else null
                    } else null
                }
        } catch (_: Exception) {
            null
        }
    }

    private fun defaultFilenameForMime(mime: String): String {
        return when {
            mime.startsWith("video/") -> "shared_video.mp4"
            mime == "image/png" -> "shared_photo.png"
            mime == "image/webp" -> "shared_photo.webp"
            else -> "shared_photo.jpg"
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_RECORD_AUDIO) {
            val path = pendingRecordPath
            val cb = pendingRecordResult
            pendingRecordPath = null
            pendingRecordResult = null
            if (cb != null && path != null) {
                val granted = grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
                if (granted) {
                    beginVoiceRecording(path, cb)
                } else {
                    cb.error("PERMISSION_DENIED", "Microphone permission denied.", null)
                }
            }
        }
    }

    private fun beginVoiceRecording(path: String, result: MethodChannel.Result) {
        stopPlaybackPlayers()
        cancelVoiceRecordingInternal()
        try {
            File(path).parentFile?.mkdirs()
            val recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(this)
            } else {
                @Suppress("DEPRECATION")
                MediaRecorder()
            }
            recorder.setAudioSource(MediaRecorder.AudioSource.MIC)
            recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            recorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            recorder.setAudioSamplingRate(22050)
            recorder.setAudioEncodingBitRate(64000)
            recorder.setOutputFile(path)
            recorder.prepare()
            recorder.start()
            mediaRecorder = recorder
            activeRecordingPath = path
            recordingStartedAtMs = System.currentTimeMillis()
            result.success(true)
        } catch (err: Exception) {
            cancelVoiceRecordingInternal()
            result.error("RECORD_ERROR", err.message, null)
        }
    }

    private fun handleStudioAudioCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "ensurePlaybackSession" -> {
                result.success(true)
            }
            "startVoiceRecording" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing output path.", null)
                    return
                }
                if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
                    != PackageManager.PERMISSION_GRANTED
                ) {
                    pendingRecordResult?.error("CANCELLED", "Superseded by a new recording request.", null)
                    pendingRecordPath = path
                    pendingRecordResult = result
                    ActivityCompat.requestPermissions(
                        this,
                        arrayOf(Manifest.permission.RECORD_AUDIO),
                        REQ_RECORD_AUDIO
                    )
                    return
                }
                beginVoiceRecording(path, result)
            }
            "stopVoiceRecording" -> {
                val path = activeRecordingPath
                val elapsed = (System.currentTimeMillis() - recordingStartedAtMs).coerceAtLeast(250L)
                try {
                    mediaRecorder?.stop()
                } catch (_: Exception) {
                }
                try {
                    mediaRecorder?.release()
                } catch (_: Exception) {
                }
                mediaRecorder = null
                activeRecordingPath = null
                result.success(mapOf("path" to path, "durationMs" to elapsed))
            }
            "cancelVoiceRecording" -> {
                cancelVoiceRecordingInternal()
                result.success(null)
            }
            "playVoiceClip" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing audio path.", null)
                    return
                }
                stopVoiceClip()
                try {
                    val player = MediaPlayer().apply {
                        setAudioAttributes(
                            AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_MEDIA)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                                .build()
                        )
                        setDataSource(path)
                        setOnCompletionListener { mp ->
                            try { mp.release() } catch (_: Exception) {}
                            if (voicePlayer === mp) voicePlayer = null
                        }
                        prepare()
                        start()
                    }
                    voicePlayer = player
                    result.success(null)
                } catch (err: Exception) {
                    result.error("PLAY_ERROR", err.message, null)
                }
            }
            "stopVoiceClip" -> {
                stopVoiceClip()
                result.success(null)
            }
            "playStudioMusic" -> {
                val path = call.argument<String>("path")
                val volume = (call.argument<Double>("volume") ?: 0.35).toFloat().coerceIn(0f, 1f)
                val loop = call.argument<Boolean>("loop") ?: true
                if (path.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing music path.", null)
                    return
                }
                stopStudioMusic()
                try {
                    val player = MediaPlayer().apply {
                        setAudioAttributes(
                            AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_MEDIA)
                                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                                .build()
                        )
                        setDataSource(path)
                        isLooping = loop
                        setVolume(volume, volume)
                        prepare()
                        start()
                    }
                    musicPlayer = player
                    result.success(null)
                } catch (err: Exception) {
                    result.error("MUSIC_ERROR", err.message, null)
                }
            }
            "setStudioMusicVolume" -> {
                val volume = (call.argument<Double>("volume") ?: 0.35).toFloat().coerceIn(0f, 1f)
                try {
                    musicPlayer?.setVolume(volume, volume)
                } catch (_: Exception) {}
                result.success(null)
            }
            "stopStudioMusic" -> {
                stopStudioMusic()
                result.success(null)
            }
            "playStudioSfx" -> {
                val path = call.argument<String>("path")
                val volume = (call.argument<Double>("volume") ?: 0.9).toFloat().coerceIn(0f, 1f)
                if (path.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing SFX path.", null)
                    return
                }
                try {
                    val player = MediaPlayer().apply {
                        setAudioAttributes(
                            AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_GAME)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                                .build()
                        )
                        setDataSource(path)
                        setVolume(volume, volume)
                        setOnCompletionListener { mp ->
                            sfxPlayers.remove(mp)
                            try { mp.release() } catch (_: Exception) {}
                        }
                        prepare()
                        start()
                    }
                    sfxPlayers.add(player)
                    result.success(null)
                } catch (err: Exception) {
                    result.error("SFX_ERROR", err.message, null)
                }
            }
            "stopAllStudioAudio" -> {
                stopAllStudioAudio()
                result.success(null)
            }
            "disposeAudio" -> {
                stopPlaybackPlayers()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun cancelVoiceRecordingInternal() {
        try {
            mediaRecorder?.stop()
        } catch (_: Exception) {}
        try {
            mediaRecorder?.release()
        } catch (_: Exception) {}
        mediaRecorder = null
        activeRecordingPath?.let { path ->
            try { File(path).delete() } catch (_: Exception) {}
        }
        activeRecordingPath = null
    }

    private fun stopVoiceClip() {
        val vp = voicePlayer
        voicePlayer = null
        if (vp != null) {
            try { if (vp.isPlaying) vp.stop() } catch (_: Exception) {}
            try { vp.release() } catch (_: Exception) {}
        }
    }

    private fun stopStudioMusic() {
        val mp = musicPlayer
        musicPlayer = null
        if (mp != null) {
            try { if (mp.isPlaying) mp.stop() } catch (_: Exception) {}
            try { mp.release() } catch (_: Exception) {}
        }
    }

    private fun stopPlaybackPlayers() {
        stopVoiceClip()
        stopStudioMusic()
        for (sfx in sfxPlayers.toList()) {
            try { if (sfx.isPlaying) sfx.stop() } catch (_: Exception) {}
            try { sfx.release() } catch (_: Exception) {}
        }
        sfxPlayers.clear()
    }

    private fun stopAllStudioAudio() {
        cancelVoiceRecordingInternal()
        stopPlaybackPlayers()
    }
}
