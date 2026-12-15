package com.vibic.vibic_flutter_preview

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

internal class MediaNetwork(context: Context, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private val connectivity = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val main = Handler(Looper.getMainLooper())
    private var active: ConnectivityManager.NetworkCallback? = null
    private val wifi = EventChannel(messenger, "vibic/wifi")
    private val media = MethodChannel(
        messenger, "vibic/media", StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()
    )

    init {
        wifi.setStreamHandler(this)
        media.setMethodCallHandler { call, result ->
            if (call.method == "freeBytes") {
                result.success(runCatching { context.cacheDir.usableSpace }.getOrNull())
            } else result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        onCancel(null)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
            events.success(false)
            return
        }
        val callback = object : ConnectivityManager.NetworkCallback() {
            private fun emit(allowed: Boolean) {
                main.post { if (active === this) events.success(allowed) }
            }
            override fun onAvailable(network: Network) = emit(false)
            override fun onLost(network: Network) = emit(false)
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                emit(caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                    !caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) &&
                    caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED))
            }
        }
        active = callback
        runCatching { connectivity.registerDefaultNetworkCallback(callback) }
            .onFailure { active = null; events.success(false) }
    }

    override fun onCancel(arguments: Any?) {
        val callback = active ?: return
        active = null
        runCatching { connectivity.unregisterNetworkCallback(callback) }
    }

    fun close() {
        onCancel(null)
        wifi.setStreamHandler(null)
        media.setMethodCallHandler(null)
    }
}
