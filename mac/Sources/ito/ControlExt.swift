import Foundation
import ItoKit

/// The control socket's commands (ItoKit/Control.swift says who can reach it). A script can
/// use them to pair this Mac with the phone again after ito was reinstalled there,
/// comparing the codes itself:
///
///   status                        state=, code=, confirmed=, phone=, why=, phone_fp=, mac_fp=
///   pair <host:port> <phone fp>   start pairing with the phone at that address, if it has that key
///   accept <code>                 yes, only if that is the code being shown
///   cancel                        stop pairing
///   unpin                         forget the paired phone's key, keep every message
extension AppModel {
    func startControl() {
        let identity = self.identity
        let server = ControlServer(path: ControlServer.defaultPath()) { [weak self] words in
            // Off the main thread: reading the Mac's own key can wait on the Keychain.
            let macFp = (try? identity.staticKey()).map { Sas.fingerprint($0.pub) } ?? "unknown"
            return DispatchQueue.main.sync {
                MainActor.assumeIsolated { self?.control(words, macFp: macFp) ?? "error: ito is quitting" }
            }
        }
        do {
            try server.start()
            controlServer = server
        } catch {
            notice = "control socket: \(error)"
        }
    }

    func control(_ w: [String], macFp: String) -> String {
        switch w.first {
        case "status":
            var lines: [String]
            switch linkState {
            case .unpaired: lines = ["state=unpaired"]
            case .searching: lines = ["state=searching"]
            case .connecting(let to): lines = ["state=connecting", "phone=\(to)"]
            case .pairing(let code, let phone, let confirmed):
                lines = ["state=pairing", "code=\(code ?? "")", "confirmed=\(confirmed)", "phone=\(phone)"]
            case .linked(let phone): lines = ["state=linked", "phone=\(phone)"]
            case .failed(let why): lines = ["state=failed", "why=\(why)"]
            }
            lines.append("phone_fp=\(identity.knownPhone?.fingerprint ?? "none")")
            lines.append("mac_fp=\(macFp)")
            return lines.joined(separator: "\n")
        case "pair":
            guard w.count == 3, w[2].count == 8, w[2].allSatisfy(\.isHexDigit),
                  let phone = LinkClient.Found.manual(w[1], fingerprint: w[2]) else {
                return "error: pair <host:port> <8-hex phone fingerprint>"
            }
            link.pair(with: phone)
            return "pairing with \(w[1])"
        case "accept":
            guard w.count == 2 else { return "error: accept <code>" }
            guard case .pairing(let code?, _, false) = linkState, code == w[1] else {
                return "error: that is not the code being shown"
            }
            link.confirmPairing(true)
            return "accepted"
        case "cancel":
            link.cancelPairing()
            return "cancelled"
        case "unpin":
            link.forgetPhone()
            paired = nil
            return "unpinned (messages kept)"
        default:
            return "usage: status | pair <host:port> <phone fp> | accept <code> | cancel | unpin"
        }
    }
}
