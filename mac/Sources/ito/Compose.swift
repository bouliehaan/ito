import ItoKit
import SwiftUI

/// Pick people by name or number. Used by "New Message" and by the group editor.
struct RecipientPicker: View {
    @EnvironmentObject var model: AppModel
    @Binding var chosen: [String]
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 8) {
                if !chosen.isEmpty {
                    FlowRow(items: chosen) { n in
                        HStack(spacing: 6) {
                            Avatar(number: n, name: model.displayName(n), size: 20)
                            Text(model.displayName(n)).font(.system(size: 13))
                            Button { chosen.removeAll { $0 == n } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.dim) }
                                .buttonStyle(.plain).accessibilityLabel("Remove")
                        }
                        .padding(.leading, 4).padding(.trailing, 9).padding(.vertical, 4)
                        .background(Theme.selection, in: Capsule())
                    }
                }
                TextField("", text: $query, prompt: Text(chosen.isEmpty ? "Name or number" : "Add someone else").foregroundStyle(Theme.faint))
                    .textFieldStyle(.plain).font(.system(size: 14)).focused($focused).onSubmit(addTyped)
                    .padding(.horizontal, 4)
            }
            .padding(10)
            .background(Theme.card, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(focused ? Theme.faint : Theme.line))
            VStack(spacing: 0) {
                ForEach(suggestions, id: \.self) { n in
                    Button { add(n) } label: { PersonLine(number: n, name: model.store.name(for: n) ?? "Use this number") }
                        .buttonStyle(RowStyle())
                }
            }
        }
        .onAppear { focused = true }
    }

    private var suggestions: [String] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        var out: [String] = []
        let digits = q.filter(\.isNumber)
        if digits.count >= 3 && q.allSatisfy({ $0.isNumber || "+()- ".contains($0) }) { out.append(q) }
        for c in model.store.contacts where c.n.lowercased().contains(q) || (!digits.isEmpty && c.p.contains { $0.filter(\.isNumber).contains(digits) }) {
            for p in c.p where !out.contains(where: { Numbers.key($0) == Numbers.key(p) }) { out.append(p) }
            if out.count >= 7 { break }
        }
        return out.filter { n in !chosen.contains { Numbers.key($0) == Numbers.key(n) } }
    }

    private func add(_ n: String) {
        chosen.append(n)
        query = ""
    }

    private func addTyped() {
        if let first = suggestions.first { add(first) }
    }
}

/// Wraps chips onto lines.
struct FlowRow<Item: Hashable, Cell: View>: View {
    let items: [Item]
    @ViewBuilder let cell: (Item) -> Cell
    var body: some View {
        FlowLayout(spacing: 8) { ForEach(items, id: \.self) { cell($0) } }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? 600, subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = arrange(bounds.width, subviews)
        for (i, p) in r.points.enumerated() { subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified) }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        var pts: [CGPoint] = []
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > width { x = 0; y += line + spacing; line = 0 }
            pts.append(CGPoint(x: x, y: y))
            x += sz.width + spacing
            line = max(line, sz.height)
            widest = max(widest, x)
        }
        return (CGSize(width: widest, height: y + line), pts)
    }
}

/// One person opens a conversation; two or more become a group.
struct NewMessageSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: [String] = []
    @State private var name = ""
    @State private var relay = true

    var body: some View {
        SheetFrame(title: chosen.count > 1 ? "New Group" : "New Message") {
            RecipientPicker(chosen: $chosen)
            if chosen.count > 1 { GroupOptions(name: $name, relay: $relay) }
        } buttons: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(chosen.count > 1 ? "Create Group" : "Continue") {
                if chosen.count > 1 {
                    model.saveGroup(id: nil, name: name, members: chosen, relay: relay)
                } else if let n = chosen.first {
                    model.open(number: n)
                }
                dismiss()
            }
            .buttonStyle(SoftButton(prominent: true))
            .disabled(chosen.isEmpty)
        }
    }
}

/// Title, content, buttons along the bottom.
struct SheetFrame<Content: View, Buttons: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 17, weight: .semibold)).padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) { content }
                    .padding(.horizontal, 22).padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                buttons
            }
            .buttonStyle(SoftButton())
            .padding(.horizontal, 22).padding(.vertical, 16)
        }
        .frame(width: 480, height: 500)
        .pane(Theme.pane)
        .foregroundStyle(Theme.text)
        .tint(Theme.highlight)
    }
}

struct GroupOptions: View {
    @Binding var name: String
    @Binding var relay: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Group name").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.dim)
                SoftField(placeholder: "Trip", text: $name)
            }
            VStack(alignment: .leading, spacing: 5) {
                Toggle(isOn: $relay) {
                    Text("Replies go to everyone").font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small).tint(Theme.good)
                Text(relay
                     ? "A real group chat through your number. A reply from one person is forwarded to the others as \"name: text\". The first text each person gets says it's a group and who's in it. Replies more than 2 hours after things go quiet come only to you."
                     : "Everyone gets your message separately, and replies come back only to you. Nobody sees anybody else.")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct GroupEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let group: GroupDef?
    let prefill: [String]
    @State private var name = ""
    @State private var members: [String] = []
    @State private var relay = true
    @State private var confirmDelete = false

    var body: some View {
        SheetFrame(title: group == nil ? "New Group" : "Edit Group") {
            RecipientPicker(chosen: $members)
            GroupOptions(name: $name, relay: $relay)
            if group != nil {
                Button("Delete Group…", role: .destructive) { confirmDelete = true }
                    .buttonStyle(.plain).foregroundStyle(Theme.danger).font(.system(size: 13))
            }
        } buttons: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Save") {
                model.saveGroup(id: group?.id, name: name, members: members, relay: relay)
                dismiss()
            }
            .buttonStyle(SoftButton(prominent: true))
            .disabled(members.count < 2)
        }
        .confirmationDialog("Delete \(group?.name ?? "this group")?", isPresented: $confirmDelete) {
            Button("Delete Group", role: .destructive) {
                if let group { model.deleteGroup(group.id) }
                dismiss()
            }
        }
        .onAppear {
            name = group?.name ?? ""
            members = group?.members ?? prefill
            relay = group?.relay ?? true
        }
    }
}
