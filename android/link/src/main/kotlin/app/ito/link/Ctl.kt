package app.ito.link

/**
 * `ctl`: pairing and the pinned Macs, for a script driving the phone over adb (for example
 * one that re-pairs the Mac after ito was reinstalled). The app reaches it only through
 * `dumpsys activity service app.ito/.BridgeService ctl <command>`: Android hands a service's
 * dump only to callers holding android.permission.DUMP (adb's shell, root, the system), so
 * no other app and nothing on the network can drive it. Answers are one line per fact.
 *
 *   identity             this phone's fingerprint (what the Mac pins)
 *   peers                pinned Macs: "<fingerprint> <name>" per line
 *   unpin <fp>|all       forget a pinned Mac (and drop its session)
 *   pair-open [seconds]  let one Mac pair (default 120 s), as the pairing button does
 *   pair-status          closed | open | connecting <mac> | code <6 digits> <mac>
 *   pair-accept <code>   yes, but only if that is the code on screen right now
 *   pair-cancel          close pairing
 */
class Ctl(private val link: PhoneLink, private val pins: Pins) {
    interface Pins {
        val fingerprint: String
        fun peers(): List<Pair<ByteArray, String>>
        fun unpin(key: ByteArray)
    }

    fun run(args: List<String>): String = when (args.firstOrNull()) {
        "identity" -> pins.fingerprint
        "peers" -> pins.peers().joinToString("\n") { (k, name) -> "${fingerprint(k)} $name" }.ifEmpty { "none" }
        "unpin" -> {
            val which = args.getOrNull(1) ?: return "error: unpin <fingerprint>|all"
            val gone = pins.peers().filter { (k, _) -> which == "all" || fingerprint(k) == which }
            gone.forEach { (k, _) -> pins.unpin(k); link.drop(k) }
            "unpinned ${gone.size}"
        }
        "pair-open" -> {
            val seconds = args.getOrNull(1)?.toLongOrNull()?.coerceIn(10, 600) ?: 120
            link.openPairing(seconds * 1000)
            "open ${seconds}s"
        }
        "pair-status" -> link.pairingState()
        "pair-accept" -> {
            val code = args.getOrNull(1)
            when {
                code == null || !code.matches(Regex("\\d{6}")) -> "error: pair-accept <6-digit code>"
                link.confirmPairingCode(code) -> "accepted"
                else -> "error: that is not the code being shown (${link.pairingState()})"
            }
        }
        "pair-cancel" -> { link.closePairing(); "closed" }
        else -> "usage: ctl identity | peers | unpin <fp>|all | pair-open [s] | pair-status | pair-accept <code> | pair-cancel"
    }

    companion object {
        /** The same 8 hex digits the Mac shows and pins against (Sas.fingerprint on the Mac). */
        fun fingerprint(pub: ByteArray) = sha256(pub).toHex().take(8)
    }
}
