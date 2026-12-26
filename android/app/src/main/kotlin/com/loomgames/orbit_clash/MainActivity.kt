package com.loomgames.orbit_clash

import android.content.Context
import android.content.pm.ApplicationInfo
import android.media.AudioAttributes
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
                handler.post { pauseSoundPoolOnBackground() }
            }

            "resumeAudio" -> {
                handler.post { resumeSoundPoolOnBackground() }
            }

            "disposeAudio" -> {
                handler.post { releaseSoundPoolOnBackground() }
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

    private fun pauseSoundPoolOnBackground() {
        try {
            soundPool?.autoPause()
        } catch (t: Throwable) {
            if (isDebuggable) {
                Log.w(TAG, "SoundPool autoPause failed: ${t.message}")
            }
        }
    }

    private fun resumeSoundPoolOnBackground() {
        try {
            soundPool?.autoResume()
        } catch (t: Throwable) {
            if (isDebuggable) {
                Log.w(TAG, "SoundPool autoResume failed: ${t.message}")
            }
        }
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
                releaseSoundPoolOnBackground()
                thread.quitSafely()
            }
        }
        super.onDestroy()
    }
}
