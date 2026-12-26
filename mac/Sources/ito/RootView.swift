import ItoKit
import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            if model.isPairing || (model.paired == nil && model.section == .phone) {
                WelcomeView()
            } else {
                MainView()
            }
        }
        .foregroundStyle(Theme.text)
        .tint(Theme.highlight)
        .overlay(alignment: .bottom) { NoticeBar() }
        .containerBackground(.clear, for: .window)
    }
}

/// Sidebar, list, reading pane.
struct MainView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 196, ideal: 212, max: 300)
        } content: {
            Group {
                if model.section == .calls { RecentsList() } else { ThreadList() }
            }
            .pane(Theme.list)
            .navigationSplitViewColumnWidth(min: 260, ideal: 310, max: 460)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { model.composing = true } label: { Label("New Message", systemImage: "square.and.pencil") }
                        .help("New Message (⌘N)")
                        .disabled(!model.linked)
                }
            }
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .bar(.top) { CallBar() }
                .pane(Theme.pane)
                .navigationSplitViewColumnWidth(min: 420, ideal: 700)
        }
        // The colours run to the top of the window; no bar across it.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .sheet(isPresented: $model.composing) { NewMessageSheet().environmentObject(model) }
    }

    @ViewBuilder private var detail: some View {
        if model.section == .calls {
            CallsDetail()
        } else if let key = model.selected {
            ConversationView(key: key).id(key)
        } else {
            EmptyPane(icon: "bubble.left.and.bubble.right",
                      title: model.threads.isEmpty ? "No messages yet" : "No conversation selected")
                .toolbar { paneHeader { Color.clear.frame(width: 1, height: 1) } }
        }
    }
}

// MARK: sidebar

struct Sidebar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            head("Messages")
            threads(.all, "bubble.left.and.bubble.right", "All Messages", count: model.unreadTotal)
            threads(.unread, "message.badge", "Unread")
            threads(.groups, "person.2", "Groups")
            head("Calls").padding(.top, 16)
            calls(missed: false, "clock", "Recents")
            calls(missed: true, "phone.arrow.down.left", "Missed")
            Spacer(minLength: 0)
            PhoneStatus()
        }
        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pane(Theme.sidebar)
    }

    private func head(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
            .padding(.leading, 8).padding(.bottom, 3)
    }

    private func threads(_ f: ThreadFilter, _ icon: String, _ title: String, count: Int = 0) -> some View {
        row(icon, title, count: count, selected: model.section != .calls && model.threadFilter == f) {
            model.threadFilter = f
            model.section = .messages
        }
    }

    private func calls(missed: Bool, _ icon: String, _ title: String) -> some View {
        row(icon, title, count: 0, selected: model.section == .calls && model.missedOnly == missed) {
            model.missedOnly = missed
            model.section = .calls
        }
    }

    private func row(_ icon: String, _ title: String, count: Int, selected: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 13, weight: .medium)).frame(width: 20)
                    .foregroundStyle(selected ? Theme.highlight : Theme.dim)
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                Spacer(minLength: 4)
                if count > 0 {
                    Text("\(count)").font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(Theme.dim)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
        }
        .buttonStyle(RowStyle(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The foot of the sidebar: which phone, how it is, and the way into settings.
struct PhoneStatus: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button { openSettings() } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    Image(systemName: "smartphone").font(.system(size: 15))
                        .foregroundStyle(Theme.dim)
                        .frame(width: 32, height: 32)
                        .background(Theme.selection, in: Circle())
                        .overlay(alignment: .bottomTrailing) {
                            Circle().fill(model.linked ? Theme.good : Theme.warn).frame(width: 9, height: 9)
                        }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.paired?.name ?? "Phone").font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Text(model.linkSummary).font(.system(size: 11)).foregroundStyle(Theme.dim).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "gearshape").font(.system(size: 13)).foregroundStyle(Theme.faint)
                }
                if model.linked {
                    HStack(spacing: 5) {
                        Image(systemName: model.phone.imsUp ? "wifi" : "wifi.exclamationmark")
                        Text(model.phone.imsText).lineLimit(1)
                        Spacer(minLength: 4)
                        if let b = model.phone.battery {
                            Text("\(b)%").monospacedDigit().foregroundStyle(model.phone.batteryLow ? Theme.danger : Theme.dim)
                            Image(systemName: model.phone.batteryIcon).foregroundStyle(model.phone.batteryLow ? Theme.danger : Theme.dim)
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(model.phone.ims == "off" ? Theme.danger : Theme.dim)
                }
            }
            .padding(8)
        }
        .buttonStyle(RowStyle())
        .help("Settings (⌘,)")
    }
}

// MARK: threads

struct ThreadList: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let list = filtered
        VStack(spacing: 0) {
            SoftField(placeholder: "Search", text: $query, icon: "magnifyingglass")
                .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 8)
            if list.isEmpty {
                EmptyPane(icon: query.isEmpty ? "tray" : "magnifyingglass", title: emptyTitle)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(list) { t in
                                Button {
                                    model.selected = t.id
                                    focused = true
                                } label: { ThreadRow(thread: t) }
                                    .buttonStyle(RowStyle(selected: model.selected == t.id))
                                    .accessibilityAddTraits(model.selected == t.id ? .isSelected : [])
                                    .id(t.id)
                            }
                        }
                        .padding(.horizontal, 8).padding(.bottom, 8)
                    }
                    // Arrow keys walk the list, as in Mail.
                    .focusable()
                    .focused($focused)
                    .focusEffectDisabled()
                    .onKeyPress(.downArrow) { step(1, list, proxy) }
                    .onKeyPress(.upArrow) { step(-1, list, proxy) }
                }
            }
        }
        .navigationTitle(title)
        .navigationSubtitle(model.unreadTotal > 0 ? "\(model.unreadTotal) unread" : "")
    }

    private var title: String {
        switch model.threadFilter {
        case .all: return "All Messages"
        case .unread: return "Unread"
        case .groups: return "Groups"
        }
    }

    private var emptyTitle: String {
        if !query.isEmpty { return "No results" }
        switch model.threadFilter {
        case .all: return "No messages yet"
        case .unread: return "All caught up"
        case .groups: return "No groups yet"
        }
    }

    private func step(_ by: Int, _ list: [ThreadSummary], _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let at = list.firstIndex { $0.id == model.selected }
        let to = at.map { min(max($0 + by, 0), list.count - 1) } ?? 0
        model.selected = list[to].id
        proxy.scrollTo(list[to].id)
        return .handled
    }

    private var filtered: [ThreadSummary] {
        // The open conversation stays put: opening an unread one must not make it vanish.
        let base = model.threads.filter { t in
            switch model.threadFilter {
            case .all: return true
            case .unread: return t.unread > 0 || t.id == model.selected
            case .groups: return t.group != nil || t.numbers.count > 1
            }
        }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return base }
        let digits = q.filter(\.isNumber)
        return base.filter { t in
            t.title.lowercased().contains(q)
                || (!digits.isEmpty && t.numbers.contains { $0.filter(\.isNumber).contains(digits) })
                || model.messages(t.id).contains { $0.body.lowercased().contains(q) }
        }
    }
}

struct ThreadRow: View {
    @EnvironmentObject var model: AppModel
    let thread: ThreadSummary

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            HStack(spacing: 5) {
                Circle().fill(thread.unread > 0 ? Theme.unread : .clear).frame(width: 8, height: 8)
                Avatar(number: thread.isGroup ? nil : thread.numbers.first, name: thread.title, size: 38)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(thread.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(thread.last.map { Fmt.time($0.date) } ?? "").font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(Theme.faint)
                }
                Text(preview).font(.system(size: 12.5)).foregroundStyle(thread.unread > 0 ? Theme.text : Theme.dim)
                    .lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 9)
        .padding(.leading, 5).padding(.trailing, 10)
    }

    private var preview: String {
        guard let m = thread.last else {
            return thread.group.map { "\($0.members.count) people" } ?? ""
        }
        switch m.kind {
        case .mmsUndownloaded: return "Picture (not downloaded)"
        case .mms where m.body.isEmpty: return "Picture"
        default: break
        }
        let body = m.body.replacingOccurrences(of: "\n", with: " ")
        if !m.incoming { return "You: " + body }
        if thread.isGroup { return model.displayName(m.sender).split(separator: " ").first.map { "\($0): " + body } ?? body }
        return body
    }
}

extension ThreadSummary {
    var isGroup: Bool { group != nil || numbers.count > 1 }
}

// MARK: notices

struct NoticeBar: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let n = model.notice {
            HStack(spacing: 12) {
                Text(n.sentence).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                Button { model.notice = nil } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim) }
                    .buttonStyle(.plain).accessibilityLabel("Dismiss")
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .floating(18)
            .frame(maxWidth: 520)
            .padding(.bottom, 20)
            .task(id: n) {
                try? await Task.sleep(for: .seconds(8))
                if model.notice == n { model.notice = nil }
            }
        }
    }
}
