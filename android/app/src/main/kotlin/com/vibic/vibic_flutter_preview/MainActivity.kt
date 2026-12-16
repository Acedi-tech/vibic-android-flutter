package com.vibic.vibic_flutter_preview

import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowInsets
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

class MainActivity : FlutterActivity() {
    private var keyboardEvents: EventChannel.EventSink? = null
    private var keyboardTarget: Int? = null
    private var notes: VideoNoteEncoder? = null
    private var media: MediaNetwork? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // PackageManager may wait on Binder. Keep the UI responsive during the probe.
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        notes = VideoNoteEncoder(applicationContext, messenger)
        media = MediaNetwork(applicationContext, messenger)
        val packages = applicationContext.packageManager
        MethodChannel(
            messenger, "vibic/push", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            if (call.method == "hasGoogleServices") {
                result.success(runCatching {
                    packages.getApplicationInfo("com.google.android.gms", 0).enabled
                }.getOrDefault(false))
            } else {
                result.notImplemented()
            }
        }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "vibic/keyboard_target")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    keyboardEvents = events
                    keyboardTarget?.let { events.success(it) }
                }

                override fun onCancel(arguments: Any?) {
                    keyboardEvents = null
                }
            })
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        notes?.close()
        notes = null
        media?.close()
        media = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return

        // Android dispatches the destination insets before the IME animation.
        // Observe them before FlutterView substitutes the insets for each frame.
        findViewById<View>(android.R.id.content)
            .setOnApplyWindowInsetsListener { view, insets ->
                val target = insets.getInsets(WindowInsets.Type.ime()).bottom
                if (target != keyboardTarget) {
                    keyboardTarget = target
                    keyboardEvents?.success(target)
                }
                view.onApplyWindowInsets(insets)
            }
    }
}
