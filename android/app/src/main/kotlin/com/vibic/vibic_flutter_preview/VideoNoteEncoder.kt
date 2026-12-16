package com.vibic.vibic_flutter_preview

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

@androidx.annotation.OptIn(UnstableApi::class)
internal class VideoNoteEncoder(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "vibic/video_note")
    private val main = Handler(Looper.getMainLooper())
    private val frames = Executors.newSingleThreadExecutor()
    private var active: Job? = null

    init {
        channel.setMethodCallHandler { call, result ->
            val path = call.argument<String>("video")
            when (call.method) {
                "prepare" -> {
                    val source = call.argument<String>("source")
                    val preview = call.argument<String>("thumbnail")
                    if (path == null || source == null || preview == null || active != null) {
                        result.error("unavailable", null, null)
                    } else {
                        val job = Job(path, preview, result)
                        active = job
                        try {
                            job.start(source)
                        } catch (_: Exception) {
                            job.cancel()
                        }
                    }
                }
                "cancel" -> {
                    active?.takeIf { it.path == path }?.cancel()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        active?.cancel()
        frames.shutdown()
    }

    private inner class Job(
        val path: String,
        val preview: String,
        val result: MethodChannel.Result
    ) : Transformer.Listener {
        var encoder: Transformer? = null

        fun start(source: String) {
            val media = MediaItem.Builder().setUri(Uri.fromFile(File(source)))
                .setClippingConfiguration(
                    MediaItem.ClippingConfiguration.Builder().setEndPositionMs(59_800).build()
                ).build()
            val crop = Presentation.createForWidthAndHeight(
                480, 480, Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP
            )
            val item = EditedMediaItem.Builder(media)
                .setEffects(Effects(emptyList(), listOf(crop))).build()
            val factory = DefaultEncoderFactory.Builder(context)
                .setRequestedVideoEncoderSettings(
                    VideoEncoderSettings.Builder().setBitrate(1_600_000).build()
                ).build()
            encoder = Transformer.Builder(context)
                .setEncoderFactory(factory)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .addListener(this).build()
            encoder!!.start(item, path)
        }

        fun cancel() {
            runCatching { encoder?.cancel() }
            finish(null)
        }

        override fun onError(
            composition: Composition, exportResult: ExportResult, exportException: ExportException
        ) = finish(null)

        override fun onCompleted(composition: Composition, exportResult: ExportResult) {
            if (active !== this) return
            encoder = null
            frames.execute {
                val data = runCatching { readOutput() }.getOrNull()
                main.post { finish(data) }
            }
        }

        private fun finish(data: Map<String, Int>?) {
            if (active !== this) return
            active = null
            if (data == null) result.error("encode_failed", null, null)
            else result.success(data)
        }

        // Inspect the encoded output. Never generate a preview from the uncropped input.
        private fun readOutput(): Map<String, Int> {
            val reader = MediaMetadataRetriever()
            try {
                reader.setDataSource(path)
                check(reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes")
                val duration = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)!!.toInt()
                val frame = checkNotNull(reader.getFrameAtTime(0))
                try {
                    File(preview).outputStream().use {
                        check(frame.compress(Bitmap.CompressFormat.JPEG, 78, it))
                    }
                    return mapOf("width" to frame.width, "height" to frame.height, "durationMs" to duration)
                } finally {
                    frame.recycle()
                }
            } finally {
                reader.release()
            }
        }
    }
}
