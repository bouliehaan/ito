import ItoKit
import SwiftUI

struct ConversationView: View {
    @EnvironmentObject var model: AppModel
    let key: String
    @State private var draft = ""
    @State private var editingGroup = false
    @State private var promoting = false
    @FocusState private var writing: Bool

    private var thread: ThreadSummary? { model.thread(key) }
    private var isNew: Bool { key.hasPrefix("new:") }
    private var numbers: [String] { thread?.numbers ?? (isNew ? [String(key.dropFirst(4))] : []) }
    private var group: GroupDef? { thread?.group }
    /// An old MMS group: it cannot be answered as MMS without mobile data.
    private var isMmsGroup: Bool { group == nil && numbers.count > 1 }

    /// Lines of text stay readable however wide the window is.
    private let column: CGFloat = 780

    var body: some View {
        VStack(spacing: 0) {
            transcript(rows).fadingEdges()
            Group { if isMmsGroup { mmsGroupFooter } else { composer } }
                .frame(maxWidth: column)
                .padding(.horizontal, 20).padding(.top, 2).padding(.bottom, 16)
        }
        .belowToolbar()
        .toolbar {
            paneHeader { header }
            ToolbarItem(placement: .primaryAction) {
                if group != nil {
                    Button { editingGroup = true } label: { Label("Edit Group", systemImage: "person.2.badge.gearshape") }
                        .help("Edit Group")
                } else if numbers.count == 1 {
                    Button { model.dial(numbers[0]) } label: { Label("Call", systemImage: "phone") }
                        .help("Call \(title)")
                        .disabled(!model.linked || model.call != nil)
                }
            }
        }
        .onAppear { draft = model.drafts[key] ?? "" }
        .onDisappear { model.drafts[key] = draft }
        .sheet(isPresented: $editingGroup) {
            GroupEditor(group: group, prefill: []).environmentObject(model)
        }
        .sheet(isPresented: $promoting) {
            GroupEditor(group: nil, prefill: numbers).environmentObject(model)
        }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 10) {
            Avatar(number: group == nil && numbers.count == 1 ? numbers[0] : nil, name: title, size: 30)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if !subtitle.isEmpty { Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.dim).lineLimit(1) }
            }
        }
        .foregroundStyle(Theme.text)
        .frame(maxWidth: 320, alignment: .leading)
        .padding(.leading, 10)
    }

    private var title: String {
        if let thread { return thread.title }
        return numbers.first.map(model.displayName) ?? ""
    }

    private var subtitle: String {
        if let g = group { return "\(g.members.count) people · " + (g.relay ? "replies go to everyone" : "replies come only to you") }
        if numbers.count == 1, model.store.name(for: numbers[0]) != nil { return Numbers.pretty(numbers[0]) }
        if numbers.count > 1 { return "Picture-message group · \(numbers.count) people" }
        return ""
    }

    // MARK: transcript

    private enum Row: Identifiable {
        case day(String, String)
        case message(Message, Spot)
        case echo(Echo)
        var id: String {
            switch self {
            case .day(let id, _): return id
            case .message(let m, _): return m.id
            case .echo(let e): return "e" + e.cid
            }
        }
    }

    /// One person's texts within five minutes of each other read as one block.
    private func joined(_ a: Message, _ b: Message) -> Bool {
        a.incoming == b.incoming && (!a.incoming || Numbers.key(a.sender) == Numbers.key(b.sender)) && b.date - a.date < 300_000
    }

    private var rows: [Row] {
        var out: [Row] = []
        let all = model.messages(key)
        let echoes = model.echoes.filter { $0.thread == key }
        let multi = group != nil || numbers.count > 1
        let lastMine = echoes.isEmpty ? all.last { !$0.incoming }?.id : nil
        for (i, m) in all.enumerated() {
            let gap = i == 0 || m.date - all[i - 1].date > 3_600_000
            if gap { out.append(.day("d\(m.date)", Fmt.stamp(m.date))) }
            out.append(.message(m, Spot(first: gap || !joined(all[i - 1], m), last: i == all.count - 1 || !joined(m, all[i + 1]),
                                        multi: multi, newestMine: m.id == lastMine)))
        }
        return out + echoes.map(Row.echo)
    }

    private func transcript(_ rows: [Row]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(rows) { row in
                        switch row {
                        case .day(_, let text):
                            Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.faint)
                                .frame(maxWidth: .infinity).padding(.top, 18).padding(.bottom, 4)
                        case .message(let m, let spot):
                            Bubble(message: m, spot: spot, groupId: group?.id)
                        case .echo(let e):
                            EchoBubble(echo: e)
                        }
                    }
                    Color.clear.frame(height: 12).id("bottom")   // clear of the fade
                }
                .frame(maxWidth: column)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: rows.count) { proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    // MARK: composer

    private var canSend: Bool { model.linked && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField("", text: $draft, prompt: Text(placeholder).foregroundStyle(Theme.faint), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .lineLimit(1...10)
                    .focused($writing)
                    .onSubmit(send)
                    .disabled(!model.linked)
                    .padding(.vertical, 6)
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(canSend ? Theme.onHighlight : Theme.faint)
                        .frame(width: 30, height: 30)
                        .background(canSend ? Theme.highlight : Theme.selection, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .help("Send (⏎). New line: ⌥⏎")
                .accessibilityLabel("Send")
            }
            .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
            .floating(23)
            .contentShape(Rectangle())
            .onTapGesture { writing = true }
            if Sms.segments(draft) > 1 {
                Text("Sends as \(Sms.segments(draft)) texts").font(.system(size: 11)).foregroundStyle(Theme.faint).padding(.leading, 16)
            }
        }
    }

    private var placeholder: String {
        guard model.linked else { return "Phone not connected" }
        if let g = group { return g.relay ? "Message everyone in \(g.name)" : "Message each of \(g.members.count) people separately" }
        return "Message \(title)"
    }

    private func send() {
        let text = draft
        guard model.linked, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        model.send(text, to: key)
        draft = ""
        model.drafts[key] = nil
    }

    private var mmsGroupFooter: some View {
        HStack(spacing: 14) {
            Text("Replying here needs mobile data, which the phone doesn't have. A group of your own works without it.")
                .font(.system(size: 13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Make a Group") { promoting = true }.buttonStyle(SoftButton(prominent: true))
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .floating(20)
    }
}

/// Where a message sits: at the head or foot of its block, and whether it is the newest of yours.
struct Spot: Equatable {
    var first: Bool
    var last: Bool
    var multi: Bool
    var newestMine: Bool
}

struct BubbleShape: Shape {
    let mine: Bool
    var first = true
    var last = true
    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 17
        let top = first ? r : 6, bottom = last ? r : 6
        return UnevenRoundedRectangle(topLeadingRadius: mine ? r : top, bottomLeadingRadius: mine ? r : bottom,
                                      bottomTrailingRadius: mine ? bottom : r, topTrailingRadius: mine ? top : r).path(in: rect)
    }
}

struct Bubble: View {
    @EnvironmentObject var model: AppModel
    let message: Message
    let spot: Spot
    let groupId: String?

    var body: some View {
        let faces = message.incoming && spot.multi
        VStack(alignment: message.incoming ? .leading : .trailing, spacing: 3) {
            if faces && spot.first {
                Text(model.displayName(message.sender)).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.dim).padding(.leading, 47)
            }
            HStack(alignment: .bottom, spacing: 8) {
                if faces {
                    Avatar(number: message.sender, name: model.displayName(message.sender), size: 26).opacity(spot.last ? 1 : 0)
                }
                content.help(Fmt.stamp(message.date) + (status.map { " · " + $0 } ?? ""))
            }
            if let caption {
                Text(caption).font(.system(size: 11)).foregroundStyle(message.status == .failed ? Theme.danger : Theme.faint)
                    .padding(.leading, faces ? 47 : 13).padding(.trailing, 13).padding(.bottom, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.incoming ? .leading : .trailing)
        .padding(message.incoming ? .trailing : .leading, 70)
        .padding(.top, spot.first ? 8 : 0)
        .contextMenu { menu }
    }

    @ViewBuilder private var content: some View {
        switch message.kind {
        case .mmsUndownloaded:
            HStack(spacing: 10) {
                Image(systemName: "photo").font(.system(size: 17)).foregroundStyle(Theme.faint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Picture not downloaded").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.dim)
                    Text("Pictures need mobile data. Ask them to send it another way.").font(.system(size: 12)).foregroundStyle(Theme.faint)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .overlay(BubbleShape(mine: false).stroke(Theme.line))
        case .mms, .text:
            VStack(alignment: message.incoming ? .leading : .trailing, spacing: 3) {
                ForEach(message.parts.filter { $0.ct.hasPrefix("image/") }, id: \.pid) { p in
                    if let img = model.parts[p.pid] {
                        Image(nsImage: img).resizable().scaledToFit().frame(maxWidth: 320, maxHeight: 380).clipShape(.rect(cornerRadius: 17))
                    } else {
                        Button { model.loadPart(p.pid) } label: { Label("Show Picture", systemImage: "photo") }
                            .buttonStyle(SoftButton())
                    }
                }
                if !message.body.isEmpty { BubbleText(text: message.body, mine: !message.incoming, first: spot.first, last: spot.last) }
            }
        }
    }

    private var status: String? {
        let people = message.recipients > 0 ? " to \(message.recipients)" : ""
        switch message.status {
        case .pending: return "Sending…"
        case .sent: return "Sent" + people
        case .delivered: return "Delivered" + people
        case .failed:
            return message.failedTo.isEmpty ? "Not delivered" : "Not delivered to " + message.failedTo.map(model.displayName).joined(separator: ", ")
        case .none: return message.relayedTo > 0 ? "Relayed to \(message.relayedTo)" : nil
        }
    }

    /// Under the newest of yours, and wherever something is still going or went wrong. The rest is in the tooltip.
    private var caption: String? {
        spot.newestMine || message.status == .failed || message.status == .pending || (message.relayedTo > 0 && spot.last) ? status : nil
    }

    @ViewBuilder private var menu: some View {
        Button("Copy") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(message.body, forType: .string)
        }
        if message.incoming, let id = message.smsId {
            if groupId != nil {
                Button("Move Out of the Group") { model.refile(id, to: nil) }
            } else {
                ForEach(model.store.groups.filter { g in g.members.contains { Numbers.key($0) == Numbers.key(message.sender) } }, id: \.id) { g in
                    Button(g.relay ? "Move to \(g.name) and Relay It" : "Move to \(g.name)") { model.refile(id, to: g.id) }
                }
            }
        }
    }
}

struct BubbleText: View {
    let text: String
    let mine: Bool
    var first = true
    var last = true
    var body: some View {
        Text(text).font(.system(size: 14)).lineSpacing(2).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 13).padding(.vertical, 8)
            .background(mine ? Theme.mine : Theme.theirs, in: BubbleShape(mine: mine, first: first, last: last))
            .frame(maxWidth: 540, alignment: mine ? .trailing : .leading)
    }
}

struct EchoBubble: View {
    let echo: Echo
    var body: some View {
        HStack {
            Spacer(minLength: 70)
            VStack(alignment: .trailing, spacing: 3) {
                BubbleText(text: echo.body, mine: true).opacity(echo.failed ? 1 : 0.6)
                Text(echo.failed ? "Not delivered" : "Sending…").font(.system(size: 11))
                    .foregroundStyle(echo.failed ? Theme.danger : Theme.faint).padding(.horizontal, 13)
            }
        }
        .padding(.top, 8)
    }
}

extension Sms {
    /// How many SMS a text will cost: GSM-7 fits 160 (153 per part), anything else 70 (67).
    static func segments(_ s: String) -> Int {
        if s.isEmpty { return 1 }
        let gsm = s.unicodeScalars.allSatisfy { $0.isASCII && $0.value >= 10 }
        let n = gsm ? s.count : s.utf16.count
        let (single, multi) = gsm ? (160, 153) : (70, 67)
        return n <= single ? 1 : (n + multi - 1) / multi
    }
}
