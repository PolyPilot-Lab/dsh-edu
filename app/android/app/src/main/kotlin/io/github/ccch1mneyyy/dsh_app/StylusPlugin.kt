package io.github.ccch1mneyyy.dsh_app

import android.view.KeyEvent
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel

/** A mounted Dart board can outlive its Activity on the cached engine. */
internal class StylusPlugin : FlutterPlugin, EventChannel.StreamHandler {
    private var channel: EventChannel? = null
    private var sink: EventChannel.EventSink? = null
    private var lastBarrelUp: Pair<Int, Long>? = null
    private var tailDownConsumed = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = EventChannel(binding.binaryMessenger, "dsh/stylus/events").also {
            it.setStreamHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setStreamHandler(null)
        channel = null
        onCancel(null)
        tailDownConsumed = false
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        lastBarrelUp = null
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        lastBarrelUp = null
        sink = null
    }

    fun resetPress() {
        lastBarrelUp = null
        tailDownConsumed = false
    }

    fun dispatch(code: Int, action: Int, time: Long, canceled: Boolean = false): Boolean {
        return when (code) {
            KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL -> {
                if (action == KeyEvent.ACTION_DOWN) {
                    if (canceled || sink == null) return false
                    tailDownConsumed = true
                    return true
                }
                if (action == KeyEvent.ACTION_UP) {
                    val hadDown = tailDownConsumed
                    tailDownConsumed = false
                    val listener = sink
                    if (!canceled && listener != null) {
                        listener.success(payload(code))
                    }
                    return hadDown
                }
                false
            }
            // Observe primary and secondary barrel releases passively so DOWN/UP stay
            // balanced in Android/Flutter keyboard state and match Dart hover release semantics.
            KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY, KeyEvent.KEYCODE_STYLUS_BUTTON_SECONDARY -> {
                val listener = sink ?: return false
                if (canceled || action != KeyEvent.ACTION_UP) return false
                val previous = lastBarrelUp
                if (previous != null && previous.first == code && time - previous.second in 0L..450L) {
                    lastBarrelUp = null
                    listener.success(payload(code))
                } else {
                    lastBarrelUp = code to time
                }
                false
            }
            else -> false
        }
    }

    private fun payload(code: Int) = mapOf(
        "event" to "doubleTap",
        "source" to "android_stylus_key",
        "keyCode" to code,
    )
}
