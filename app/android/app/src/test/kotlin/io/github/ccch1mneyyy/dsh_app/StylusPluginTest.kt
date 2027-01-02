package io.github.ccch1mneyyy.dsh_app

import android.view.KeyEvent
import io.flutter.plugin.common.EventChannel
import org.junit.Assert.*
import org.junit.Test

class StylusPluginTest {
    private fun listen(plugin: StylusPlugin): MutableList<Map<*, *>> {
        val events = mutableListOf<Map<*, *>>()
        plugin.onListen(null, object : EventChannel.EventSink {
            override fun success(event: Any?) { events.add(event as Map<*, *>) }
            override fun error(code: String, message: String?, details: Any?) = fail(code)
            override fun endOfStream() = fail("unexpected stream end")
        })
        return events
    }

    @Test fun hostChangeKeepsBoardListenerButNotHalfAPress() {
        val plugin = StylusPlugin()
        val events = listen(plugin)
        fun tapPrimary(downTime: Long, upTime: Long) {
            assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY, KeyEvent.ACTION_DOWN, downTime))
            assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY, KeyEvent.ACTION_UP, upTime))
        }

        tapPrimary(80, 100)
        plugin.resetPress()
        tapPrimary(180, 200)
        assertTrue(events.isEmpty())

        // Long press-2 dwell (>150ms) with UP-to-UP inside 450ms still emits once,
        // and both DOWN and UP stay observe-only (balanced forwarding to super).
        tapPrimary(250, 460)
        assertEquals(
            listOf(
                mapOf(
                    "event" to "doubleTap",
                    "source" to "android_stylus_key",
                    "keyCode" to KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY,
                ),
            ),
            events,
        )

        // Third release starts a fresh pair and does not double-fire.
        tapPrimary(500, 560)
        assertEquals(1, events.size)
    }

    @Test fun secondaryBarrelRequiresDoubleReleaseAndNeverCrossPairsWithPrimary() {
        val plugin = StylusPlugin()
        val events = listen(plugin)

        // Single secondary click must not emit (matches Dart hover double-release semantics).
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_SECONDARY, KeyEvent.ACTION_DOWN, 100))
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_SECONDARY, KeyEvent.ACTION_UP, 140))
        assertTrue(events.isEmpty())

        // Cross-button primary release within 450ms must not pair with secondary.
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY, KeyEvent.ACTION_DOWN, 200))
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY, KeyEvent.ACTION_UP, 240))
        assertTrue(events.isEmpty())

        // Two secondary releases within 450ms (even with >150ms dwell on press 2) emit once.
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_SECONDARY, KeyEvent.ACTION_DOWN, 300))
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_SECONDARY, KeyEvent.ACTION_UP, 340))
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_SECONDARY, KeyEvent.ACTION_DOWN, 420))
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_SECONDARY, KeyEvent.ACTION_UP, 640))
        assertEquals(
            listOf(
                mapOf(
                    "event" to "doubleTap",
                    "source" to "android_stylus_key",
                    "keyCode" to KeyEvent.KEYCODE_STYLUS_BUTTON_SECONDARY,
                ),
            ),
            events,
        )

        // Gap > 450ms, negative delta, canceled UP, and unrelated keycodes never emit.
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY, KeyEvent.ACTION_UP, 1000))
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY, KeyEvent.ACTION_UP, 1500))
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY, KeyEvent.ACTION_UP, 1400))
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY, KeyEvent.ACTION_UP, 1520, canceled = true))
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_A, KeyEvent.ACTION_DOWN, 1600))
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_A, KeyEvent.ACTION_UP, 1620))
        assertEquals(1, events.size)
    }

    @Test fun tailReleaseCannotToggleABoardThatSubscribedMidPress() {
        val plugin = StylusPlugin()
        val tail = KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL
        assertFalse(plugin.dispatch(tail, KeyEvent.ACTION_DOWN, 100))
        val events = listen(plugin)
        assertFalse(plugin.dispatch(tail, KeyEvent.ACTION_UP, 150))
        assertTrue(events.isEmpty())

        assertTrue(plugin.dispatch(tail, KeyEvent.ACTION_DOWN, 200))
        plugin.resetPress()
        assertFalse(plugin.dispatch(tail, KeyEvent.ACTION_UP, 250))
        assertTrue(events.isEmpty())
    }

    @Test fun tailPressRemainsConsumedButCannotTransferToAnotherListener() {
        val plugin = StylusPlugin()
        val tail = KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL
        val first = listen(plugin)
        assertTrue(plugin.dispatch(tail, KeyEvent.ACTION_DOWN, 100))
        plugin.onCancel(null)
        val second = listen(plugin)
        assertTrue(plugin.dispatch(tail, KeyEvent.ACTION_UP, 150))
        assertTrue(first.isEmpty())
        assertTrue(second.isEmpty())

        assertTrue(plugin.dispatch(tail, KeyEvent.ACTION_DOWN, 200))
        assertTrue(plugin.dispatch(tail, KeyEvent.ACTION_UP, 250))
        assertEquals(1, second.size)
    }

    @Test fun tailButtonConsumesBalancedDownUpPairsAcrossCancelAndUnsubscribe() {
        val plugin = StylusPlugin()
        val events = listen(plugin)

        assertTrue(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL, KeyEvent.ACTION_DOWN, 100))
        assertTrue(events.isEmpty())
        assertTrue(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL, KeyEvent.ACTION_UP, 150))
        assertEquals(
            listOf(
                mapOf(
                    "event" to "doubleTap",
                    "source" to "android_stylus_key",
                    "keyCode" to KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL,
                ),
            ),
            events,
        )

        // Canceled UP still consumes its matching DOWN without emitting.
        assertTrue(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL, KeyEvent.ACTION_DOWN, 200))
        assertTrue(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL, KeyEvent.ACTION_UP, 260, canceled = true))
        assertEquals(1, events.size)

        // Unsubscribing mid-press consumes the matching UP without emitting; later presses pass through.
        assertTrue(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL, KeyEvent.ACTION_DOWN, 300))
        plugin.onCancel(null)
        assertTrue(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL, KeyEvent.ACTION_UP, 340))
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL, KeyEvent.ACTION_DOWN, 400))
        assertFalse(plugin.dispatch(KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL, KeyEvent.ACTION_UP, 500))
        assertEquals(1, events.size)
    }
}
