import Foundation

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Blocking POSIX sockets on the loopback interface, the same code on macOS and Linux (Network.framework does not
/// exist on Linux, and the core is tested there). Every listener binds `127.0.0.1` and nothing else
/// (`devicelab-emu/1`, "Security").
public enum Loopback {
    public static let host = "127.0.0.1"

    /// A write to a closed socket must fail with an error, not end the process.
    public static func ignoreBrokenPipes() {
        signal(SIGPIPE, SIG_IGN)
    }

    static func address(port: Int) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        return address
    }
}

public enum SocketError: Error, CustomStringConvertible, Equatable {
    case failed(String)

    public var description: String {
        switch self {
        case .failed(let why): return why
        }
    }

    static func last(_ what: String) -> SocketError {
        .failed("\(what): \(String(cString: strerror(errno)))")
    }
}

// The C functions under names the classes below do not reuse for their own methods.
private func sysClose(_ fd: Int32) { _ = close(fd) }
private func sysAccept(_ fd: Int32) -> Int32 { accept(fd, nil, nil) }
private func sysConnect(_ fd: Int32, _ address: UnsafePointer<sockaddr>, _ length: socklen_t) -> Int32 {
    connect(fd, address, length)
}

/// One connected TCP socket. Reads and writes block; `close()` from another thread ends a blocked read.
public final class TCPStream: @unchecked Sendable {
    public let fd: Int32
    private let lock = NSLock()
    private var closed = false

    init(fd: Int32) {
        self.fd = fd
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        #if canImport(Darwin)
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        setsockopt(fd, Int32(IPPROTO_TCP), TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Connects to `127.0.0.1:port`. Nil when nothing answers there.
    public static func connect(port: Int) -> TCPStream? {
        #if canImport(Glibc)
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard fd >= 0 else { return nil }
        var address = Loopback.address(port: port)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sysConnect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else {
            sysClose(fd)
            return nil
        }
        return TCPStream(fd: fd)
    }

    /// Reads up to `max` bytes. Empty at end of stream, on an error, or after `close()`.
    public func read(max: Int = 64 * 1024) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: max)
        while true {
            let n = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, max, 0) }
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return [] }
            return Array(buffer[0..<n])
        }
    }

    /// Writes everything, or returns false when the peer is gone.
    @discardableResult
    public func write(_ bytes: [UInt8]) -> Bool {
        var offset = 0
        while offset < bytes.count {
            #if canImport(Glibc)
            let flags = Int32(MSG_NOSIGNAL)
            #else
            let flags: Int32 = 0
            #endif
            let n = bytes.withUnsafeBytes { send(fd, $0.baseAddress! + offset, bytes.count - offset, flags) }
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return false }
            offset += n
        }
        return true
    }

    @discardableResult
    public func write(_ data: Data) -> Bool { write([UInt8](data)) }

    /// Waits up to `timeout` seconds for something to read. True when a read would not block.
    public func waitReadable(timeout: TimeInterval) -> Bool {
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let result = poll(&descriptor, 1, Int32(timeout * 1000))
        return result > 0
    }

    /// Wake a worker blocked on this socket. The worker still owns the descriptor
    /// until it leaves its poll/read/write loop and calls close().
    func interrupt() {
        lock.lock()
        defer { lock.unlock() }
        if !closed { shutdown(fd, Int32(SHUT_RDWR)) }
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        shutdown(fd, Int32(SHUT_RDWR))
        sysClose(fd)
    }
}

/// A listening socket on `127.0.0.1`. `port` 0 takes a free one.
public final class TCPListener: @unchecked Sendable {
    public private(set) var port: Int = 0
    private var fd: Int32 = -1
    private let lock = NSLock()
    private var closed = false

    public init(port requested: Int = 0) throws {
        #if canImport(Glibc)
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard fd >= 0 else { throw SocketError.last("cannot open a socket") }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = Loopback.address(port: requested)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else {
            let error = SocketError.last("cannot listen on \(Loopback.host):\(requested)")
            sysClose(fd)
            throw error
        }
        guard listen(fd, 64) == 0 else {
            let error = SocketError.last("cannot listen on \(Loopback.host):\(requested)")
            sysClose(fd)
            throw error
        }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard named == 0 else {
            sysClose(fd)
            throw SocketError.last("cannot read the listening port")
        }
        self.fd = fd
        self.port = Int(UInt16(bigEndian: address.sin_port))
    }

    /// Waits for the next connection. Nil once the listener is closed.
    public func accept() -> TCPStream? {
        while true {
            lock.lock()
            let isClosed = closed
            lock.unlock()
            if isClosed { return nil }
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 200)
            if ready <= 0 { continue }
            let client = sysAccept(fd)
            if client < 0 {
                if errno == EINTR || errno == EAGAIN || errno == ECONNABORTED { continue }
                return nil
            }
            return TCPStream(fd: client)
        }
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        // The accept loop notices within its poll interval; it does not use the descriptor after this returns.
        let descriptor = fd
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { sysClose(descriptor) }
    }

    /// Runs `body` for every connection on its own thread, until `close()`.
    public func serve(name: String, _ body: @escaping @Sendable (TCPStream) -> Void) {
        let thread = Thread { [self] in
            while let client = accept() {
                let worker = Thread { body(client) }
                worker.name = "\(name)-connection"
                worker.stackSize = 512 * 1024
                worker.start()
            }
        }
        thread.name = "\(name)-accept"
        thread.start()
    }
}

/// Runs async work from a thread that blocks on sockets, and waits for the answer.
func blockingAwait<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) -> Result<T, Error> {
    let semaphore = DispatchSemaphore(value: 0)
    let box = ResultBox<T>()
    Task {
        do { box.set(.success(try await work())) } catch { box.set(.failure(error)) }
        semaphore.signal()
    }
    semaphore.wait()
    return box.get()
}

private final class ResultBox<T: Sendable>: @unchecked Sendable {
    private var value: Result<T, Error>?
    private let lock = NSLock()
    func set(_ result: Result<T, Error>) { lock.lock(); value = result; lock.unlock() }
    func get() -> Result<T, Error> { lock.lock(); defer { lock.unlock() }; return value! }
}
