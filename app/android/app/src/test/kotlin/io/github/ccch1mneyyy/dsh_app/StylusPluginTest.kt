package io.github.ccch1mneyyy.dsh_app

import android.view.KeyEvent
import io.flutter.plugin.common.EventChannel
import org.junit.Assert.*
import org.junit.Test

class StylusPluginTest {
    @Test fun hostChangeKeepsBoardListenerButNotHalfAPress() {
        val plugin = StylusPlugin()
        val events = mutableListOf<Any?>()
        fun press(time: Long) = plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY, KeyEvent.ACTION_UP, time)
        plugin.onListen(null, object : EventChannel.EventSink {
            override fun success(event: Any?) { events.add(event) }
            override fun error(code: String, message: String?, details: Any?) = fail(code)
            override fun endOfStream() = fail("unexpected stream end")
        })
        assertFalse(press(100))
        plugin.resetPress()
        assertFalse(press(200))
        assertTrue(press(350))
        assertEquals("doubleTap", (events.single() as Map<*, *>)["event"])
        plugin.onCancel(null)
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL, KeyEvent.ACTION_DOWN, 400))
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL, KeyEvent.ACTION_UP, 500))
        assertEquals(1, events.size)
    }
}
