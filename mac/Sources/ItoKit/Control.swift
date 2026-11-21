import Darwin
import Foundation

/// A local control socket for scripts run as this Mac's own user (for example one run over
/// ssh that re-pairs the phone after ito was reinstalled on it). One request per connection:
/// a line of words in, the answer out, then the socket closes. From a shell:
///
///     echo status | nc -U ~/Library/Application\ Support/ito/control.sock
///
/// Only the owner can reach it: the socket file is 0600, and a connection from any other uid
/// is closed unanswered (getpeereid). Not a URL scheme, not on the network: a web page or
/// another device can't get to it.
public final class ControlServer: @unchecked Sendable {
    public typealias Handler = @Sendable ([String]) -> String

    public let path: String
    private let handler: Handler
    private var fd: Int32 = -1
    private let lock = NSLock()

    public init(path: String, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
    }

    public static func defaultPath() -> String {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ito/control.sock").path
    }

    public struct Failed: Error, CustomStringConvertible {
        public let description: String
    }

    public func start() throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { throw Failed(description: "socket: \(errno)") }
        var addr = try Self.address(path)
        unlink(path)
        // Created 0600 from the start: no window in which someone else could connect.
        let old = umask(0o177)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(old)
        guard bound == 0, chmod(path, 0o600) == 0, listen(s, 4) == 0 else {
            let e = errno
            close(s)
            throw Failed(description: "cannot listen on \(path): \(String(cString: strerror(e)))")
        }
        lock.lock(); fd = s; lock.unlock()
        Thread { [weak self] in self?.acceptLoop(s) }.start()
    }

    public func stop() {
        lock.lock(); let s = fd; fd = -1; lock.unlock()
        if s >= 0 { shutdown(s, SHUT_RDWR); close(s); unlink(path) }
    }

    deinit { stop() }

    private func acceptLoop(_ s: Int32) {
        while true {
            let c = accept(s, nil, nil)
            if c < 0 {
                if errno == EINTR { continue }
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { [handler] in Self.serve(c, handler) }
        }
    }

    private static func serve(_ c: Int32, _ handler: Handler) {
        defer { close(c) }
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(c, &uid, &gid) == 0, uid == getuid() else { return }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 1024)
        while data.count < 4096, !data.contains(0x0A) {
            let n = read(c, &buf, buf.count)
            if n <= 0 { break }
            data.append(contentsOf: buf[0..<n])
        }
        let line = String(decoding: data.prefix { $0 != 0x0A }, as: UTF8.self)
        let words = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let answer = Array((handler(words) + "\n").utf8)
        var sent = 0
        while sent < answer.count {
            let n = answer[sent...].withUnsafeBytes { write(c, $0.baseAddress, $0.count) }
            if n <= 0 { break }
            sent += n
        }
    }

    static func address(_ path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else { throw Failed(description: "socket path too long: \(path)") }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return addr
    }

    /// The client side, for tests and anything in-process; a shell uses `nc -U`.
    public static func send(_ line: String, to path: String) throws -> String {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { throw Failed(description: "socket: \(errno)") }
        defer { close(s) }
        var addr = try address(path)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0 else { throw Failed(description: "connect: \(String(cString: strerror(errno)))") }
        let out = Array((line + "\n").utf8)
        _ = out.withUnsafeBytes { write(s, $0.baseAddress, $0.count) }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 1024)
        while true {
            let n = read(s, &buf, buf.count)
            if n <= 0 { break }
            data.append(contentsOf: buf[0..<n])
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
}
