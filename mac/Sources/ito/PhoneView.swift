import ItoKit
import SwiftUI

// MARK: connecting a phone

/// The whole window until a phone is paired, and while one is pairing.
struct WelcomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var address = ""

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Image(systemName: "macbook.and.iphone").font(.system(size: 46, weight: .light)).foregroundStyle(Theme.dim)
            Group {
                if case .pairing(let code, let name, let confirmed) = model.linkState {
                    pairing(code, name, confirmed)
                } else {
                    search
                }
            }
            .padding(.top, 20)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: 440)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pane(Theme.pane)
        .navigationTitle("")
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }

    private var search: some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                Text("Connect your phone").font(.system(size: 26, weight: .semibold))
                Text("Open the app on the phone and tap Pair a Mac. Both need to be on the same Wi-Fi.")
                    .font(.system(size: 14)).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
            }
            VStack(spacing: 0) {
                if model.found.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Looking for phones…").font(.system(size: 13)).foregroundStyle(Theme.dim)
                        Spacer()
                    }
                    .padding(14)
                }
                ForEach(model.found, id: \.self) { f in
                    HStack(spacing: 10) {
                        Image(systemName: "smartphone").foregroundStyle(Theme.dim)
                        Text(phoneName(f.name)).font(.system(size: 14, weight: .medium))
                        Spacer()
                        Button("Connect") { model.link.pair(with: f) }.buttonStyle(SoftButton(prominent: true))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                }
            }
            .background(Theme.card, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line))
            HStack(spacing: 8) {
                SoftField(placeholder: "Or its address, like 192.168.1.20", text: $address, onSubmit: byAddress)
                Button("Connect", action: byAddress).buttonStyle(SoftButton()).disabled(LinkClient.Found.manual(address) == nil)
            }
            if case .failed(let why) = model.linkState {
                Text(why.sentence).font(.system(size: 13)).foregroundStyle(Theme.danger)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Phones announce themselves as "ito-<key>"; all that tells two apart is the key.
    private func phoneName(_ s: String) -> String { s.hasPrefix("ito-") ? "Android phone · " + s.dropFirst(4) : s }

    private func byAddress() {
        if let f = LinkClient.Found.manual(address) { model.link.pair(with: f) }
    }

    private func pairing(_ code: String?, _ name: String, _ confirmed: Bool) -> some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                Text(code == nil ? "Reaching \(phoneName(name))…" : "Is this the code on \(phoneName(name))?").font(.system(size: 24, weight: .semibold)).multilineTextAlignment(.center)
                if code != nil {
                    Text(confirmed ? "Now accept it on the phone." : "The same six digits on both screens means nobody is in between.")
                        .font(.system(size: 14)).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                }
            }
            if let code {
                HStack(spacing: 8) {
                    ForEach(Array(code.enumerated()), id: \.offset) { i, d in
                        Text(String(d)).font(.system(size: 34, weight: .medium, design: .rounded)).monospacedDigit()
                            .frame(width: 50, height: 62)
                            .background(Theme.card, in: .rect(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
                            .padding(.leading, i == 3 ? 12 : 0)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(code.map(String.init).joined(separator: " "))
            } else {
                ProgressView().controlSize(.small)
            }
            HStack(spacing: 10) {
                if code != nil && !confirmed {
                    Button("It Doesn't Match") { model.link.confirmPairing(false) }
                    Button("It Matches") { model.link.confirmPairing(true) }.buttonStyle(SoftButton(prominent: true))
                } else {
                    Button("Cancel") { model.link.cancelPairing() }
                }
            }
            .buttonStyle(SoftButton())
        }
    }
}

// MARK: settings (⌘,)

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TabView {
            Tab("Phone", systemImage: "smartphone") { PhoneSettings() }
            Tab("Connection", systemImage: "network") { ConnectionSettings() }
            if model.paired != nil {
                Tab("Wall", systemImage: "rectangle.on.rectangle") { WallSettings() }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(width: 540, height: 600)
        .pane(Theme.pane)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .containerBackground(.clear, for: .window)
        .foregroundStyle(Theme.text)
        .tint(Theme.highlight)
    }
}

struct PhoneSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmForget = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "smartphone").font(.system(size: 24)).foregroundStyle(Theme.dim)
                        .frame(width: 48, height: 48).background(Theme.selection, in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.paired?.name ?? "No phone connected").font(.system(size: 16, weight: .semibold))
                        Text(model.linkDetail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if model.paired != nil, model.unreachableSince != nil {
                    Text("That's normal when the phone is out with you or on another network. If it restarted, unlock it once.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            if model.linked {
                Section("Status") {
                    row("Wi-Fi Calling", model.phone.imsWord, warn: model.phone.ims == "off")
                    if let b = model.phone.battery {
                        row("Battery", "\(b)%" + (model.phone.charging ? ", charging" : ""), warn: model.phone.batteryLow)
                    }
                    row("Texts", model.phone.smsOK ? "Working" : "Permissions missing on the phone", warn: !model.phone.smsOK)
                    row("Calls", model.phone.system ? "Full control" : "Ring and decline only, until the system install", warn: !model.phone.system)
                    row("Call audio", audioText, warn: model.phone.callAudio != "ok")
                }
                Section("About") {
                    row("Number", model.phone.number.isEmpty ? "Unknown" : Numbers.pretty(model.phone.number))
                    row("Model", model.phone.model)
                    row("Android", model.phone.android)
                }
            }
            if let p = model.paired {
                Section {
                    LabeledContent("Key") { Text(p.fingerprint).font(.system(size: 11, design: .monospaced)).textSelection(.enabled) }
                    Button("Forget This Phone…", role: .destructive) { confirmForget = true }.foregroundStyle(Theme.danger)
                }
            }
        }
        .confirmationDialog("Forget \(model.paired?.name ?? "this phone")?", isPresented: $confirmForget) {
            Button("Forget Phone", role: .destructive) { model.forgetPhone() }
        } message: {
            Text("This removes the pairing and every message stored on this Mac. The phone keeps its own.")
        }
    }

    private var audioText: String {
        switch model.phone.callAudio {
        case "ok": return "Through this Mac"
        case "unsupported": return "Not offered by this phone's system"
        case "needs-system-install": return "Needs the system install"
        default: return model.phone.callAudio.sentence
        }
    }

    private func row(_ k: String, _ v: String, warn: Bool = false) -> some View {
        LabeledContent(k) { Text(v).foregroundStyle(warn ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(.secondary)).textSelection(.enabled) }
    }
}

struct ConnectionSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                TextField("Phone's address", text: $model.manualHost, prompt: Text("100.x.y.z:6969"))
                Button("Reconnect Now") { model.link.reconnectNow() }
            } header: {
                Text("Away from home")
            } footer: {
                Text("On the same Wi-Fi the phone is found by itself. Elsewhere, put its address here (a Tailscale one works). The link is end-to-end encrypted, and the phone only talks to the Mac it paired with.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct WallSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var line = ""
    @State private var problem: String?

    var body: some View {
        Form {
            if let w = model.phone.wall {
                Section {
                    LabeledContent("Address") { Text(w.url).textSelection(.enabled) }
                    LabeledContent("Status") { Text(status(w)).foregroundStyle(w.ok == false ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(.secondary)) }
                    Button("Turn Off", role: .destructive) { model.clearWall() }.foregroundStyle(Theme.danger).disabled(!model.linked)
                }
            }
            Section {
                TextField("Setup line", text: $line, prompt: Text("http://192.168.1.50:43761 key")).onSubmit(set)
                Button("Set", action: set).disabled(line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let problem { Text(problem.sentence).font(.system(size: 12)).foregroundStyle(Theme.danger) }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("A secondbrain wall on this network can show who has texted you, for two hours or until you read or answer it. Never what they said. The phone tells it, so this Mac can be asleep.")
                    Text("On the wall, run this and paste the line it prints:")
                    Text("sudo /usr/share/secondbrain/ito/enable-ito").font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                }
                .font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func set() {
        problem = model.setWall(line)
        if problem == nil { line = "" }
    }

    private func status(_ w: WallInfo) -> String {
        guard let ok = w.ok else { return "The phone hasn't tried it yet" }
        guard ok else { return (w.error ?? "not answering").sentence }
        switch w.cards ?? 0 {
        case 0: return "Answering, nothing unread"
        case 1: return "Answering, 1 card up"
        case let n: return "Answering, \(n) cards up"
        }
    }
}

// MARK: the phone in words

extension PhoneInfo {
    var batteryLow: Bool { (battery ?? 100) <= 15 && !charging }

    var batteryIcon: String {
        if charging { return "battery.100percent.bolt" }
        switch battery ?? 100 {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    var imsUp: Bool { ims == "wifi" || ims == "cellular" }

    /// Wi-Fi Calling's state, for a row already labelled "Wi-Fi Calling".
    var imsWord: String {
        switch ims {
        case "wifi": return "On"
        case "cellular": return "On, over cellular"
        case "registering": return "Connecting…"
        case "off": return "Off"
        default: return "Unknown"
        }
    }

    var imsText: String {
        switch ims {
        case "wifi": return "Wi-Fi Calling"
        case "cellular": return "Calling over cellular"
        case "registering": return "Wi-Fi Calling connecting…"
        case "off": return "Wi-Fi Calling off"
        default: return "Wi-Fi Calling unknown"
        }
    }
}

extension AppModel {
    var isPairing: Bool { if case .pairing = linkState { return true } else { return false } }

    /// One or two words, for the sidebar.
    var linkSummary: String {
        if linked { return syncing ? "Syncing…" : "Connected" }
        // Not an error: the phone may simply be out with you.
        if unreachableSince != nil, paired != nil {
            switch linkState {
            case .searching, .failed: return "Phone away"
            default: break
            }
        }
        switch linkState {
        case .unpaired: return paired == nil ? "Not connected" : "Starting…"
        case .searching: return "Looking for it…"
        case .connecting: return "Connecting…"
        case .pairing: return "Pairing"
        case .linked: return "Connected"
        case .failed: return "Retrying…"
        }
    }

    /// The whole story, for settings.
    var linkDetail: String {
        switch linkState {
        case .linked: return "Connected"
        case .searching: return "Looking for it on the network…"
        case .connecting(let to): return "Connecting to \(to)…"
        case .failed(let why): return why.sentence
        case .pairing: return "Pairing"
        case .unpaired: return "Not paired"
        }
    }

    func title(_ c: CallRow) -> String {
        if !c.nm.isEmpty { return c.nm }
        return c.n.isEmpty ? "Unknown caller" : displayName(c.n)
    }
}
