package com.offlinemusic.music_player

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import android.os.Process
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.tan

/** Measures how loud a file is, in the background, by decoding all of it. */
object LoudnessMeter {
    private val worker = Executors.newSingleThreadExecutor { task ->
        Thread {
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            task.run()
        }
    }
    private val main = Handler(Looper.getMainLooper())

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, "music_player/loudness").setMethodCallHandler { call, result ->
            if (call.method != "measure") return@setMethodCallHandler result.notImplemented()
            val file = call.arguments as String
            worker.execute {
                val reading = try {
                    measure(file)
                } catch (_: Exception) {
                    null // Damaged or unsupported file.
                }
                main.post { result.success(reading) }
            }
        }
    }

    private fun measure(file: String): List<Double>? {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(file)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)!!.startsWith("audio/")
            } ?: return null
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(format, null, null, 0)
            codec.start()

            var meter: R128? = null
            var float = false
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            while (true) {
                if (!inputDone) {
                    val i = codec.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val n = extractor.readSampleData(codec.getInputBuffer(i)!!, 0)
                        if (n < 0) {
                            codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(i, 0, n, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 10_000)
                if (o < 0) continue
                if (info.size > 0) {
                    if (meter == null) {
                        val out = codec.outputFormat
                        float = out.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                            out.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                        meter = R128(
                            out.getInteger(MediaFormat.KEY_SAMPLE_RATE),
                            out.getInteger(MediaFormat.KEY_CHANNEL_COUNT),
                        )
                    }
                    val data = codec.getOutputBuffer(o)!!
                    data.position(info.offset).limit(info.offset + info.size)
                    meter.add(data.order(ByteOrder.nativeOrder()), float)
                }
                codec.releaseOutputBuffer(o, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
            }
            return meter?.result()
        } finally {
            codec?.release()
            extractor.release()
        }
    }
}

/**
 * Integrated loudness as defined by ITU-R BS.1770 / EBU R128. Also finds the
 * silence at both ends, meaning whatever stays below -50 dB.
 */
private class R128(private val rate: Int, private val channels: Int) {
    /** One second-order filter with its own state per channel. */
    private class Filter(
        val b0: Double, val b1: Double, val b2: Double,
        val a1: Double, val a2: Double, channels: Int,
    ) {
        val z1 = DoubleArray(channels)
        val z2 = DoubleArray(channels)

        fun run(ch: Int, x: Double): Double {
            val y = b0 * x + z1[ch]
            z1[ch] = b1 * x - a1 * y + z2[ch]
            z2[ch] = b2 * x - a2 * y
            return y
        }
    }

    private val shelf: Filter // The head's effect on high notes.
    private val highPass: Filter // Hearing is less sensitive to deep bass.

    init {
        var k = tan(PI * 1681.974450955533 / rate)
        var q = 0.7071752369554196
        val vh = 10.0.pow(3.999843853973347 / 20)
        val vb = vh.pow(0.4996667741545416)
        var a0 = 1 + k / q + k * k
        shelf = Filter(
            (vh + vb * k / q + k * k) / a0, 2 * (k * k - vh) / a0, (vh - vb * k / q + k * k) / a0,
            2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0, channels,
        )
        k = tan(PI * 38.13547087602444 / rate)
        q = 0.5003270373238773
        a0 = 1 + k / q + k * k
        highPass = Filter(1.0, -2.0, 1.0, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0, channels)
    }

    /** Energy per 100 ms; four in a row make one 400 ms block. */
    private val steps = ArrayList<Double>()
    private val stepFrames = rate / 10
    private var frames = 0
    private var energy = 0.0
    private var peak = 0.0
    private var channel = 0
    private var count = 0L // Frames so far.
    private var firstSound = -1L
    private var lastSound = -1L

    fun add(data: ByteBuffer, float: Boolean) {
        if (float) {
            val s = data.asFloatBuffer()
            while (s.hasRemaining()) sample(s.get().toDouble())
        } else {
            val s = data.asShortBuffer()
            while (s.hasRemaining()) sample(s.get() / 32768.0)
        }
    }

    private fun sample(x: Double) {
        peak = max(peak, abs(x))
        if (abs(x) > SILENCE) {
            if (firstSound < 0) firstSound = count
            lastSound = count
        }
        val y = highPass.run(channel, shelf.run(channel, x))
        energy += y * y
        if (++channel < channels) return
        channel = 0
        count++
        if (++frames < stepFrames) return
        steps.add(energy / stepFrames)
        frames = 0
        energy = 0.0
    }

    private fun lufs(e: Double) = if (e <= 0) -120.0 else -0.691 + 10 * log10(e)

    fun result(): List<Double> {
        val blocks = (3 until steps.size).map {
            (steps[it] + steps[it - 1] + steps[it - 2] + steps[it - 3]) / 4
        }
        // Silence, then passages far quieter than the rest, don't count.
        val audible = blocks.filter { lufs(it) > -70 }
        if (audible.isEmpty()) return listOf(-70.0, -70.0, 0.0, 0.0)
        val gate = lufs(audible.average()) - 10
        val level = lufs(audible.filter { lufs(it) > gate }.average())
        val end = if (count - lastSound > rate) lastSound * 1000.0 / rate else 0.0
        return listOf(
            level,
            if (peak > 0) 20 * log10(peak) else -70.0,
            max(firstSound, 0L) * 1000.0 / rate,
            end,
        )
    }

    private companion object {
        const val SILENCE = 0.00316 // -50 dB
    }
}
