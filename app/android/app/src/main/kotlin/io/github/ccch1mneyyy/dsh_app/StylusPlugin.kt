package io.github.ccch1mneyyy.dsh_app

import android.view.KeyEvent
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel

/** A mounted Dart board can outlive its Activity on the cached engine. */
internal class StylusPlugin : FlutterPlugin, EventChannel.StreamHandler {
    private lateinit var channel: EventChannel
    private var sink: EventChannel.EventSink? = null
    private var lastPrimaryUp: Long? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = EventChannel(binding.binaryMessenger, "dsh/stylus/events")
        channel.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setStreamHandler(null)
        onCancel(null)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        resetPress()
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        resetPress()
        sink = null
    }

    fun resetPress() {
        lastPrimaryUp = null
    }

    fun dispatch(code: Int, action: Int, time: Long): Boolean {
        val listener = sink ?: return false
        when (code) {
            KeyEvent.KEYCODE_STYLUS_BUTTON_SECONDARY, KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL -> {
                if (action != KeyEvent.ACTION_UP) return action == KeyEvent.ACTION_DOWN
            }
            KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY -> {
                if (action != KeyEvent.ACTION_UP) return false
                val previous = lastPrimaryUp
                if (previous == null || time - previous !in 0L..450L) {
                    lastPrimaryUp = time
                    return false
                }
                resetPress()
            }
            else -> return false
        }
        listener.success(mapOf("event" to "doubleTap", "source" to "android_stylus_key", "keyCode" to code))
        return true
    }
}
