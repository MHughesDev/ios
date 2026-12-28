import Foundation
import GuestProtocol
import UIKit
import XCTest

/// The iOS UI runner (DeviceLab ADR-0029): one long-running UI test that serves devicelab-guest/1 on
/// 127.0.0.1:$DEVICELAB_RUNNER_PORT until DeviceLab stops the test run. See runner/README.md.
final class DeviceLabRunnerTests: XCTestCase {
    static let guestName = "devicelab-ios-runner"

    override func record(_ issue: XCTIssue) {
        // An XCUIElement failure during a request becomes that request's `failed` error, not a test failure.
        if IssueTrap.shared.capture(issue.compactDescription) { return }
        super.record(issue)
    }

    @MainActor
    func testServe() async throws {
        continueAfterFailure = true
        executionTimeAllowance = 7 * 24 * 3600  // only applies with -test-timeouts-enabled YES

        let config: RunnerConfig
        switch RunnerConfig.from(environment: ProcessInfo.processInfo.environment) {
        case let .success(c): config = c
        case let .failure(e):
            XCTFail("DEVICELAB_RUNNER: \(e). Set it with TEST_RUNNER_\(RunnerConfig.tokenKey) etc.; see runner/README.md")
            return
        }
        let version = Bundle(for: DeviceLabRunnerTests.self)
            .infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        let identity = GuestIdentity(name: Self.guestName, version: version,
                                     osVersion: UIDevice.current.systemVersion)
        let dispatcher = makeRunnerDispatcher(config: config, identity: identity, driver: XCUIDriver())
        let server = try LoopbackServer(port: config.port, dispatcher: dispatcher, timeoutMs: config.timeoutMs)
        do {
            try server.start()
        } catch {
            XCTFail("DEVICELAB_RUNNER: cannot listen on 127.0.0.1:\(config.port): \(error)")
            return
        }
        // DeviceLab may watch the test log for this line; calling hello until it answers works as well.
        print("DEVICELAB_RUNNER_READY port=\(config.port) version=\(version)")
        // Each authenticated RPC dispatches to the main queue. Suspend this
        // test between checks so XCTest can service that queue, including the
        // initial hello, without entering a nested synchronous run loop.
        defer { server.stop() }
        while server.failure == nil {
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        XCTFail("DEVICELAB_RUNNER: \(server.failure ?? "server stopped")")
    }
}
