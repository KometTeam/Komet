package ru.komet.app

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.nio.ByteBuffer

object Mp4Concat {
    private const val VIDEO = "video"
    private const val AUDIO = "audio"

    fun concat(inputs: List<String>, output: String) {
        require(inputs.isNotEmpty()) { "no inputs" }
        val muxer = MediaMuxer(output, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var started = false
        var ok = false
        try {
            val tracks = HashMap<String, Int>()
            val steps = HashMap<String, Long>()
            var bufferSize = 1 shl 20
            val probe = MediaExtractor()
            try {
                probe.setDataSource(inputs.first())
                for (i in 0 until probe.trackCount) {
                    val format = probe.getTrackFormat(i)
                    val kind = kindOf(format) ?: continue
                    if (kind in tracks) continue
                    tracks[kind] = muxer.addTrack(format)
                    steps[kind] = defaultStep(kind, format)
                    if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                        bufferSize = maxOf(bufferSize, format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE))
                    }
                }
            } finally {
                probe.release()
            }
            check(tracks.isNotEmpty()) { "no audio or video tracks" }
            muxer.start()
            started = true

            val buffer = ByteBuffer.allocate(bufferSize)
            val info = MediaCodec.BufferInfo()
            var offsetUs = 0L
            for (path in inputs) {
                val extractor = MediaExtractor()
                try {
                    extractor.setDataSource(path)
                    val base = firstSampleUs(extractor)
                    var segmentEnd = offsetUs
                    for (i in 0 until extractor.trackCount) {
                        val kind = kindOf(extractor.getTrackFormat(i)) ?: continue
                        val target = tracks[kind] ?: continue
                        var step = steps[kind] ?: 0L
                        extractor.selectTrack(i)
                        extractor.seekTo(0, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                        var lastUs = -1L
                        while (true) {
                            val size = extractor.readSampleData(buffer, 0)
                            if (size < 0) break
                            val timeUs = extractor.sampleTime - base + offsetUs
                            if (lastUs >= 0 && timeUs > lastUs) step = timeUs - lastUs
                            val key = (extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0
                            info.set(0, size, timeUs, if (key) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                            muxer.writeSampleData(target, buffer, info)
                            lastUs = maxOf(lastUs, timeUs)
                            extractor.advance()
                        }
                        extractor.unselectTrack(i)
                        if (lastUs >= 0) segmentEnd = maxOf(segmentEnd, lastUs + step)
                    }
                    offsetUs = segmentEnd
                } finally {
                    extractor.release()
                }
            }
            ok = true
        } finally {
            try {
                if (started) muxer.stop()
            } catch (e: Exception) {
                ok = false
            }
            muxer.release()
            if (!ok) File(output).delete()
        }
    }

    private fun kindOf(format: MediaFormat): String? {
        val mime = format.getString(MediaFormat.KEY_MIME) ?: return null
        return when {
            mime.startsWith("video/") -> VIDEO
            mime.startsWith("audio/") -> AUDIO
            else -> null
        }
    }

    private fun defaultStep(kind: String, format: MediaFormat): Long {
        if (kind == AUDIO) {
            val rate = if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            } else {
                48000
            }
            return 1024L * 1_000_000L / maxOf(1, rate)
        }
        val fps = if (format.containsKey(MediaFormat.KEY_FRAME_RATE)) {
            format.getInteger(MediaFormat.KEY_FRAME_RATE)
        } else {
            30
        }
        return 1_000_000L / maxOf(1, fps)
    }

    private fun firstSampleUs(extractor: MediaExtractor): Long {
        var first = Long.MAX_VALUE
        for (i in 0 until extractor.trackCount) {
            if (kindOf(extractor.getTrackFormat(i)) == null) continue
            extractor.selectTrack(i)
            extractor.seekTo(0, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            val time = extractor.sampleTime
            if (time >= 0) first = minOf(first, time)
            extractor.unselectTrack(i)
        }
        return if (first == Long.MAX_VALUE) 0L else first
    }
}
