import Foundation
import XCTest
@testable import EmulatorCore

final class GuestBridgeLifetimeTests: XCTestCase {
    private func echoRunner() throws -> TCPListener {
        let listener = try TCPListener()
        listener.serve(name: "test-runner") { stream in
            defer { stream.close() }
            while true {
                let data = stream.read()
                if data.isEmpty || !stream.write(data) { return }
            }
        }
        return listener
    }

    private func exchange(_ stream: TCPStream, _ byte: UInt8) {
        XCTAssertTrue(stream.write([byte]))
        guard stream.waitReadable(timeout: 3) else { return XCTFail("No guest response") }
        XCTAssertEqual(stream.read(max: 1), [byte])
    }

    private func assertClosed(_ stream: TCPStream) {
        guard stream.waitReadable(timeout: 3) else { return XCTFail("Guest connection still open") }
        XCTAssertTrue(stream.read().isEmpty)
    }

    func testClosingOneBridgeDisconnectsAllItsClientsAndLeavesOtherDevicesAlone() throws {
        let runner = try echoRunner()
        defer { runner.close() }
        let first = try GuestBridge { runner.port }
        let second = try GuestBridge { runner.port }
        defer { first.close(); second.close() }
        let a = try XCTUnwrap(TCPStream.connect(port: first.port))
        let b = try XCTUnwrap(TCPStream.connect(port: first.port))
        let other = try XCTUnwrap(TCPStream.connect(port: second.port))
        defer { a.close(); b.close(); other.close() }
        exchange(a, 1)
        exchange(b, 2)
        exchange(other, 3)

        first.close()
        first.close()
        assertClosed(a)
        assertClosed(b)
        exchange(other, 4)
    }

    func testStopDuringRunnerLookupDisconnectsClientBeforeProbeReturns() throws {
        let runner = try echoRunner()
        defer { runner.close() }
        let started = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let bridge = try GuestBridge {
            started.signal()
            _ = resume.wait(timeout: .now() + 10)
            return runner.port
        }
        defer { resume.signal(); bridge.close() }
        let client = try XCTUnwrap(TCPStream.connect(port: bridge.port))
        defer { client.close() }
        XCTAssertEqual(started.wait(timeout: .now() + 3), .success)
        bridge.close()
        assertClosed(client)
    }
}
