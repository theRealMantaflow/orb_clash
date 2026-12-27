package com.loomgames.orbit_clash

import android.content.Context
import android.content.pm.ApplicationInfo
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.SoundPool
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Process
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ConcurrentHashMap

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "orbit_clash/feedback"
        private const val TAG = "OrbitClashFeedback"
    }

    private var feedbackThread: HandlerThread? = null
    private var feedbackHandler: Handler? = null

    private var soundPool: SoundPool? = null
    private val soundIds = HashMap<String, Int>()
    private val loadedSoundIds: MutableSet<Int> = ConcurrentHashMap.newKeySet()

    // Background music state (strictly accessed on feedbackThread only).
    private val bgmPaths = HashMap<String, String>()
    private var mediaPlayer: MediaPlayer? = null
    private var currentBgmTrackId: String? = null
    private var pendingBgmTrackId: String? = null
    private var currentBgmVolume: Float = 0.0f
    private var targetBgmVolume: Float = 0.0f
    private var bgmShouldBePlaying: Boolean = false
    private var audioPaused: Boolean = false
    private var activeFadeRunnable: Runnable? = null

    private var vibratorInitialized = false
    private var vibrator: Vibrator? = null
    private var hasVibrator = false
    private var hasAmplitudeControl = false

    private val isDebuggable: Boolean
        get() = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        if (feedbackThread == null) {
            val thread = HandlerThread("OrbitClashFeedback", Process.THREAD_PRIORITY_AUDIO)
            thread.start()
            feedbackThread = thread
            feedbackHandler = Handler(thread.looper)
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                // Return immediately so Flutter's UI thread NEVER waits on SoundPool or Vibrator IPC.
                handleFeedbackCall(call)
                result.success(null)
            }
    }

    private fun handleFeedbackCall(call: MethodCall) {
        val handler = feedbackHandler ?: return
        when (call.method) {
            "initAudio" -> {
                val rawMap = call.arguments as? Map<*, *> ?: return
                val paths = HashMap<String, String>(rawMap.size)
                for ((k, v) in rawMap) {
                    if (k is String && v is String) {
                        paths[k] = v
                    }
                }
                handler.post { initAudioOnBackground(paths) }
            }

            "initBgm" -> {
                val rawMap = call.arguments as? Map<*, *> ?: return
                val paths = HashMap<String, String>(rawMap.size)
                for ((k, v) in rawMap) {
                    if (k is String && v is String) {
                        paths[k] = v
                    }
                }
                handler.post { initBgmOnBackground(paths) }
            }

            "playBgm" -> {
                val id = call.argument<String>("id") ?: return
                val volume = (call.argument<Number>("volume")?.toFloat() ?: 0.34f)
                    .coerceIn(0.0f, 1.0f)
                handler.post { playBgmOnBackground(id, volume) }
            }

            "setBgmVolume" -> {
                val volume = (call.argument<Number>("volume")?.toFloat() ?: 0.34f)
                    .coerceIn(0.0f, 1.0f)
                handler.post { setBgmVolumeOnBackground(volume) }
            }

            "stopBgm" -> {
                handler.post { stopBgmOnBackground() }
            }

            "playSfx" -> {
                val id = call.argument<String>("id") ?: return
                val volume = (call.argument<Number>("volume")?.toFloat() ?: 1.0f)
                    .coerceIn(0.0f, 1.0f)
                handler.post { playSfxOnBackground(id, volume) }
            }

            "vibratePulse" -> {
                val duration = (call.argument<Number>("duration")?.toLong() ?: 16L)
                    .coerceAtLeast(1L)
                val amplitude = (call.argument<Number>("amplitude")?.toInt() ?: 128)
                    .coerceIn(1, 255)
                handler.post { vibratePulseOnBackground(duration, amplitude) }
            }

            "vibratePattern" -> {
                val rawPattern = call.argument<List<*>>("pattern") ?: return
                val rawIntensities = call.argument<List<*>>("intensities")
                val pattern = LongArray(rawPattern.size) { i ->
                    ((rawPattern[i] as? Number)?.toLong() ?: 0L).coerceAtLeast(0L)
                }
                val intensities = if (rawIntensities != null && rawIntensities.size == rawPattern.size) {
                    IntArray(rawIntensities.size) { i ->
                        ((rawIntensities[i] as? Number)?.toInt() ?: 0).coerceIn(0, 255)
                    }
                } else {
                    null
                }
                handler.post { vibratePatternOnBackground(pattern, intensities) }
            }

            "pauseAudio" -> {
                handler.post { pauseAudioOnBackground() }
            }

            "resumeAudio" -> {
                handler.post { resumeAudioOnBackground() }
            }

            "disposeAudio" -> {
                handler.post {
                    releaseBgmOnBackground()
                    releaseSoundPoolOnBackground()
                }
            }
        }
    }

    private fun initAudioOnBackground(soundPaths: Map<String, String>) {
        try {
            releaseSoundPoolOnBackground()

            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_GAME)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()

            val pool = SoundPool.Builder()
                .setMaxStreams(8)
                .setAudioAttributes(attrs)
                .build()

            pool.setOnLoadCompleteListener { _, sampleId, status ->
                if (status == 0) {
                    loadedSoundIds.add(sampleId)
                } else if (isDebuggable) {
                    Log.w(TAG, "SoundPool failed loading sampleId=$sampleId status=$status")
                }
            }

            for ((key, path) in soundPaths) {
                try {
                    val sampleId = pool.load(path, 1)
                    if (sampleId != 0) {
                        soundIds[key] = sampleId
                    }
                } catch (t: Throwable) {
                    if (isDebuggable) {
                        Log.w(TAG, "SoundPool load error for $key: ${t.message}")
                    }
                }
            }

            soundPool = pool
        } catch (t: Throwable) {
            if (isDebuggable) {
                Log.w(TAG, "initAudio failed: ${t.message}")
            }
        }
    }

    private fun playSfxOnBackground(id: String, volume: Float) {
        val pool = soundPool ?: return
        val sampleId = soundIds[id] ?: return
        if (!loadedSoundIds.contains(sampleId)) return
        try {
            pool.play(sampleId, volume, volume, 1, 0, 1.0f)
        } catch (t: Throwable) {
            if (isDebuggable) {
                Log.w(TAG, "SoundPool play failed for $id: ${t.message}")
            }
        }
    }

    private fun pauseAudioOnBackground() {
        audioPaused = true
        cancelBgmFade()
        try {
            soundPool?.autoPause()
        } catch (t: Throwable) {
            if (isDebuggable) {
                Log.w(TAG, "SoundPool autoPause failed: ${t.message}")
            }
        }
        val pendingId = pendingBgmTrackId
        if (pendingId != null) {
            // Finalize pending track switch so resume starts the requested track cleanly.
            releaseMediaPlayerOnly()
            currentBgmTrackId = pendingId
            pendingBgmTrackId = null
        } else {
            val player = mediaPlayer
            if (player != null) {
                try {
                    if (player.isPlaying) {
                        player.pause()
                    }
                } catch (t: Throwable) {
                    if (isDebuggable) {
                        Log.w(TAG, "MediaPlayer pause failed: ${t.message}")
                    }
                }
            }
        }
    }

    private fun resumeAudioOnBackground() {
        audioPaused = false
        try {
            soundPool?.autoResume()
        } catch (t: Throwable) {
            if (isDebuggable) {
                Log.w(TAG, "SoundPool autoResume failed: ${t.message}")
            }
        }
        if (!bgmShouldBePlaying) return
        val player = mediaPlayer
        if (player != null && currentBgmTrackId != null) {
            try {
                player.setVolume(0.0f, 0.0f)
                currentBgmVolume = 0.0f
                if (!player.isPlaying) {
                    player.start()
                }
                fadeActivePlayerTo(targetBgmVolume, 260L)
            } catch (t: Throwable) {
                if (isDebuggable) {
                    Log.w(TAG, "MediaPlayer resume failed: ${t.message}")
                }
                val trackId = currentBgmTrackId
                releaseMediaPlayerOnly()
                if (trackId != null) {
                    startNewBgmPlayer(trackId)
                }
            }
        } else {
            val trackId = currentBgmTrackId
            if (trackId != null && bgmPaths.containsKey(trackId)) {
                startNewBgmPlayer(trackId)
            }
        }
    }

    private fun initBgmOnBackground(paths: Map<String, String>) {
        bgmPaths.clear()
        bgmPaths.putAll(paths)
        // If Dart requested a track before synthesis/caching completed, start it now.
        if (bgmShouldBePlaying && !audioPaused && mediaPlayer == null) {
            val trackId = pendingBgmTrackId ?: currentBgmTrackId
            if (trackId != null && bgmPaths.containsKey(trackId)) {
                pendingBgmTrackId = null
                startNewBgmPlayer(trackId)
            }
        }
    }

    private fun playBgmOnBackground(trackId: String, volume: Float) {
        targetBgmVolume = volume
        bgmShouldBePlaying = true

        if (audioPaused) {
            if (trackId != currentBgmTrackId) {
                releaseMediaPlayerOnly()
                currentBgmTrackId = trackId
                pendingBgmTrackId = null
            }
            return
        }

        val existing = mediaPlayer
        if (existing != null && currentBgmTrackId == trackId && pendingBgmTrackId == null) {
            try {
                if (!existing.isPlaying) {
                    existing.start()
                }
                fadeActivePlayerTo(targetBgmVolume, 220L)
                return
            } catch (t: Throwable) {
                if (isDebuggable) {
                    Log.w(TAG, "MediaPlayer replay failed for $trackId: ${t.message}")
                }
                releaseMediaPlayerOnly()
            }
        }

        cancelBgmFade()
        val oldPlayer = mediaPlayer
        if (oldPlayer != null) {
            pendingBgmTrackId = trackId
            fadeOutAndThen(oldPlayer, 250L) {
                releaseMediaPlayerOnly()
                val nextId = pendingBgmTrackId
                pendingBgmTrackId = null
                if (nextId != null && bgmShouldBePlaying && !audioPaused) {
                    startNewBgmPlayer(nextId)
                }
            }
        } else {
            pendingBgmTrackId = null
            startNewBgmPlayer(trackId)
        }
    }

    private fun setBgmVolumeOnBackground(volume: Float) {
        targetBgmVolume = volume
        // Do not cancel an in-flight crossfade; the next track will fade in to targetBgmVolume.
        if (audioPaused || !bgmShouldBePlaying || pendingBgmTrackId != null) return
        if (mediaPlayer != null) {
            fadeActivePlayerTo(targetBgmVolume, 200L)
        }
    }

    private fun stopBgmOnBackground() {
        bgmShouldBePlaying = false
        targetBgmVolume = 0.0f
        pendingBgmTrackId = null
        cancelBgmFade()
        val oldPlayer = mediaPlayer
        if (oldPlayer != null) {
            fadeOutAndThen(oldPlayer, 250L) {
                releaseMediaPlayerOnly()
                currentBgmTrackId = null
            }
        } else {
            currentBgmTrackId = null
        }
    }

    private fun startNewBgmPlayer(trackId: String) {
        currentBgmTrackId = trackId
        val path = bgmPaths[trackId] ?: return
        if (audioPaused || !bgmShouldBePlaying) return

        var player: MediaPlayer? = null
        try {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_GAME)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build()

            player = MediaPlayer().apply {
                setAudioAttributes(attrs)
                setDataSource(path)
                isLooping = true
                prepare()
                setVolume(0.0f, 0.0f)
                setOnErrorListener { mp, what, extra ->
                    if (isDebuggable) {
                        Log.w(TAG, "MediaPlayer error what=$what extra=$extra")
                    }
                    if (mp === mediaPlayer) {
                        releaseMediaPlayerOnly()
                    }
                    true
                }
                start()
            }
            mediaPlayer = player
            currentBgmVolume = 0.0f
            fadeActivePlayerTo(targetBgmVolume, 300L)
        } catch (t: Throwable) {
            if (isDebuggable) {
                Log.w(TAG, "MediaPlayer start failed for $trackId: ${t.message}")
            }
            try {
                player?.release()
            } catch (_: Throwable) {
            }
            if (mediaPlayer === player) {
                mediaPlayer = null
                currentBgmVolume = 0.0f
            }
        }
    }

    private fun fadeActivePlayerTo(endVolume: Float, durationMs: Long) {
        val player = mediaPlayer ?: return
        cancelBgmFade()
        val startVol = currentBgmVolume
        val clampedEnd = endVolume.coerceIn(0.0f, 1.0f)
        val delta = clampedEnd - startVol
        if (kotlin.math.abs(delta) < 0.005f || durationMs <= 0L) {
            safeSetPlayerVolume(player, clampedEnd)
            currentBgmVolume = clampedEnd
            return
        }
        val handler = feedbackHandler ?: return
        val stepMs = 25L
        val totalSteps = (durationMs / stepMs).toInt().coerceAtLeast(1)
        var step = 0

        val runnable = object : Runnable {
            override fun run() {
                if (this !== activeFadeRunnable) return
                val active = mediaPlayer
                if (active !== player) {
                    activeFadeRunnable = null
                    return
                }
                step += 1
                if (step >= totalSteps) {
                    safeSetPlayerVolume(player, clampedEnd)
                    currentBgmVolume = clampedEnd
                    activeFadeRunnable = null
                } else {
                    val t = step.toFloat() / totalSteps.toFloat()
                    val v = (startVol + delta * t).coerceIn(0.0f, 1.0f)
                    safeSetPlayerVolume(player, v)
                    currentBgmVolume = v
                    handler.postDelayed(this, stepMs)
                }
            }
        }
        activeFadeRunnable = runnable
        handler.postDelayed(runnable, stepMs)
    }

    private fun fadeOutAndThen(player: MediaPlayer, durationMs: Long, onComplete: () -> Unit) {
        val handler = feedbackHandler
        val startVol = currentBgmVolume
        if (handler == null || startVol <= 0.005f || durationMs <= 0L) {
            safeSetPlayerVolume(player, 0.0f)
            currentBgmVolume = 0.0f
            onComplete()
            return
        }
        val stepMs = 25L
        val totalSteps = (durationMs / stepMs).toInt().coerceAtLeast(1)
        var step = 0

        val runnable = object : Runnable {
            override fun run() {
                if (this !== activeFadeRunnable) return
                step += 1
                if (step >= totalSteps) {
                    safeSetPlayerVolume(player, 0.0f)
                    currentBgmVolume = 0.0f
                    activeFadeRunnable = null
                    onComplete()
                } else {
                    val t = step.toFloat() / totalSteps.toFloat()
                    val v = (startVol * (1.0f - t)).coerceIn(0.0f, 1.0f)
                    safeSetPlayerVolume(player, v)
                    currentBgmVolume = v
                    handler.postDelayed(this, stepMs)
                }
            }
        }
        activeFadeRunnable = runnable
        handler.postDelayed(runnable, stepMs)
    }

    private fun safeSetPlayerVolume(player: MediaPlayer, volume: Float) {
        try {
            player.setVolume(volume, volume)
        } catch (t: Throwable) {
            if (isDebuggable) {
                Log.w(TAG, "MediaPlayer setVolume failed: ${t.message}")
            }
        }
    }

    private fun cancelBgmFade() {
        val runnable = activeFadeRunnable
        if (runnable != null) {
            feedbackHandler?.removeCallbacks(runnable)
            activeFadeRunnable = null
        }
    }

    private fun releaseMediaPlayerOnly() {
        val player = mediaPlayer
        mediaPlayer = null
        currentBgmVolume = 0.0f
        if (player != null) {
            try {
                if (player.isPlaying) {
                    player.stop()
                }
            } catch (_: Throwable) {
            }
            try {
                player.release()
            } catch (t: Throwable) {
                if (isDebuggable) {
                    Log.w(TAG, "MediaPlayer release failed: ${t.message}")
                }
            }
        }
    }

    private fun releaseBgmOnBackground() {
        cancelBgmFade()
        bgmShouldBePlaying = false
        currentBgmTrackId = null
        pendingBgmTrackId = null
        targetBgmVolume = 0.0f
        releaseMediaPlayerOnly()
    }

    private fun releaseSoundPoolOnBackground() {
        loadedSoundIds.clear()
        soundIds.clear()
        try {
            soundPool?.release()
        } catch (t: Throwable) {
            if (isDebuggable) {
                Log.w(TAG, "SoundPool release failed: ${t.message}")
            }
        } finally {
            soundPool = null
        }
    }

    private fun ensureVibrator(): Vibrator? {
        if (!vibratorInitialized) {
            vibratorInitialized = true
            try {
                val vib = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val manager = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                    manager?.defaultVibrator
                } else {
                    @Suppress("DEPRECATION")
                    getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                }
                vibrator = vib
                hasVibrator = vib?.hasVibrator() == true
                hasAmplitudeControl = hasVibrator &&
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                    vib?.hasAmplitudeControl() == true
            } catch (t: Throwable) {
                vibrator = null
                hasVibrator = false
                hasAmplitudeControl = false
                if (isDebuggable) {
                    Log.w(TAG, "Vibrator init failed: ${t.message}")
                }
            }
        }
        return if (hasVibrator) vibrator else null
    }

    private fun vibratePulseOnBackground(duration: Long, amplitude: Int) {
        val vib = ensureVibrator() ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val amp = if (hasAmplitudeControl) amplitude else VibrationEffect.DEFAULT_AMPLITUDE
                vib.vibrate(VibrationEffect.createOneShot(duration, amp))
            } else {
                @Suppress("DEPRECATION")
                vib.vibrate(duration)
            }
        } catch (t: Throwable) {
            if (isDebuggable) {
                Log.w(TAG, "vibratePulse failed: ${t.message}")
            }
        }
    }

    private fun vibratePatternOnBackground(pattern: LongArray, intensities: IntArray?) {
        val vib = ensureVibrator() ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val effect = if (hasAmplitudeControl && intensities != null && intensities.size == pattern.size) {
                    VibrationEffect.createWaveform(pattern, intensities, -1)
                } else {
                    VibrationEffect.createWaveform(pattern, -1)
                }
                vib.vibrate(effect)
            } else {
                @Suppress("DEPRECATION")
                vib.vibrate(pattern, -1)
            }
        } catch (t: Throwable) {
            if (isDebuggable) {
                Log.w(TAG, "vibratePattern failed: ${t.message}")
            }
        }
    }

    override fun onDestroy() {
        val thread = feedbackThread
        val handler = feedbackHandler
        feedbackThread = null
        feedbackHandler = null
        if (handler != null && thread != null) {
            handler.post {
                releaseBgmOnBackground()
                releaseSoundPoolOnBackground()
                thread.quitSafely()
            }
        }
        super.onDestroy()
    }
}
