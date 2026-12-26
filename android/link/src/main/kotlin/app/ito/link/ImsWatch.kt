package app.ito.link

/** Where [ImsWatch] asks: Android's telephony, or a test's. */
interface ImsSource {
    /**
     * Listen for the registration state. A new listener is told the current state at once,
     * then every change, but only while the IMS service's process lives: when that restarts,
     * Android drops every listener without telling it. Returns how to stop listening.
     * Throws [Down] when there is no IMS service to ask, anything else when it can't tell.
     */
    fun listen(heard: (String) -> Unit): () -> Unit

    class Down(why: String) : Exception(why)
}

/**
 * Whether Wi-Fi Calling is up: asked again whenever it is about to be shown, never remembered.
 *
 * A listener registered once goes on showing the last thing it heard, which after a restart of
 * the IMS service is "off", for days, with calls working. (The V60's calling module restarts it
 * whenever calls need repair.) So [check] asks by listening afresh; the listener left in place
 * only makes changes show sooner. When nobody answers the state is "unknown", not the old one.
 *
 * [later] runs a block on one thread after a delay in ms; everything here happens on that thread.
 */
class ImsWatch(
    private val source: ImsSource,
    private val later: (Long, () -> Unit) -> Unit,
    private val onChange: () -> Unit,
) {
    @Volatile var state = "unknown"
        private set
    private var asked = 0
    private var stop: (() -> Unit)? = null

    fun check() = later(0) {
        val mine = ++asked
        var answered = false
        stop?.let { runCatching(it) }
        stop = null
        try {
            stop = source.listen { s ->
                later(0) {
                    if (mine == asked) {
                        answered = true
                        set(s)
                    }
                }
            }
            later(ANSWER_MS) { if (mine == asked && !answered) set("unknown") }
        } catch (e: ImsSource.Down) {
            set("off")
        } catch (e: Exception) {
            set("unknown")
        }
    }

    private fun set(s: String) {
        if (s == state) return
        state = s
        onChange()
    }

    companion object {
        const val ANSWER_MS = 5_000L
    }
}
