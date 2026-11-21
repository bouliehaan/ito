import Foundation
import Network
import XCTest
@testable import ItoKit

/// The control socket a script pairs through, and who the link lets in while pairing.
final class ControlTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        // Short: a Unix socket path has to fit in 104 bytes.
        dir = URL(fileURLWithPath: "/tmp/ito-ctl-\(UUID().uuidString.prefix(8))")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testAnswersOneLineAndOnlyItsOwner() throws {
        let path = dir.appendingPathComponent("control.sock").path
        let server = ControlServer(path: path) { words in "got " + words.joined(separator: ",") }
        try server.start()
        defer { server.stop() }

        XCTAssertEqual(try ControlServer.send("pair  10.0.0.5:6969 abcd1234", to: path), "got pair,10.0.0.5:6969,abcd1234")
        XCTAssertEqual(try ControlServer.send("status", to: path), "got status")
        let mode = (try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(mode, 0o600, "only this user may connect")

        server.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path), "stopping removes the socket")
        XCTAssertThrowsError(try ControlServer.send("status", to: path))
    }

    func testPairingMayReplaceThePinnedPhoneButOnlyWithTheKeyAskedFor() {
        let old = DhKey().pub, new = DhKey().pub
        let asked = LinkClient.Found.manual("10.0.0.5:6969", fingerprint: Sas.fingerprint(new))!
        let anyKey = LinkClient.Found.manual("10.0.0.5:6969")!

        // Ordinary reconnects: only the pinned phone.
        XCTAssertEqual(LinkClient.admit(remote: old, pinned: old, pairing: nil), .proceed)
        guard case .wrongKey = LinkClient.admit(remote: new, pinned: old, pairing: nil) else {
            return XCTFail("a different key without pairing must be refused")
        }
        XCTAssertEqual(LinkClient.admit(remote: new, pinned: nil, pairing: nil), .drop)

        // ito reinstalled on the phone: pairing replaces the old pin (the code still has to match).
        XCTAssertEqual(LinkClient.admit(remote: new, pinned: old, pairing: asked), .proceed)
        XCTAssertEqual(LinkClient.admit(remote: new, pinned: old, pairing: anyKey), .proceed)
        // ...but never with a phone that has some other key than the one asked for.
        guard case .wrongKey = LinkClient.admit(remote: old, pinned: old, pairing: asked) else {
            return XCTFail("pairing by fingerprint must refuse any other key")
        }
    }
}
