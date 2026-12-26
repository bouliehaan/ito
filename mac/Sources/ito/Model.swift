import AppKit
import CoreGraphics
import Foundation
import ItoKit
import os
import SwiftUI

private let audioLog = Logger(subsystem: "app.ito", category: "audio")

struct PhoneInfo: Equatable {
    var name = "", model = "", android = "", number = "", fingerprint = ""
    var system = false
    var callAudio = "unknown"
    var smsOK = true
    var battery: Int?
    var plugged = true
    var charging = false
    var wifi = false
    var ims = "unknown"
    /// The phone can tell a wall: its hello has "wall" (null while none is set).
    var wallCapable = false
    var wall: WallInfo?
}

struct CallInfo: Equatable {
    var id: String
    var state: String
    var number: String
    var name: String
    var dir: String
    var since: Int64
    var audio: Bool
    var full: Bool
    var title: String { name.isEmpty ? Numbers.pretty(number) : name }
}

/// A message you sent that the phone has not stored yet.
struct Echo: Equatable {
    var cid: String
    var thread: String
    var body: String
    var date: Int64
    var failed = false
}

/// Where the main window is. `phone` is "no phone paired yet": the window is the pairing screen.
enum Place: String { case messages, calls, phone }

/// The sidebar's mailboxes.
enum ThreadFilter { case all, unread, groups }

@MainActor
final class AppModel: ObservableObject, LinkDelegate {
    let identity: Identity
    let link: LinkClient
    let store: Store
    let audio = CallAudio()
    let notifier = Notifier()

    @Published var linkState: LinkClient.State = .unpaired
    @Published var found: [LinkClient.Found] = []
    @Published var phone = PhoneInfo()
    @Published var threads: [ThreadSummary] = []
    @Published var section: Place = .messages { didSet { if section == .messages { markSelectedRead() } } }
    @Published var threadFilter: ThreadFilter = .all
    @Published var selected: String? { didSet { markSelectedRead() } }
    @Published var missedOnly = false
    @Published var selectedCall: Int64?
    @Published var composing = false
    @Published var call: CallInfo?
    @Published var callMuted = false { didSet { audio.muted = callMuted } }
    @Published var syncing = false
    @Published var notice: String?
    @Published var echoes: [Echo] = []
    @Published var photos: [String: NSImage] = [:]
    @Published var parts: [Int64: NSImage] = [:]
    @Published var manualHost: String = UserDefaults.standard.string(forKey: "manualHost") ?? "" {
        didSet {
            UserDefaults.standard.set(manualHost, forKey: "manualHost")
            link.manualHost = manualHost.isEmpty ? nil : manualHost
        }
    }

    /// Unsent text per thread. Not published: typing must not re-render the thread list.
    var drafts: [String: String] = [:]
    private(set) var built: [String: (numbers: [String], messages: [Message])] = [:]
    private var rebuildQueued = false
    private var smsIds = Set<Int64>()
    private var mmsIds = Set<Int64>()
    private var contactRows: [[String: Any]] = []
    private var partChunks: [Int64: [Int: Data]] = [:]
    private var wantAudio: String?
    /// The call whose audio the phone has carried here. Before that, a call this Mac dialed
    /// or answered already has its audio running here, with nothing on the wire yet.
    private var hadAudio: String?
    private var earlyStart = 0
    private var selectNumberAfterSend: String?
    private var selectGroupCid: String?
    private var notifyAfterSms: Int64 = .max
    private var notifyAfterCall: Int64 = .max

    /// The debug-only snapshot and audio test runs (see App.swift) must not touch the real
    /// Keychain or history, nor knock the real ito off the link with the same key. They don't
    /// ring or post banners either: someone may be working at this Mac.
    #if DEBUG
    static let scratch: Bool = {
        let env = ProcessInfo.processInfo.environment
        return preview || env["ITO_SNAPSHOT"] != nil || env["ITO_AUDIOTEST"] != nil || env["ITO_CALLTEST"] != nil
    }()
    /// A window left open to look at (see Preview): no calls, so no microphone.
    static let preview = ProcessInfo.processInfo.environment["ITO_PREVIEW"] != nil
    #else
    static let scratch = false
    static let preview = false
    #endif

    init() {
        let scratch = Self.scratch
        identity = scratch ? Identity(inMemory: true) : Identity()
        let path = scratch
            ? FileManager.default.temporaryDirectory.appendingPathComponent("ito-snapshot-\(UUID().uuidString)/ito.sqlite")
            : Store.defaultURL()
        store = (try? Store(path: path)) ?? { fatalError("cannot open the local store at \(path.path)") }()
        link = LinkClient(identity: identity)
        link.delegate = self
        link.isolated = scratch
        link.manualHost = manualHost.isEmpty ? nil : manualHost
        audio.onFrame = { [weak link, stats = callStats] frame in
            stats.out(frame)
            link?.sendAudio(frame)
        }
        audio.onError = { [weak self] error in self?.notice = "call audio: \(error.localizedDescription)" }
        notifier.model = self
        // The first Keychain reads can wait on a password prompt after an update: do them off
        // the main thread so the window opens regardless. Views read `paired`.
        DispatchQueue.global(qos: .userInitiated).async { [identity] in
            identity.preload()
            let p = identity.phone
            let refused = identity.refused
            DispatchQueue.main.async {
                self.paired = p
                if let refused { self.notice = refused.description }
                if p == nil { self.section = .phone }
            }
        }
        rebuild()
        link.start()
        if !scratch { startControl() }
        // After sleep the old connection is usually dead; check now rather than at the next ping.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.link.reconnectNow() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.markSelectedRead() }
        }
    }

    var linked: Bool { if case .linked = linkState { return true } else { return false } }
    var unreadTotal: Int { threads.reduce(0) { $0 + $1.unread } }
    var missedCalls: [CallRow] { store.calls.values.filter(\.missed).sorted { $0.d > $1.d } }

    // MARK: LinkDelegate

    func linkStateChanged(_ state: LinkClient.State) {
        // Never a Keychain read here: this is the main thread, and a read can wait on a prompt.
        paired = identity.knownPhone
        let wasLinked = linked
        linkState = state
        if wasLinked && !linked { unreachableSince = Date() }
        // Asked for and not here yet: ask again on the next link.
        if !linked { askedPhotos = Set(photos.keys) }
        // Paired, by hand or by a script: the pairing screen is done.
        if section == .phone, paired != nil, !isPairing { section = .messages }
        if case .linked = state {
            unreachableSince = nil
            // What the Mac already had: anything newer, unread, arrived while it was away.
            // Zero means a first import of the whole history, which never notifies.
            caughtUpFrom = store.maxSms > 0 ? (store.maxSms, store.maxCall) : nil
            syncing = true
            // Notify only for what arrives after this sync, never for history.
            notifyAfterSms = .max
            notifyAfterCall = .max
            link.send(["t": "sync", "sms": store.maxSms, "mms": store.maxMms, "calls": store.maxCall, "contacts": store.contactsHash])
        }
    }

    func linkFound(_ phones: [LinkClient.Found]) { found = phones }

    func linkAudio(_ frame: Data) {
        callStats.into(frame)
        audio.play(frame)
    }

    /// Frame counts and peak levels both ways, logged every 5 s during a call
    /// (`log show --predicate 'process == "ito"'`). Tells "silent" from "not arriving".
    let callStats = CallStats()
    private var statsTimer: Timer?

    func linkReceived(_ m: [String: Any]) {
        switch m["t"] as? String ?? "" {
        case "hello":
            phone.name = m["name"] as? String ?? ""
            phone.model = m["model"] as? String ?? ""
            phone.android = m["android"] as? String ?? ""
            phone.number = m["number"] as? String ?? ""
            phone.fingerprint = m["fp"] as? String ?? ""
            phone.system = m["system"] as? Bool ?? false
            phone.callAudio = m["callAudio"] as? String ?? "unknown"
            phone.smsOK = m["sms"] as? Bool ?? true
            phone.wallCapable = m.keys.contains("wall")
            phone.wall = WallInfo(m["wall"])
        case "status":
            phone.battery = (m["batt"] as? NSNumber)?.intValue
            phone.plugged = m["plugged"] as? Bool ?? true
            phone.charging = m["charging"] as? Bool ?? false
            phone.wifi = m["wifi"] as? Bool ?? false
            phone.ims = m["ims"] as? String ?? "unknown"
            watchBattery()
        case "sms":
            let rows = m["rows"] as? [[String: Any]] ?? []
            store.upsertSms(rows)
            if !syncing { notifyNewTexts(rows) }
            settleEchoes(rows)
            rebuild()
        case "sms.ids":
            (m["ids"] as? [NSNumber] ?? []).forEach { smsIds.insert($0.int64Value) }
            if m["done"] as? Bool == true { store.keepOnlySms(smsIds); smsIds = []; rebuild() }
        case "mms":
            store.upsertMms(m["rows"] as? [[String: Any]] ?? [])
            rebuild()
        case "mms.ids":
            (m["ids"] as? [NSNumber] ?? []).forEach { mmsIds.insert($0.int64Value) }
            if m["done"] as? Bool == true { store.keepOnlyMms(mmsIds); mmsIds = []; rebuild() }
        case "contacts":
            contactRows += m["rows"] as? [[String: Any]] ?? []
            if m["done"] as? Bool == true {
                store.replaceContacts(contactRows, hash: m["hash"] as? String)
                contactRows = []
                rebuild()
            }
        case "calls":
            let rows = m["rows"] as? [[String: Any]] ?? []
            store.upsertCalls(rows)
            if !syncing {
                for r in rows {
                    guard let id = (r["id"] as? NSNumber)?.int64Value, id > notifyAfterCall, let c = store.calls[id] else { continue }
                    notifyAfterCall = id
                    if c.missed { notifier.missedCall(from: c.nm.isEmpty ? displayName(c.n) : c.nm) }
                }
            }
            objectWillChange.send()
        case "groups":
            store.replaceGroups(m["groups"] as? [[String: Any]] ?? [])
            rebuild()
        case "group.saved":
            if let cid = m["cid"] as? String, cid == selectGroupCid, let id = m["id"] as? String {
                selectGroupCid = nil
                section = .messages
                selected = "g:" + id
            }
        case "sent":
            if m["ok"] as? Bool == false, let cid = m["cid"] as? String {
                if let i = echoes.firstIndex(where: { $0.cid == cid }) { echoes[i].failed = true }
                let to = m["to"] as? String ?? ""
                notice = "not sent to \(store.name(for: to) ?? Numbers.pretty(to))"
            }
        case "call":
            onCall(m)
        case "photo":
            if let k = m["k"] as? String, let b64 = m["jpeg"] as? String, let data = Data(base64Encoded: b64), let img = NSImage(data: data) {
                photos[k] = img
            }
        case "mmspart":
            onPart(m)
        case "synced":
            syncing = false
            notifyAfterSms = store.maxSms
            notifyAfterCall = store.maxCall
            announceCatchUp()
            // Whatever was read here while the link was down, so its wall cards come down too.
            let since = Int64(Date().timeIntervalSince1970 * 1000) - 12 * 3_600_000
            wallSeen = wallSeen.filter { $0.value > since }
            tellWallSeen(wallSeen)
        case "wall":
            phone.wallCapable = true
            phone.wall = WallInfo(m["wall"])
        case "error":
            notice = (m["msg"] as? String) ?? "the phone could not do that"
        default:
            break
        }
    }

    // MARK: threads

    func rebuild() {
        guard !rebuildQueued else { return }
        rebuildQueued = true
        DispatchQueue.main.async { [self] in
            rebuildQueued = false
            contactCache = [:]
            built = Conversations.build(store, ownNumber: phone.number)
            threads = Conversations.threads(store, built: built)
            if let n = selectNumberAfterSend, let t = threads.first(where: { $0.group == nil && $0.numbers.contains { Numbers.key($0) == n } }) {
                selectNumberAfterSend = nil
                selected = t.id
            }
            markSelectedRead()
        }
    }

    func messages(_ key: String) -> [Message] { built[key]?.messages ?? [] }

    func thread(_ key: String) -> ThreadSummary? { threads.first { $0.id == key } }

    func displayName(_ number: String) -> String { store.name(for: number) ?? Numbers.pretty(number) }

    /// The store looks through every contact; a list asks for each row, so remember.
    func contact(for number: String) -> Contact? {
        let k = Numbers.key(number)
        if let hit = contactCache[k] { return hit }
        let c = store.contact(for: number)
        contactCache[k] = .some(c)
        return c
    }
    private var contactCache: [String: Contact?] = [:]

    /// A contact's picture, asked for once per link, when somebody's row first shows.
    func loadPhoto(of number: String) {
        guard linked, let c = contact(for: number), c.ph, askedPhotos.insert(c.k).inserted else { return }
        link.send(["t": "photo", "k": c.k])
    }
    private var askedPhotos = Set<String>()

    // MARK: while the Mac was away

    @Published var unreachableSince: Date?
    /// The paired phone, mirrored from the Keychain for the views (never read it per render).
    @Published var paired: Identity.Phone?
    /// The control socket scripts pair through (ControlExt.swift); nil in scratch runs.
    var controlServer: ControlServer?
    private var caughtUpFrom: (sms: Int64, calls: Int64)?

    /// Texts and missed calls that came in while the link was down arrive with the catch-up
    /// sync, which never notifies (so history can't spam). Say so once instead.
    private func announceCatchUp() {
        guard let from = caughtUpFrom else { return }
        caughtUpFrom = nil
        let texts = store.sms.values.filter { $0.id > from.sms && $0.incoming && $0.r == 0 && !$0.rl }.sorted { $0.d < $1.d }
        if texts.count > 3 {
            let who = Array(Set(texts.map { displayName($0.a) })).sorted().prefix(4).joined(separator: ", ")
            notifier.alert(title: "\(texts.count) texts while the phone was away", body: who)
        } else {
            for s in texts {
                notifier.text(title: displayName(s.a), body: s.b, thread: s.g.map { "g:" + $0 } ?? "t:\(s.th)")
            }
        }
        for c in store.calls.values where c.id > from.calls && c.missed {
            notifier.missedCall(from: c.nm.isEmpty ? displayName(c.n) : c.nm)
        }
    }

    // MARK: the phone's health

    private var warnedBattery = false
    private var imsDownSince: Date?
    private var warnedIms = false

    /// Two things worth a notification wherever the phone is: a battery about to die
    /// (once, like the phone's own warning), and Wi-Fi Calling gone while on Wi-Fi (texts
    /// and calls stop working). Being unplugged is not one of them.
    private func watchBattery() {
        if phone.charging || (phone.battery ?? 100) > 20 { warnedBattery = false }
        if !phone.charging, let b = phone.battery, b <= 15, !warnedBattery {
            warnedBattery = true
            notifier.alert(title: "Phone battery low", body: "\(b)%, not charging")
        }
        if phone.ims == "wifi" || phone.ims == "cellular" || phone.ims == "registering" {
            imsDownSince = nil
            warnedIms = false
        } else if phone.ims != "unknown" {
            if imsDownSince == nil { imsDownSince = Date() }
            if !warnedIms, let since = imsDownSince, Date().timeIntervalSince(since) > 180 {
                warnedIms = true
                notifier.alert(title: "Wi-Fi Calling is down on the phone", body: "Texts and calls may not go through until it comes back.")
            }
        }
    }

    private func markSelectedRead() {
        guard NSApp?.isActive == true, section == .messages, let key = selected, let last = messages(key).last else { return }
        store.markRead(key, upTo: last.date)
        if last.date > (wallSeen[key] ?? 0), someoneHere {
            wallSeen[key] = last.date
            tellWallSeen([key: last.date])
        }
        if let i = threads.firstIndex(where: { $0.id == key }), threads[i].unread > 0 {
            threads = Conversations.threads(store, built: built)
        }
        notifier.clear(thread: key)
    }

    /// Only what arrives after the first sync of this launch: history never notifies.
    private func notifyNewTexts(_ rows: [[String: Any]]) {
        for r in rows {
            guard let id = (r["id"] as? NSNumber)?.int64Value, id > notifyAfterSms else { continue }
            notifyAfterSms = id
            guard let s = store.sms[id], s.incoming, !s.rl else { continue }
            let key = s.g.map { "g:" + $0 } ?? "t:\(s.th)"
            if NSApp?.isActive == true && selected == key && section == .messages { continue }
            let who = displayName(s.a)
            let title = s.g.flatMap { g in store.groups.first { $0.id == g }?.name }.map { "\(who) · \($0)" } ?? who
            notifier.text(title: title, body: s.b, thread: key)
        }
    }

    // MARK: the wall

    /// Hand the phone the line enable-ito printed on the wall. Answers why not, when it can't.
    func setWall(_ line: String) -> String? {
        guard linked else { return "the phone has to be linked to change this." }
        guard phone.wallCapable else { return "the app on the phone is older than this one. update it, then try again." }
        guard let w = WallInfo.parse(line: line) else { return "that isn't the line enable-ito prints: http://<wall>:43761 <key>" }
        link.send(["t": "wall", "url": w.url, "key": w.key])
        return nil
    }

    func clearWall() {
        link.send(["t": "wall", "url": NSNull()])
    }

    /// What has been read here by someone actually at this Mac, to send again after a reconnect.
    private var wallSeen: [String: Int64] = [:]

    /// Read here: the phone takes those conversations' cards off the wall.
    private func tellWallSeen(_ marks: [String: Int64]) {
        guard phone.wallCapable, !marks.isEmpty else { return }
        link.send(["t": "seen", "marks": marks])
    }

    /// Input in the last minute. A conversation left open on a Mac nobody is sitting at
    /// counts as read here (no banner), but it has not been read, and the wall is for exactly
    /// that: its card stays up until someone is back, or its two hours are over.
    private var someoneHere: Bool {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 60
    }

    // MARK: sending

    func send(_ text: String, to key: String) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        let cid = UUID().uuidString
        if key.hasPrefix("g:") {
            link.send(["t": "gsend", "g": String(key.dropFirst(2)), "body": body, "cid": cid])
        } else if key.hasPrefix("new:") {
            let n = String(key.dropFirst(4))
            link.send(["t": "send", "to": [n], "body": body, "cid": cid])
            selectNumberAfterSend = Numbers.key(n)
        } else {
            guard let numbers = built[key]?.numbers, numbers.count == 1 else { return }
            link.send(["t": "send", "to": numbers, "body": body, "cid": cid])
        }
        echoes.append(Echo(cid: cid, thread: key, body: body, date: Int64(Date().timeIntervalSince1970 * 1000)))
    }

    /// Drop the local echo once the phone's stored copy shows up.
    private func settleEchoes(_ rows: [[String: Any]]) {
        guard !echoes.isEmpty else { return }
        let sent = rows.filter { ($0["ty"] as? NSNumber)?.intValue != 1 }.compactMap { $0["b"] as? String }.map(Conversations.stripIntro)
        echoes.removeAll { e in sent.contains(e.body) || Int64(Date().timeIntervalSince1970 * 1000) - e.date > 120_000 }
    }

    /// Open (or start) the one-to-one thread with a number.
    func open(number: String) {
        let k = Numbers.key(number)
        section = .messages
        if let t = threads.first(where: { $0.group == nil && $0.numbers.count == 1 && Numbers.key($0.numbers[0]) == k }) {
            selected = t.id
        } else {
            selected = "new:" + number
        }
    }

    func saveGroup(id: String?, name: String, members: [String], relay: Bool) {
        let cid = UUID().uuidString
        if id == nil { selectGroupCid = cid }
        var g: [String: Any] = ["name": name, "members": members, "relay": relay]
        if let id { g["id"] = id }
        link.send(["t": "group.save", "cid": cid, "g": g])
    }

    func deleteGroup(_ id: String) {
        link.send(["t": "group.delete", "id": id])
        if selected == "g:" + id { selected = nil }
    }

    func refile(_ smsId: Int64, to group: String?) {
        link.send(["t": "refile", "id": smsId, "g": group as Any? ?? NSNull()])
    }

    func loadPart(_ pid: Int64) {
        guard parts[pid] == nil, partChunks[pid] == nil else { return }
        partChunks[pid] = [:]
        link.send(["t": "mmspart", "pid": pid])
    }

    private func onPart(_ m: [String: Any]) {
        guard let pid = (m["pid"] as? NSNumber)?.int64Value else { return }
        if m["missing"] as? Bool == true { partChunks[pid] = nil; return }
        guard let i = (m["i"] as? NSNumber)?.intValue, let n = (m["n"] as? NSNumber)?.intValue,
              let data = (m["data"] as? String).flatMap({ Data(base64Encoded: $0) }) else { return }
        partChunks[pid, default: [:]][i] = data
        if partChunks[pid]?.count == n {
            let whole = (0..<n).reduce(into: Data()) { $0.append(partChunks[pid]?[$1] ?? Data()) }
            partChunks[pid] = nil
            parts[pid] = NSImage(data: whole)
        }
    }

    // MARK: calls

    func dial(_ number: String) {
        let n = number.filter { $0.isNumber || $0 == "+" || $0 == "*" || $0 == "#" }
        guard !n.isEmpty else { return }
        if Self.preview { notice = "Calls are off in this preview."; return }
        wantAudio = "dial"
        callMuted = false
        // Audio now, not when the phone reports the call: a Bluetooth headset switches to
        // call mode (and plays its tone) while the phone dials, before anyone picks up.
        startAudioEarly()
        link.send(["t": "dial", "n": n])
    }

    /// Answers once a Bluetooth headset has switched to call mode, so its tone and the
    /// switch come before the caller's hello instead of over it. They hear one more ring
    /// at most; never more than 2.5 s.
    func answer() {
        guard let c = call else { return }
        wantAudio = c.id
        callMuted = false
        let id = c.id
        var sent = false
        let send = { [weak self] in
            guard let self, !sent else { return }
            sent = true
            guard self.call?.id == id, self.call?.state == "ringing" else { return }
            self.link.send(["t": "answer", "id": id])
        }
        startAudioEarly()
        audio.whenSettled(send)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: send)
    }

    /// The call's audio before the phone carries it. If the phone never does (the dial
    /// failed, the call went elsewhere), let the mic and the headset go again.
    private func startAudioEarly() {
        startAudio()
        earlyStart += 1
        let token = earlyStart
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.earlyStart == token, self.hadAudio == nil || self.hadAudio != self.wantAudio else { return }
            self.stopAudio()
            // A dial the phone never placed: a call placed later on the phone itself stays there.
            if self.wantAudio == "dial" { self.wantAudio = nil }
        }
    }

    func decline() { if let c = call { link.send(["t": "decline", "id": c.id]) } }
    func hangup() { if let c = call { link.send(["t": "hangup", "id": c.id]) } }
    func hold(_ on: Bool) { if let c = call { link.send(["t": "hold", "id": c.id, "on": on]) } }
    func dtmf(_ d: String) {
        guard let c = call, c.state == "active" || c.state == "dialing", let key = d.first, "0123456789*#".contains(key) else { return }
        audio.tone(key)
        dialed += String(key)
        link.send(["t": "dtmf", "id": c.id, "d": String(key)])
    }

    /// Keys pressed during this call, shown under the keypad.
    @Published var dialed = ""
    @Published var callKeypad = false

    /// Hand the call back to the phone: the Mac lets go, the phone gets its mic and volume back.
    func moveCallToPhone() {
        guard let c = call else { return }
        wantAudio = nil
        link.send(["t": "audio", "id": c.id, "on": false])
    }

    /// Pull a call that was answered on the phone itself over to this Mac.
    func takeCallHere() {
        guard let c = call else { return }
        wantAudio = c.id
        link.send(["t": "audio", "id": c.id, "on": true])
    }

    private func onCall(_ m: [String: Any]) {
        let info = CallInfo(id: m["id"] as? String ?? "", state: m["state"] as? String ?? "ended", number: m["n"] as? String ?? "",
                            name: (m["nm"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? store.name(for: m["n"] as? String ?? "") ?? "",
                            dir: m["dir"] as? String ?? "in", since: (m["since"] as? NSNumber)?.int64Value ?? 0,
                            audio: m["audio"] as? Bool ?? false, full: m["full"] as? Bool ?? false)
        if wantAudio == "dial", info.dir == "out" { wantAudio = info.id }

        if info.state == "ended" {
            if call?.id == info.id || call == nil {
                audio.ringback = false
                stopAudio()
                notifier.clearCall()
                call = info
                wantAudio = nil
                hadAudio = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                    if self?.call?.state == "ended" { self?.call = nil }
                }
            }
            return
        }
        let wasRinging = call?.id == info.id && call?.state == "ringing"
        if call?.id != info.id {
            dialed = ""
            callKeypad = false
            // A new call: nothing in the main window keeps the keyboard, so typed digits
            // reach the call. Clicking into a text field takes them back.
            for w in NSApp.windows where !(w is NSPanel) { w.makeFirstResponder(nil) }
        }
        call = info
        // Outgoing and not yet answered: the Mac plays the ringback the phone would have.
        audio.ringback = info.dir == "out" && info.state == "dialing"
        if info.state == "ringing" && !wasRinging { notifier.ringing(from: info.title) }
        if info.state != "ringing" { notifier.clearCall() }
        // A call this Mac wants with no audio yet is still connecting: keep the audio started
        // early. Audio that was here and is gone was taken back (to the phone): let go.
        if info.audio && wantAudio == info.id {
            hadAudio = info.id
            startAudio()
        } else if !info.audio && (wantAudio != info.id || hadAudio == info.id) {
            stopAudio()
        }
    }

    private func startAudio() {
        guard !audio.running, !Self.preview else { return }
        statsTimer?.invalidate()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [stats = callStats] _ in
            audioLog.info("call audio: \(stats.report(), privacy: .public)")
        }
        CallAudio.requestMic { [weak self] ok in
            guard let self else { return }
            guard ok else { self.notice = "Calls need the microphone. Turn it on in System Settings → Privacy & Security → Microphone."; return }
            // The permission prompt can outlast the call: start only if a call still wants audio here.
            guard self.wantAudio != nil else { return self.stopAudio() }
            self.audio.start()
        }
    }

    private func stopAudio() {
        audio.stop()
        statsTimer?.invalidate()
        statsTimer = nil
    }

    // MARK: pairing

    func forgetPhone() {
        paired = nil
        link.forgetPhone()
        store.wipe()
        phone = PhoneInfo()
        photos = [:]
        askedPhotos = []
        selected = nil
        selectedCall = nil
        rebuild()
        section = .phone
    }
}

final class CallStats: @unchecked Sendable {
    private let lock = NSLock()
    private var inFrames = 0, inPeak = 0, outFrames = 0, outPeak = 0

    func into(_ f: Data) { let p = Self.peak(f); lock.lock(); inFrames += 1; inPeak = max(inPeak, p); lock.unlock() }
    func out(_ f: Data) { let p = Self.peak(f); lock.lock(); outFrames += 1; outPeak = max(outPeak, p); lock.unlock() }
    /// Mic frames sent to the phone so far.
    var sent: Int { lock.lock(); defer { lock.unlock() }; return outFrames }

    func report() -> String {
        lock.lock(); defer { lock.unlock() }
        let s = "from phone \(inFrames) frames peak \(inPeak) · to phone \(outFrames) frames peak \(outPeak)"
        inPeak = 0; outPeak = 0
        return s
    }

    private static func peak(_ f: Data) -> Int {
        guard f.count >= 6 else { return 0 }
        return f.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int in
            var p = 0
            var i = 4
            while i + 1 < raw.count {
                let v = Int(Int16(bitPattern: UInt16(raw[i]) | UInt16(raw[i + 1]) << 8))
                p = max(p, abs(v))
                i += 2
            }
            return p
        }
    }
}
