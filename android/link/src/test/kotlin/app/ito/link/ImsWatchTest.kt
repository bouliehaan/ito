package app.ito.link

import org.junit.Assert.assertEquals
import org.junit.Test

/** Wi-Fi Calling as shown, against a telephony that behaves like Android's. */
class ImsWatchTest {
    /** Tells a new listener the current state, and forgets every listener when it restarts. */
    private class Telephony : ImsSource {
        var state: String? = "wifi"
        var failure: Exception? = null
        val listeners = mutableListOf<(String) -> Unit>()

        override fun listen(heard: (String) -> Unit): () -> Unit {
            failure?.let { throw it }
            listeners += heard
            state?.let(heard)
            return { listeners -= heard }
        }
        fun change(s: String) { state = s; listeners.toList().forEach { it(s) } }
        fun restartSilently(now: String?) { listeners.clear(); state = now }
    }

    private val telephony = Telephony()
    private val waiting = ArrayDeque<Pair<Long, () -> Unit>>()
    private var changes = 0
    private val watch = ImsWatch(telephony, { ms, f -> waiting += ms to f }, { changes++ })

    /** Everything due now; with [time], what was put off as well. */
    private fun run(time: Boolean = false) {
        while (true) {
            val next = waiting.firstOrNull { it.first == 0L } ?: (if (time) waiting.firstOrNull() else null) ?: return
            waiting.remove(next)
            next.second()
        }
    }

    @Test
    fun aRestartOfTheImsServiceDoesNotLeaveItSayingOff() {
        watch.check(); run()
        assertEquals("wifi", watch.state)
        telephony.change("off"); run()
        assertEquals("a change shows without asking", "off", watch.state)
        // The service restarts and registers again; Android tells the old listener nothing.
        telephony.restartSilently("wifi"); run(time = true)
        assertEquals("off", watch.state)
        watch.check(); run()
        assertEquals("wifi", watch.state)
        telephony.change("registering"); run()
        assertEquals("and it listens again", "registering", watch.state)
    }

    @Test
    fun norSayingWifiWhenItWentDown() {
        watch.check(); run()
        telephony.restartSilently(null)
        telephony.failure = ImsSource.Down("no service")
        watch.check(); run()
        assertEquals("off", watch.state)
    }

    @Test
    fun noAnswerIsUnknownNotTheLastAnswer() {
        watch.check(); run()
        telephony.restartSilently(null)
        watch.check(); run()
        assertEquals("not yet: the answer may be on its way", "wifi", watch.state)
        run(time = true)
        assertEquals("unknown", watch.state)

        telephony.state = "wifi"
        watch.check(); run()
        telephony.failure = IllegalStateException("phone process is restarting")
        watch.check(); run()
        assertEquals("unknown", watch.state)
    }

    @Test
    fun askingAgainKeepsOneListenerAndReportsOnlyChanges() {
        repeat(5) { watch.check(); run(time = true) }
        assertEquals(1, telephony.listeners.size)
        assertEquals("unknown to wifi, once", 1, changes)
    }

    @Test
    fun aReplacedListenerIsNotBelieved() {
        watch.check(); run()
        val old = telephony.listeners.single()
        watch.check(); run()
        old("off"); run()
        assertEquals("wifi", watch.state)
    }
}
