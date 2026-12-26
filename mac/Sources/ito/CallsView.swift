import ItoKit
import SwiftUI

/// The calls list. Picking one shows who it was; with none picked, the keypad is there.
struct RecentsList: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let list = model.store.calls.values.filter { !model.missedOnly || $0.missed }.sorted { $0.d > $1.d }.prefix(300)
        Group {
            if list.isEmpty {
                EmptyPane(icon: "phone", title: model.missedOnly ? "No missed calls" : "No calls yet")
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(list, id: \.id) { CallRowView(call: $0) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                }
                .belowToolbar()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(model.missedOnly ? "Missed" : "Recents")
        .navigationSubtitle("")
    }
}

struct CallRowView: View {
    @EnvironmentObject var model: AppModel
    let call: CallRow
    @State private var hovering = false

    var body: some View {
        let selected = model.selectedCall == call.id
        Button { model.selectedCall = call.id } label: {
            HStack(spacing: 10) {
                Avatar(number: call.n, name: model.title(call), size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.title(call)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(call.missed ? Theme.danger : Theme.text)
                    Label(call.summary, systemImage: call.icon).labelStyle(TightLabel())
                        .font(.system(size: 12)).foregroundStyle(Theme.dim).lineLimit(1)
                }
                Spacer(minLength: 6)
                Text(Fmt.time(call.d)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.faint)
                    .opacity(hovering && canCall ? 0 : 1)
            }
            .padding(.vertical, 8).padding(.horizontal, 9)
        }
        .buttonStyle(RowStyle(selected: selected))
        .overlay(alignment: .trailing) {
            if hovering && canCall {
                CircleButton(icon: "phone.fill", title: "Call", size: 28) { model.dial(call.n) }.padding(.trailing, 9)
            }
        }
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button("Call") { model.dial(call.n) }.disabled(!canCall)
            Button("Message") { model.open(number: call.n) }.disabled(call.n.isEmpty)
        }
    }

    private var canCall: Bool { model.linked && model.call == nil && !call.n.isEmpty }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon.font(.system(size: 10, weight: .semibold)); configuration.title }
    }
}

extension CallRow {
    var icon: String {
        switch ty {
        case 1: return "arrow.down.left"
        case 2: return "arrow.up.right"
        case 4: return "recordingtape"
        case 5: return "phone.down"
        case 6: return "nosign"
        default: return "arrow.down.left"
        }
    }

    var summary: String {
        let k: String
        switch ty {
        case 1: k = "Incoming"
        case 2: k = "Outgoing"
        case 3: k = "Missed"
        case 4: k = "Voicemail"
        case 5: k = "Declined"
        case 6: k = "Blocked"
        default: k = "Call"
        }
        return dur > 0 ? "\(k) · \(Fmt.duration(dur))" : k
    }
}

struct CallsDetail: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let id = model.selectedCall, let c = model.store.calls[id] {
            PersonView(call: c).belowToolbar()
                .toolbar {
                    paneHeader { Color.clear.frame(width: 1, height: 1) }
                    ToolbarItem(placement: .primaryAction) {
                        Button { model.selectedCall = nil } label: { Label("Keypad", systemImage: "circle.grid.3x3.fill") }.help("Keypad")
                    }
                }
        } else {
            Dialer().toolbar { paneHeader { Color.clear.frame(width: 1, height: 1) } }
        }
    }
}

/// Who a call was with, and every other call with them.
struct PersonView: View {
    @EnvironmentObject var model: AppModel
    let call: CallRow

    var body: some View {
        let k = Numbers.key(call.n)
        let all = model.store.calls.values.filter { Numbers.key($0.n) == k }.sorted { $0.d > $1.d }.prefix(50)
        ScrollView {
            VStack(spacing: 14) {
                Avatar(number: call.n, name: model.title(call), size: 96)
                VStack(spacing: 4) {
                    Text(model.title(call)).font(.system(size: 24, weight: .semibold)).multilineTextAlignment(.center)
                    if model.store.name(for: call.n) != nil {
                        Text(Numbers.pretty(call.n)).font(.system(size: 14)).foregroundStyle(Theme.dim).textSelection(.enabled)
                    }
                }
                HStack(spacing: 22) {
                    CircleButton(icon: "message.fill", title: "Message", size: 44, titled: true) { model.open(number: call.n) }
                        .disabled(call.n.isEmpty)
                    CircleButton(icon: "phone.fill", title: "Call", kind: .answer, size: 44, titled: true) { model.dial(call.n) }
                        .disabled(!model.linked || model.call != nil || call.n.isEmpty)
                }
                .padding(.top, 4)
                VStack(spacing: 0) {
                    ForEach(all, id: \.id) { c in
                        HStack(spacing: 10) {
                            Image(systemName: c.icon).font(.system(size: 11, weight: .semibold)).frame(width: 16)
                                .foregroundStyle(c.missed ? Theme.danger : Theme.faint)
                            Text(c.summary).foregroundStyle(c.missed ? Theme.danger : Theme.text)
                            Spacer()
                            Text(Fmt.stamp(c.d)).monospacedDigit().foregroundStyle(Theme.dim)
                        }
                        .font(.system(size: 13))
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        if c.id != all.last?.id { Divider().padding(.leading, 40) }
                    }
                }
                .background(Theme.card, in: .rect(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line))
                .padding(.top, 12)
            }
            .frame(maxWidth: 440)
            .padding(.horizontal, 24).padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }
    }
}

/// A keypad that is also a contact search.
struct Dialer: View {
    @EnvironmentObject var model: AppModel
    @State private var entry = ""

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            TextField("", text: $entry, prompt: Text("Name or number").foregroundStyle(Theme.faint))
                .textFieldStyle(.plain)
                .font(.system(size: 28, weight: .light)).monospacedDigit()
                .multilineTextAlignment(.center)
                .frame(width: 380)
                .onSubmit { if let m = matches.first { pick(m) } else { call() } }
            if !matches.isEmpty {
                VStack(spacing: 0) {
                    ForEach(matches, id: \.k) { c in
                        Button { pick(c) } label: {
                            PersonLine(number: c.p.first ?? "", name: c.n)
                        }
                        .buttonStyle(RowStyle())
                    }
                }
                .padding(4)
                .background(Theme.card, in: .rect(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line))
                .frame(width: 320)
            }
            Keypad { entry.append($0) }
            ZStack {
                CircleButton(icon: "phone.fill", title: "Call", kind: .answer, size: 62, action: call)
                    .disabled(!model.linked || model.call != nil || !dialable)
                if !entry.isEmpty {
                    Button { entry.removeLast() } label: {
                        Image(systemName: "delete.left").font(.system(size: 20)).foregroundStyle(Theme.dim).frame(width: 62, height: 62).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).buttonRepeatBehavior(.enabled).accessibilityLabel("Delete")
                    .offset(x: 80)
                }
            }
            Text(note).font(.system(size: 12)).foregroundStyle(Theme.faint).multilineTextAlignment(.center).frame(width: 340)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var note: String {
        if !model.linked { return "Phone not connected" }
        return model.phone.callAudio == "ok" ? "" : "Calls ring here, but the sound stays on the phone until its system install is done."
    }

    /// Something to dial: digits, and no name still being typed.
    private var dialable: Bool { !entry.filter(\.isNumber).isEmpty && !entry.contains(where: \.isLetter) }

    private var matches: [Contact] {
        let q = entry.trimmingCharacters(in: .whitespaces).lowercased()
        guard q.count >= 2, q.contains(where: \.isLetter) else { return [] }
        return Array(model.store.contacts.filter { !$0.p.isEmpty && $0.n.lowercased().contains(q) }.prefix(5))
    }

    private func pick(_ c: Contact) { entry = c.p.first.map(Numbers.pretty) ?? "" }
    private func call() { if dialable { model.dial(entry) } }
}

/// A person in a pick list.
struct PersonLine: View {
    let number: String
    let name: String
    var body: some View {
        HStack(spacing: 9) {
            Avatar(number: number, name: name, size: 26)
            Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1)
            Spacer(minLength: 8)
            Text(Numbers.pretty(number)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
    }
}

struct Keypad: View {
    var size: CGFloat = 62
    let press: (String) -> Void
    private let keys = [[("1", ""), ("2", "ABC"), ("3", "DEF")], [("4", "GHI"), ("5", "JKL"), ("6", "MNO")],
                        [("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ")], [("*", ""), ("0", "+"), ("#", "")]]
    var body: some View {
        VStack(spacing: size * 0.18) {
            ForEach(keys, id: \.first!.0) { row in
                HStack(spacing: size * 0.29) {
                    ForEach(row, id: \.0) { k, letters in
                        Button { press(k) } label: {
                            VStack(spacing: -1) {
                                Text(k).font(.system(size: size * 0.4, weight: .regular))
                                if !letters.isEmpty { Text(letters).font(.system(size: size * 0.14, weight: .semibold)).tracking(1).foregroundStyle(Theme.dim) }
                            }
                        }
                        .buttonStyle(KeyStyle(size: size))
                    }
                }
            }
        }
    }
}

struct KeyStyle: ButtonStyle {
    let size: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: size, height: size)
            .background(Theme.selection.opacity(configuration.isPressed ? 2 : 0.8), in: Circle())
            .contentShape(Circle())
    }
}
