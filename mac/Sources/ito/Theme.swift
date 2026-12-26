import AppKit
import SwiftUI

/// The look: a native Mac app (Mail's bones, the system font, glass) in black and white, tinted
/// like a good terminal: near-black over a strong blur of whatever is behind the window, and one
/// cream highlight. Follows the Mac's light or dark.
enum Theme {
    // Tints laid over the blur, so the desktop comes through: most in the sidebar, least where you read.
    static let sidebar = Color(light: 0xF2F1F4, dark: 0x17141A, alpha: 0.62, darkAlpha: 0.64)
    static let list = Color(light: 0xF8F7F9, dark: 0x17141A, alpha: 0.72, darkAlpha: 0.70)
    static let pane = Color(light: 0xFFFFFF, dark: 0x17141A, alpha: 0.80, darkAlpha: 0.77)
    /// The floating call, over its own, denser blur.
    static let panel = Color(light: 0xF8F7F9, dark: 0x17141A, alpha: 0.40, darkAlpha: 0.45)
    /// Cards on a pane.
    static let card = Color(light: 0x17141A, dark: 0xFFFFFF, alpha: 0.05, darkAlpha: 0.06)
    static let hover = Color(light: 0x17141A, dark: 0xFFFFFF, alpha: 0.05, darkAlpha: 0.06)
    static let selection = Color(light: 0x17141A, dark: 0xFFFFFF, alpha: 0.10, darkAlpha: 0.13)
    static let line = Color(light: 0x17141A, dark: 0xFFFFFF, alpha: 0.10, darkAlpha: 0.11)
    static let text = Color(light: 0x1B181E, dark: 0xF6F1ED)
    static let dim = Color(light: 0x1B181E, dark: 0xF6F1ED, alpha: 0.68, darkAlpha: 0.68)
    static let faint = Color(light: 0x1B181E, dark: 0xF6F1ED, alpha: 0.58, darkAlpha: 0.56)
    /// The one highlight: the terminal's cream, or its near-black on a light Mac.
    static let highlight = Color(light: 0x2B272F, dark: 0xF4D9C4)
    static let onHighlight = Color(light: 0xFFFFFF, dark: 0x17141A)
    static let theirs = Color(light: 0x17141A, dark: 0xFFFFFF, alpha: 0.08, darkAlpha: 0.11)
    static let mine = Color(light: 0x17141A, dark: 0xFFFFFF, alpha: 0.18, darkAlpha: 0.25)
    static let unread = Color(light: 0x2F6FE0, dark: 0x5389E6)
    static let good = Color(light: 0x4E8F55, dark: 0x6FAE76)
    static let warn = Color(light: 0xA86A12, dark: 0xD9A24A)
    static let danger = Color(light: 0xC0392F, dark: 0xF0776B)
    static let dangerFill = Color(light: 0xD2483C, dark: 0xD2483C)
}

extension Color {
    init(light: UInt32, dark: UInt32, alpha: CGFloat = 1, darkAlpha: CGFloat = 1) {
        func make(_ hex: UInt32, _ a: CGFloat) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                    blue: CGFloat(hex & 0xff) / 255, alpha: a)
        }
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? make(dark, darkAlpha) : make(light, alpha) })
    }
}

/// Lets the desktop through the whole window, blurred, the way terminals do it. Apple's own
/// materials are close to opaque in dark mode; this is only the blur, so the panes' tints decide
/// how much shows. It is not a public call: looked up when needed, and `Backdrop` stands in for it.
enum WindowBlur {
    private typealias Connection = @convention(c) () -> UInt
    private typealias SetRadius = @convention(c) (UInt, Int, Int32) -> Int32
    private static func find<T>(_ name: String, _: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }   // -2: RTLD_DEFAULT
    }
    private static let connection = find("CGSDefaultConnectionForThread", Connection.self)
    private static let setRadius = find("CGSSetWindowBackgroundBlurRadius", SetRadius.self)
    static var available: Bool { connection != nil && setRadius != nil }

    @MainActor static func apply(to w: NSWindow) {
        w.isOpaque = false
        w.backgroundColor = .clear
        // No window number until it is first on screen; the occlusion notice below calls again then.
        guard w.windowNumber > 0, let connection, let setRadius else { return }
        _ = setRadius(connection(), w.windowNumber, 45)
    }

    struct Marker: NSViewRepresentable {
        final class V: NSView {
            private var watch: NSObjectProtocol?
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                watch.map(NotificationCenter.default.removeObserver)
                watch = nil
                guard let w = window else { return }
                WindowBlur.apply(to: w)
                watch = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak w] _ in
                    MainActor.assumeIsolated { if let w { WindowBlur.apply(to: w) } }
                }
            }
            deinit { watch.map(NotificationCenter.default.removeObserver) }
        }
        func makeNSView(context: Context) -> V { V() }
        func updateNSView(_ v: V, context: Context) {}
    }
}

/// A pane's background: its tint over the blur. Solid when the Mac is set to reduce transparency.
struct PaneBackground: View {
    let tint: Color
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body: some View {
        ZStack {
            if solid { Color(nsColor: .windowBackgroundColor) }
            else if WindowBlur.available { WindowBlur.Marker() }
            else { Backdrop() }
            tint
        }
        .ignoresSafeArea()
    }
}

/// Apple's blur of what is behind the window. Stays on when another app is in front.
struct Backdrop: NSViewRepresentable {
    /// For a borderless window, which has no rounded corners of its own.
    var radius: CGFloat = 0

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        if radius > 0 {
            let r = radius, side = r * 2 + 1
            let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
                return true
            }
            mask.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
            mask.resizingMode = .stretch
            v.maskImage = mask
        }
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

extension View {
    /// A pane of the window: tinted blur, up under the toolbar too.
    func pane(_ tint: Color) -> some View {
        background { PaneBackground(tint: tint) }
    }

    /// A piece floating over a pane: glass where macOS has it.
    @ViewBuilder func floating(_ radius: CGFloat) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular, in: .rect(cornerRadius: radius))
        } else {
            background(.regularMaterial, in: .rect(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.line))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
        }
    }

    /// A bar at an edge of a scroll view, which scrolls on underneath it.
    @ViewBuilder func bar<B: View>(_ edge: VerticalEdge, @ViewBuilder _ content: () -> B) -> some View {
        if #available(macOS 26.0, *) {
            safeAreaBar(edge: edge, spacing: 0, content: content)
        } else {
            safeAreaInset(edge: edge, spacing: 0, content: content)
        }
    }
}

extension String {
    /// The phone and the link write in lowercase; on screen a line starts like a sentence.
    var sentence: String { hasPrefix("macOS") ? self : prefix(1).uppercased() + dropFirst() }
}

// MARK: people

/// A contact's photo, or their initials.
struct Avatar: View {
    @EnvironmentObject var model: AppModel
    /// nil: a group.
    let number: String?
    var name = ""
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            if let img = photo {
                Image(nsImage: img).resizable().scaledToFill()
            } else {
                Circle().fill(LinearGradient(colors: [Color(light: 0xA3A0A8, dark: 0x858189), Color(light: 0x85818B, dark: 0x5B5760)],
                                             startPoint: .top, endPoint: .bottom))
                if let mark {
                    Text(mark).font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                } else {
                    Image(systemName: number == nil ? "person.2.fill" : "person.fill").font(.system(size: size * 0.4))
                }
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: model.linked) { if let number { model.loadPhoto(of: number) } }
        .accessibilityHidden(true)
    }

    private var photo: NSImage? { number.flatMap(model.contact(for:)).flatMap { model.photos[$0.k] } }

    /// Initials, or the emoji of somebody saved as one. Nobody's, for a bare number.
    private var mark: String? {
        guard number != nil else { return nil }
        if let c = name.first, c.unicodeScalars.first?.properties.isEmojiPresentation == true { return String(c) }
        let words = name.split(separator: " ").filter { $0.first?.isLetter == true }
        guard let first = words.first?.first else { return nil }
        return (String(first) + (words.count > 1 ? String(words[words.count - 1].prefix(1)) : "")).uppercased()
    }
}

// MARK: controls

/// A soft field, for search, names and addresses.
struct SoftField: View {
    let placeholder: String
    @Binding var text: String
    var icon: String?
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            if let icon { Image(systemName: icon).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.faint) }
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Theme.faint))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit(onSubmit)
            if icon != nil, !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }
                    .buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Theme.card, in: Capsule())
        .overlay(Capsule().strokeBorder(focused ? Theme.faint : Theme.line))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

/// List and sidebar rows: a rounded fill, soft on hover, firmer when selected.
struct RowStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration, selected: selected) }

    private struct Row: View {
        let configuration: Configuration
        let selected: Bool
        @State private var hovering = false
        var body: some View {
            configuration.label
                .background(selected ? Theme.selection : hovering || configuration.isPressed ? Theme.hover : .clear, in: .rect(cornerRadius: 10))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Buttons in sheets, on cards and on the pairing screen. One per place is prominent.
struct SoftButton: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, prominent: prominent) }

    private struct Face: View {
        let configuration: Configuration
        let prominent: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false
        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(prominent ? Theme.onHighlight : Theme.text)
                .padding(.horizontal, 15)
                .frame(height: 30)
                .background(prominent ? Theme.highlight : Theme.selection, in: Capsule())
                .overlay(Capsule().fill(.white.opacity(hovering && enabled ? 0.08 : 0)))
                .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }
}

/// The round buttons of a call.
struct CircleButton: View {
    enum Kind { case plain, on, answer, end }
    let icon: String
    let title: String
    var kind: Kind = .plain
    var size: CGFloat = 36
    var titled = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(kind == .plain ? Theme.text : kind == .on ? Theme.onHighlight : .white)
                    .frame(width: size, height: size)
                    .background(fill, in: Circle())
                    .contentShape(Circle())
                if titled { Text(title).font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize() }
            }
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private var fill: Color {
        switch kind {
        case .plain: return Theme.selection
        case .on: return Theme.highlight
        case .answer: return Theme.good
        case .end: return Theme.dangerFill
        }
    }
}

/// What an empty pane says.
struct EmptyPane: View {
    let icon: String
    let title: String
    var hint = ""
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 34, weight: .light)).foregroundStyle(Theme.faint).padding(.bottom, 4)
            Text(title).font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.dim)
            if !hint.isEmpty { Text(hint).font(.system(size: 13)).foregroundStyle(Theme.faint).multilineTextAlignment(.center) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The reading pane's end of the toolbar: what is open on the left, its buttons on the right.
/// Every pane has one, even an empty one: it is what keeps the list's own title and button
/// over the list.
@ToolbarContentBuilder
func paneHeader<C: View>(@ViewBuilder _ content: @escaping () -> C) -> some ToolbarContent {
    if #available(macOS 26.0, *) {
        // Text, not a button: no glass behind it.
        ToolbarItem(placement: .primaryAction, content: content).sharedBackgroundVisibility(.hidden)
        ToolbarSpacer(.flexible, placement: .primaryAction)
    } else {
        ToolbarItem(placement: .primaryAction, content: content)
        ToolbarItem(placement: .primaryAction) { Spacer() }
    }
}

extension View {
    /// Keeps a scroll view from running up behind the toolbar. The toolbar is clear and so is the
    /// window, so macOS blurs nothing there and the two texts would show at once.
    func belowToolbar() -> some View {
        VStack(spacing: 0) { Color.clear.frame(height: 1); self }
    }

    /// What scrolls past the top or bottom fades out instead of being cut.
    func fadingEdges(_ height: CGFloat = 12) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: height)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: height)
            }
        }
    }
}

// MARK: dates, in the Mac's own format

enum Fmt {
    private static func make(_ set: (DateFormatter) -> Void) -> DateFormatter {
        let f = DateFormatter()
        set(f)
        return f
    }
    private static let clockF = make { $0.dateStyle = .none; $0.timeStyle = .short }
    private static let weekdayF = make { $0.setLocalizedDateFormatFromTemplate("EEEE") }
    private static let dayF = make { $0.setLocalizedDateFormatFromTemplate("MMMd") }
    private static let longDayF = make { $0.setLocalizedDateFormatFromTemplate("EEEMMMd") }
    private static let yearF = make { $0.setLocalizedDateFormatFromTemplate("yMMMd") }

    private static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    private static func day(_ d: Date, long: Bool) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        if let days = cal.dateComponents([.day], from: d, to: Date()).day, days < 6 { return weekdayF.string(from: d) }
        if !cal.isDate(d, equalTo: Date(), toGranularity: .year) { return yearF.string(from: d) }
        return (long ? longDayF : dayF).string(from: d)
    }

    static func clock(_ ms: Int64) -> String { clockF.string(from: date(ms)) }

    /// For lists: the time today, the day before that.
    static func time(_ ms: Int64) -> String {
        Calendar.current.isDateInToday(date(ms)) ? clock(ms) : day(date(ms), long: false)
    }

    static func stamp(_ ms: Int64) -> String { day(date(ms), long: true) + " " + clock(ms) }

    static func duration(_ s: Int64) -> String {
        s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
