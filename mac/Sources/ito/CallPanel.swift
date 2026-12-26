import AppKit
import Combine
import ItoKit
import SwiftUI

/// A small floating window for the live call, above everything, on every
/// Space. Rings (a looped system sound) while the phone rings.
/// Takes keyboard digits straight to DTMF while the call panel is focused.
final class CallNSPanel: NSPanel {
    var onKey: ((String) -> Void)?
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {
        if let s = event.charactersIgnoringModifiers, s.count == 1, "0123456789*#".contains(s) { onKey?(s) } else { super.keyDown(with: event) }
    }
}

@MainActor
final class CallPanelController {
    private var panel: CallNSPanel?
    private var cancel: AnyCancellable?
    private var keypadCancel: AnyCancellable?
    private var ring: Timer?
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        cancel = model.$call.receive(on: RunLoop.main).sink { [weak self] call in self?.update(call) }
        keypadCancel = model.$callKeypad.receive(on: RunLoop.main).sink { [weak self] on in self?.resize(keypad: on) }
    }

    /// Grow downward for the keypad, keeping the top edge where the user put it.
    private func resize(keypad: Bool) {
        guard let p = panel else { return }
        var f = p.frame
        let h = CallPanelView.height(keypad: keypad)
        f.origin.y += f.height - h
        f.size.height = h
        p.setFrame(f, display: true, animate: false)
    }

    private func update(_ call: CallInfo?) {
        if call?.state == "ringing" { startRinging() } else { stopRinging() }
        guard call != nil else {
            panel?.orderOut(nil)
            return
        }
        if panel == nil {
            let size = NSSize(width: CallPanelView.width, height: CallPanelView.height(keypad: model.callKeypad))
            // Borderless: the view draws its own rounded card, and the shadow follows it.
            let p = CallNSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            p.onKey = { [weak model] k in model?.dtmf(k) }
            p.isMovableByWindowBackground = true
            p.level = AppModel.scratch ? .normal : .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            let host = NSHostingView(rootView: CallPanelView().environmentObject(model))
            host.sizingOptions = []
            p.contentView = host
            if let screen = NSScreen.main?.visibleFrame {
                p.setFrameTopLeftPoint(NSPoint(x: screen.maxX - size.width - 20, y: screen.maxY - 20))
            }
            panel = p
        }
        if AppModel.scratch { panel?.orderBack(nil) } else { panel?.orderFrontRegardless() }
    }

    private func startRinging() {
        guard ring == nil, !AppModel.scratch else { return }
        let sound = NSSound(named: "Glass")
        sound?.play()
        ring = Timer.scheduledTimer(withTimeInterval: 2.2, repeats: true) { _ in sound?.stop(); sound?.play() }
    }

    private func stopRinging() {
        ring?.invalidate()
        ring = nil
    }
}

struct CallPanelView: View {
    @EnvironmentObject var model: AppModel

    static let width: CGFloat = 340
    static func height(keypad: Bool) -> CGFloat { keypad ? 560 : 284 }

    var body: some View {
        VStack(spacing: 0) {
            if let c = model.call {
                Avatar(number: c.number, name: c.title, size: 76).padding(.top, 26)
                Text(c.title).font(.system(size: 20, weight: .semibold)).lineLimit(1).padding(.top, 12)
                CallStatus(call: c).font(.system(size: 13)).foregroundStyle(Theme.dim).padding(.top, 3)
                if model.callKeypad && (c.state == "active" || c.state == "dialing") {
                    Text(model.dialed.isEmpty ? "Type or click digits" : model.dialed)
                        .font(.system(size: model.dialed.isEmpty ? 13 : 20, weight: model.dialed.isEmpty ? .regular : .light)).monospacedDigit()
                        .foregroundStyle(model.dialed.isEmpty ? Theme.faint : Theme.text)
                        .lineLimit(1).truncationMode(.head)
                        .frame(height: 26).padding(.vertical, 8)
                    Keypad(size: 54) { model.dtmf($0) }
                }
                Spacer(minLength: 10)
                CallControls(call: c, size: 46, titled: true)
                if c.state == "ringing", !c.full {
                    Text("Answering here needs the phone's system install").font(.system(size: 11)).foregroundStyle(Theme.faint).padding(.top, 8)
                }
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background { ZStack { Backdrop(radius: 28); RoundedRectangle(cornerRadius: 28).fill(Theme.panel) } }
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(Theme.line))
        .foregroundStyle(Theme.text)
    }
}

/// The live call across the top of the reading pane, so it is never only in the floating panel.
struct CallBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let c = model.call, c.state != "ended" {
            HStack(spacing: 11) {
                Avatar(number: c.number, name: c.title, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    CallStatus(call: c).font(.system(size: 12)).foregroundStyle(Theme.dim).lineLimit(1)
                }
                Spacer(minLength: 12)
                CallControls(call: c, size: 34)
            }
            .padding(.leading, 10).padding(.trailing, 12).padding(.vertical, 9)
            .floating(27)
            .frame(maxWidth: 780)
            .padding(.horizontal, 20).padding(.vertical, 8)
            .frame(maxWidth: .infinity)
        }
    }
}

/// What the call is doing, and for how long.
struct CallStatus: View {
    let call: CallInfo
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(text(ctx.date)).monospacedDigit()
        }
    }

    private func text(_ now: Date) -> String {
        switch call.state {
        case "ringing": return "Incoming call"
        case "dialing": return "Calling…"
        case "held": return "On hold"
        case "ended": return "Call ended"
        default:
            let place = call.audio ? "On this Mac" : "On the phone"
            return call.since > 0 ? place + " · " + Fmt.duration(max(0, Int64(now.timeIntervalSince1970) - call.since / 1000)) : place
        }
    }
}

struct CallControls: View {
    @EnvironmentObject var model: AppModel
    let call: CallInfo
    let size: CGFloat
    var titled = false

    var body: some View {
        switch call.state {
        case "ended":
            EmptyView()
        case "ringing":
            HStack(spacing: titled ? 64 : 10) {
                CircleButton(icon: "phone.down.fill", title: "Decline", kind: .end, size: titled ? 58 : size, titled: titled) { model.decline() }
                CircleButton(icon: "phone.fill", title: "Answer", kind: .answer, size: titled ? 58 : size, titled: titled) { model.answer() }
                    .disabled(!call.full)
            }
        default:
            HStack(alignment: .top, spacing: titled ? 14 : 8) {
                if call.audio {
                    CircleButton(icon: model.callMuted ? "mic.slash.fill" : "mic.fill", title: model.callMuted ? "Unmute" : "Mute",
                                 kind: model.callMuted ? .on : .plain, size: size, titled: titled) { model.callMuted.toggle() }
                }
                if call.full {
                    CircleButton(icon: "circle.grid.3x3.fill", title: "Keypad", kind: model.callKeypad ? .on : .plain, size: size, titled: titled) { model.callKeypad.toggle() }
                    CircleButton(icon: call.state == "held" ? "play.fill" : "pause.fill", title: call.state == "held" ? "Resume" : "Hold",
                                 kind: call.state == "held" ? .on : .plain, size: size, titled: titled) { model.hold(call.state != "held") }
                }
                if call.audio {
                    CircleButton(icon: "smartphone", title: "To Phone", size: size, titled: titled) { model.moveCallToPhone() }
                } else if call.state == "active", call.full, model.phone.callAudio == "ok" {
                    CircleButton(icon: "desktopcomputer", title: "To Mac", kind: .answer, size: size, titled: titled) { model.takeCallHere() }
                }
                CircleButton(icon: "phone.down.fill", title: "End", kind: .end, size: size, titled: titled) { model.hangup() }
            }
        }
    }
}
