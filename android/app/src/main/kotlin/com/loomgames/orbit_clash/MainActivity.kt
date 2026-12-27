package com.loomgames.orbit_clash

import android.content.Context
import android.content.pm.ApplicationInfo
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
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
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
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
    private var bgmPlayer: GaplessWavPlayer? = null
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
                val volume = (call.argument<Number>("volume")?.toFloat() ?: 0.36f)
                    .coerceIn(0.0f, 1.0f)
                handler.post { playBgmOnBackground(id, volume) }
            }

            "setBgmVolume" -> {
                val volume = (call.argument<Number>("volume")?.toFloat() ?: 0.36f)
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
            releaseBgmPlayerOnly()
            currentBgmTrackId = pendingId
            pendingBgmTrackId = null
        } else {
            bgmPlayer?.pause()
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
        val player = bgmPlayer
        if (player != null && player.isAlive && currentBgmTrackId != null) {
            player.setVolume(0.0f)
            currentBgmVolume = 0.0f
            player.resume()
            fadeActivePlayerTo(targetBgmVolume, 260L)
        } else {
            val trackId = currentBgmTrackId
            releaseBgmPlayerOnly()
            if (trackId != null && bgmPaths.containsKey(trackId)) {
                startNewBgmPlayer(trackId)
            }
        }
    }

    private fun initBgmOnBackground(paths: Map<String, String>) {
        bgmPaths.clear()
        bgmPaths.putAll(paths)
        // If Dart requested a track before synthesis/caching completed, start it now.
        if (bgmShouldBePlaying && !audioPaused && bgmPlayer == null) {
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
                releaseBgmPlayerOnly()
                currentBgmTrackId = trackId
                pendingBgmTrackId = null
            }
            return
        }

        val existing = bgmPlayer
        if (existing != null && existing.isAlive && currentBgmTrackId == trackId && pendingBgmTrackId == null) {
            existing.resume()
            fadeActivePlayerTo(targetBgmVolume, 220L)
            return
        }

        cancelBgmFade()
        val oldPlayer = bgmPlayer
        if (oldPlayer != null && oldPlayer.isAlive) {
            pendingBgmTrackId = trackId
            fadeOutAndThen(oldPlayer, 250L) {
                releaseBgmPlayerOnly()
                val nextId = pendingBgmTrackId
                pendingBgmTrackId = null
                if (nextId != null && bgmShouldBePlaying && !audioPaused) {
                    startNewBgmPlayer(nextId)
                }
            }
        } else {
            releaseBgmPlayerOnly()
            pendingBgmTrackId = null
            startNewBgmPlayer(trackId)
        }
    }

    private fun setBgmVolumeOnBackground(volume: Float) {
        targetBgmVolume = volume
        // Do not cancel an in-flight crossfade; the next track will fade in to targetBgmVolume.
        if (audioPaused || !bgmShouldBePlaying || pendingBgmTrackId != null) return
        if (bgmPlayer != null) {
            fadeActivePlayerTo(targetBgmVolume, 200L)
        }
    }

    private fun stopBgmOnBackground() {
        bgmShouldBePlaying = false
        targetBgmVolume = 0.0f
        pendingBgmTrackId = null
        cancelBgmFade()
        val oldPlayer = bgmPlayer
        if (oldPlayer != null && oldPlayer.isAlive) {
            fadeOutAndThen(oldPlayer, 250L) {
                releaseBgmPlayerOnly()
                currentBgmTrackId = null
            }
        } else {
            releaseBgmPlayerOnly()
            currentBgmTrackId = null
        }
    }

    private fun startNewBgmPlayer(trackId: String) {
        currentBgmTrackId = trackId
        val path = bgmPaths[trackId] ?: return
        if (audioPaused || !bgmShouldBePlaying) return

        var player: GaplessWavPlayer? = null
        try {
            player = GaplessWavPlayer(path) { failedPlayer, errorCode ->
                if (isDebuggable) {
                    Log.w(TAG, "AudioTrack stream error=$errorCode for $trackId")
                }
                feedbackHandler?.post {
                    if (bgmPlayer === failedPlayer) {
                        releaseBgmPlayerOnly()
                        if (bgmShouldBePlaying && !audioPaused && currentBgmTrackId == trackId) {
                            startNewBgmPlayer(trackId)
                        }
                    }
                }
            }
            player.start(initialVolume = 0.0f)
            bgmPlayer = player
            currentBgmVolume = 0.0f
            fadeActivePlayerTo(targetBgmVolume, 300L)
        } catch (t: Throwable) {
            if (isDebuggable) {
                Log.w(TAG, "GaplessWavPlayer start failed for $trackId: ${t.message}")
            }
            player?.stopAndRelease()
            if (bgmPlayer === player) {
                bgmPlayer = null
                currentBgmVolume = 0.0f
            }
        }
    }

    private fun fadeActivePlayerTo(endVolume: Float, durationMs: Long) {
        val player = bgmPlayer ?: return
        cancelBgmFade()
        val startVol = currentBgmVolume
        val clampedEnd = endVolume.coerceIn(0.0f, 1.0f)
        val delta = clampedEnd - startVol
        if (kotlin.math.abs(delta) < 0.005f || durationMs <= 0L) {
            player.setVolume(clampedEnd)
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
                val active = bgmPlayer
                if (active !== player || !player.isAlive) {
                    activeFadeRunnable = null
                    return
                }
                step += 1
                if (step >= totalSteps) {
                    player.setVolume(clampedEnd)
                    currentBgmVolume = clampedEnd
                    activeFadeRunnable = null
                } else {
                    val t = step.toFloat() / totalSteps.toFloat()
                    val v = (startVol + delta * t).coerceIn(0.0f, 1.0f)
                    player.setVolume(v)
                    currentBgmVolume = v
                    handler.postDelayed(this, stepMs)
                }
            }
        }
        activeFadeRunnable = runnable
        handler.postDelayed(runnable, stepMs)
    }

    private fun fadeOutAndThen(player: GaplessWavPlayer, durationMs: Long, onComplete: () -> Unit) {
        val handler = feedbackHandler
        val startVol = currentBgmVolume
        if (handler == null || startVol <= 0.005f || durationMs <= 0L || !player.isAlive) {
            player.setVolume(0.0f)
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
                if (step >= totalSteps || !player.isAlive) {
                    player.setVolume(0.0f)
                    currentBgmVolume = 0.0f
                    activeFadeRunnable = null
                    onComplete()
                } else {
                    val t = step.toFloat() / totalSteps.toFloat()
                    val v = (startVol * (1.0f - t)).coerceIn(0.0f, 1.0f)
                    player.setVolume(v)
                    currentBgmVolume = v
                    handler.postDelayed(this, stepMs)
                }
            }
        }
        activeFadeRunnable = runnable
        handler.postDelayed(runnable, stepMs)
    }

    private fun cancelBgmFade() {
        val runnable = activeFadeRunnable
        if (runnable != null) {
            feedbackHandler?.removeCallbacks(runnable)
            activeFadeRunnable = null
        }
    }

    private fun releaseBgmPlayerOnly() {
        val player = bgmPlayer
        bgmPlayer = null
        currentBgmVolume = 0.0f
        player?.stopAndRelease()
    }

    private fun releaseBgmOnBackground() {
        cancelBgmFade()
        bgmShouldBePlaying = false
        currentBgmTrackId = null
        pendingBgmTrackId = null
        targetBgmVolume = 0.0f
        releaseBgmPlayerOnly()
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

    /**
     * Sample-accurate, zero-gap looping 16-bit PCM WAV player backed by [AudioTrack].
     *
     * Wraps reads seamlessly across the end of the WAV data chunk back to frame 0
     * inside a single PCM buffer, avoiding Android MediaPlayer's seek/flush loop gap.
     */
    private class GaplessWavPlayer(
        private val filePath: String,
        private val onStreamError: (GaplessWavPlayer, Int) -> Unit,
    ) {
        private data class WavInfo(
            val sampleRate: Int,
            val channels: Int,
            val frameSize: Int,
            val dataOffset: Long,
            val dataSize: Long,
        )

        private val stateLock = Object()
        private var raf: RandomAccessFile? = null
        private var audioTrack: AudioTrack? = null
        private var writerThread: Thread? = null

        @Volatile
        private var running: Boolean = false

        @Volatile
        private var paused: Boolean = false

        @Volatile
        private var released: Boolean = false

        val isAlive: Boolean
            get() = running && !released

        fun start(initialVolume: Float) {
            val file = RandomAccessFile(filePath, "r")
            val info = try {
                parseWavHeader(file)
            } catch (t: Throwable) {
                try {
                    file.close()
                } catch (_: Throwable) {
                }
                throw t
            }

            val channelMask = if (info.channels == 1) {
                AudioFormat.CHANNEL_OUT_MONO
            } else {
                AudioFormat.CHANNEL_OUT_STEREO
            }
            val encoding = AudioFormat.ENCODING_PCM_16BIT
            val minBuf = AudioTrack.getMinBufferSize(info.sampleRate, channelMask, encoding)
            if (minBuf <= 0) {
                file.close()
                throw IllegalStateException("Invalid AudioTrack minBufferSize=$minBuf")
            }

            // ~185ms buffer @ 44.1kHz stereo 16-bit for glitch-free playback across GC pauses.
            val rawBufSize = maxOf(minBuf * 4, 32768)
            val bufferSize = (rawBufSize / info.frameSize) * info.frameSize

            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_GAME)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build()

            val format = AudioFormat.Builder()
                .setEncoding(encoding)
                .setSampleRate(info.sampleRate)
                .setChannelMask(channelMask)
                .build()

            val track = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                AudioTrack.Builder()
                    .setAudioAttributes(attrs)
                    .setAudioFormat(format)
                    .setBufferSizeInBytes(bufferSize)
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .build()
            } else {
                @Suppress("DEPRECATION")
                AudioTrack(
                    attrs,
                    format,
                    bufferSize,
                    AudioTrack.MODE_STREAM,
                    AudioManager.AUDIO_SESSION_ID_GENERATE,
                )
            }

            if (track.state != AudioTrack.STATE_INITIALIZED) {
                track.release()
                file.close()
                throw IllegalStateException("AudioTrack failed to initialize")
            }

            track.setVolume(initialVolume.coerceIn(0.0f, 1.0f))
            file.seek(info.dataOffset)

            raf = file
            audioTrack = track
            running = true
            paused = false
            released = false

            track.play()

            val thread = Thread({ streamLoop(file, info, track) }, "OrbitClashBgmStream")
            writerThread = thread
            thread.start()
        }

        fun setVolume(volume: Float) {
            synchronized(stateLock) {
                val track = audioTrack ?: return
                if (released) return
                try {
                    track.setVolume(volume.coerceIn(0.0f, 1.0f))
                } catch (_: Throwable) {
                }
            }
        }

        fun pause() {
            synchronized(stateLock) {
                if (released || !running || paused) return
                paused = true
                try {
                    val track = audioTrack
                    if (track != null && track.playState == AudioTrack.PLAYSTATE_PLAYING) {
                        track.pause()
                    }
                } catch (_: Throwable) {
                }
                stateLock.notifyAll()
            }
        }

        fun resume() {
            synchronized(stateLock) {
                if (released || !running || !paused) return
                paused = false
                try {
                    val track = audioTrack
                    if (track != null && track.playState != AudioTrack.PLAYSTATE_PLAYING) {
                        track.play()
                    }
                } catch (_: Throwable) {
                }
                stateLock.notifyAll()
            }
        }

        fun stopAndRelease() {
            synchronized(stateLock) {
                running = false
                paused = false
                try {
                    val track = audioTrack
                    if (track != null && !released) {
                        track.pause()
                        track.flush()
                        track.stop()
                    }
                } catch (_: Throwable) {
                }
                stateLock.notifyAll()
            }
        }

        private fun streamLoop(file: RandomAccessFile, info: WavInfo, track: AudioTrack) {
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            // Exact multiple of frameSize so stereo frames never split across chunks.
            val chunkSize = (8192 / info.frameSize) * info.frameSize
            val chunk = ByteArray(chunkSize)
            var chunkValid = 0
            var chunkOffset = 0
            var posInData = 0L

            try {
                while (true) {
                    synchronized(stateLock) {
                        while (running && paused) {
                            try {
                                stateLock.wait()
                            } catch (_: InterruptedException) {
                                break
                            }
                        }
                        if (!running || released) return
                    }

                    if (chunkOffset >= chunkValid) {
                        val (filled, nextPos) = readWrapped(file, info, posInData, chunk, chunkSize)
                        chunkValid = filled
                        chunkOffset = 0
                        posInData = nextPos
                        if (chunkValid <= 0) break
                    }

                    val written: Int
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        synchronized(stateLock) {
                            if (!running || released) return
                            if (paused) continue
                            written = track.write(
                                chunk,
                                chunkOffset,
                                chunkValid - chunkOffset,
                                AudioTrack.WRITE_NON_BLOCKING,
                            )
                        }
                        if (written > 0) {
                            chunkOffset += written
                        } else if (written == 0) {
                            synchronized(stateLock) {
                                if (!running || released) return
                                if (!paused) {
                                    try {
                                        stateLock.wait(12L)
                                    } catch (_: InterruptedException) {
                                        break
                                    }
                                }
                            }
                        } else {
                            if (running) {
                                onStreamError(this, written)
                            }
                            break
                        }
                    } else {
                        written = track.write(chunk, chunkOffset, chunkValid - chunkOffset)
                        if (written > 0) {
                            chunkOffset += written
                        } else if (written < 0) {
                            if (running) {
                                onStreamError(this, written)
                            }
                            break
                        }
                    }
                }
            } catch (_: Throwable) {
                if (running) {
                    onStreamError(this, -1)
                }
            } finally {
                synchronized(stateLock) {
                    running = false
                    if (!released) {
                        released = true
                        try {
                            track.pause()
                            track.flush()
                            track.stop()
                        } catch (_: Throwable) {
                        }
                        try {
                            track.release()
                        } catch (_: Throwable) {
                        }
                        audioTrack = null
                    }
                }
                try {
                    file.close()
                } catch (_: Throwable) {
                }
                raf = null
            }
        }

        private fun readWrapped(
            file: RandomAccessFile,
            info: WavInfo,
            startPos: Long,
            dest: ByteArray,
            length: Int,
        ): Pair<Int, Long> {
            var filled = 0
            var pos = startPos
            var eofRetries = 0

            while (filled < length) {
                val remaining = info.dataSize - pos
                if (remaining <= 0L) {
                    pos = 0L
                    file.seek(info.dataOffset)
                    continue
                }
                val toRead = minOf((length - filled).toLong(), remaining).toInt()
                val n = file.read(dest, filled, toRead)
                if (n <= 0) {
                    eofRetries += 1
                    if (eofRetries > 2) break
                    pos = 0L
                    file.seek(info.dataOffset)
                    continue
                }
                eofRetries = 0
                filled += n
                pos += n
            }

            // Guarantee an integral number of audio frames.
            val alignedFilled = (filled / info.frameSize) * info.frameSize
            return Pair(alignedFilled, pos)
        }

        private fun parseWavHeader(file: RandomAccessFile): WavInfo {
            val fileLen = file.length()
            if (fileLen < 44L) {
                throw IllegalArgumentException("WAV file too small: $fileLen bytes")
            }

            val riff = ByteArray(12)
            file.seek(0L)
            file.readFully(riff)
            if (String(riff, 0, 4, Charsets.US_ASCII) != "RIFF" ||
                String(riff, 8, 4, Charsets.US_ASCII) != "WAVE"
            ) {
                throw IllegalArgumentException("Invalid RIFF/WAVE header")
            }

            var audioFormat = 0
            var channels = 0
            var sampleRate = 0
            var bitsPerSample = 0
            var dataOffset = -1L
            var dataSize = 0L

            val chunkHeader = ByteArray(8)
            while (file.filePointer + 8L <= fileLen) {
                file.readFully(chunkHeader)
                val chunkId = String(chunkHeader, 0, 4, Charsets.US_ASCII)
                val chunkSize = ByteBuffer.wrap(chunkHeader, 4, 4)
                    .order(ByteOrder.LITTLE_ENDIAN)
                    .int.toLong() and 0xFFFFFFFFL
                val chunkDataStart = file.filePointer

                if (chunkId == "fmt " && chunkSize >= 16L && chunkDataStart + 16L <= fileLen) {
                    val fmt = ByteArray(16)
                    file.readFully(fmt)
                    val bb = ByteBuffer.wrap(fmt).order(ByteOrder.LITTLE_ENDIAN)
                    audioFormat = bb.getShort(0).toInt() and 0xFFFF
                    channels = bb.getShort(2).toInt() and 0xFFFF
                    sampleRate = bb.getInt(4)
                    bitsPerSample = bb.getShort(14).toInt() and 0xFFFF
                } else if (chunkId == "data") {
                    dataOffset = chunkDataStart
                    dataSize = minOf(chunkSize, fileLen - chunkDataStart)
                }

                if (audioFormat != 0 && dataOffset >= 0L) {
                    break
                }

                // RIFF chunks are padded to even byte boundaries.
                val nextChunk = chunkDataStart + chunkSize + (chunkSize and 1L)
                if (nextChunk <= chunkDataStart || nextChunk > fileLen) break
                file.seek(nextChunk)
            }

            if (audioFormat != 1 || bitsPerSample != 16 || channels !in 1..2 || sampleRate <= 0) {
                throw IllegalArgumentException(
                    "Unsupported WAV format: fmt=$audioFormat ch=$channels sr=$sampleRate bits=$bitsPerSample",
                )
            }

            val frameSize = channels * 2
            val alignedDataSize = (dataSize / frameSize) * frameSize
            if (dataOffset < 0L || alignedDataSize < frameSize) {
                throw IllegalArgumentException("Invalid WAV data chunk")
            }

            return WavInfo(
                sampleRate = sampleRate,
                channels = channels,
                frameSize = frameSize,
                dataOffset = dataOffset,
                dataSize = alignedDataSize,
            )
        }
    }
}