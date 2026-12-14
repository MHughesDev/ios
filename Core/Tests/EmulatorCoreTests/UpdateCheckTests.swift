import EmulatorCore
import Foundation
import XCTest

private final class FakeHTTP: HTTPSource, @unchecked Sendable {
    var result: Result<HTTPResult, Error>
    private let lock = NSLock()
    private var _requests: [(URL, [String: String])] = []
    var requests: [(URL, [String: String])] { lock.lock(); defer { lock.unlock() }; return _requests }

    init(_ result: Result<HTTPResult, Error>) { self.result = result }
    convenience init(json: String, status: Int = 200) {
        self.init(.success(HTTPResult(statusCode: status, body: Data(json.utf8))))
    }

    private func record(_ url: URL, _ headers: [String: String]) {
        lock.lock(); defer { lock.unlock() }
        _requests.append((url, headers))
    }

    func get(_ url: URL, headers: [String: String]) async throws -> HTTPResult {
        record(url, headers)
        return try result.get()
    }
}

private struct Boom: Error {}

private func releaseJSON(_ tag: String, draft: Bool = false, prerelease: Bool = false, dmg: Bool = true) -> String {
    let base = "https://github.com/MHughesDev/ios/releases"
    let assets = dmg
        ? "[{\"name\":\"iOS-Emulator-X.dmg\",\"browser_download_url\":\"\(base)/download/\(tag)/iOS-Emulator-X.dmg\"},"
            + "{\"name\":\"SHA256SUMS\",\"browser_download_url\":\"\(base)/download/\(tag)/SHA256SUMS\"}]"
        : "[]"
    return "{\"tag_name\":\"\(tag)\",\"html_url\":\"\(base)/tag/\(tag)\",\"draft\":\(draft),"
        + "\"prerelease\":\(prerelease),\"body\":\"notes \(tag)\",\"assets\":\(assets)}"
}

final class UpdateCheckTests: XCTestCase {
    func testSemanticVersionParsing() {
        XCTAssertEqual(SemanticVersion("1.2.3"), SemanticVersion(major: 1, minor: 2, patch: 3))
        XCTAssertEqual(SemanticVersion("v0.10.0")?.minor, 10)
        XCTAssertEqual(SemanticVersion("1.2.3-rc.1")?.prerelease, "rc.1")
        XCTAssertEqual(SemanticVersion("1.2.3+build5"), SemanticVersion("1.2.3"))
        XCTAssertEqual(SemanticVersion("v1.2.3")?.description, "1.2.3")
        for bad in ["", "1.2", "1.2.3.4", "a.b.c", "1.2.x", "runner-v0.1.0", "1.2.3-", "1..3"] {
            XCTAssertNil(SemanticVersion(bad), bad)
        }
    }

    func testSemanticVersionOrder() {
        XCTAssertLessThan(SemanticVersion("0.9.9")!, SemanticVersion("0.10.0")!)
        XCTAssertLessThan(SemanticVersion("1.0.0")!, SemanticVersion("1.0.1")!)
        XCTAssertLessThan(SemanticVersion("1.0.0-rc.1")!, SemanticVersion("1.0.0")!)
        XCTAssertLessThan(SemanticVersion("1.0.0-rc.2")!, SemanticVersion("1.0.0-rc.10")!)
        XCTAssertFalse(SemanticVersion("1.0.0")! < SemanticVersion("1.0.0")!)
    }

    func testNewerReleaseIsAvailable() async {
        let http = FakeHTTP(json: "[\(releaseJSON("v0.2.0")),\(releaseJSON("v0.1.0"))]")
        let status = await UpdateChecker(source: http).check(current: "0.1.0")
        guard case let .available(current, latest) = status else { return XCTFail("\(status)") }
        XCTAssertEqual(current.description, "0.1.0")
        XCTAssertEqual(latest.version.description, "0.2.0")
        XCTAssertEqual(latest.tag, "v0.2.0")
        XCTAssertEqual(latest.pageURL.absoluteString, "https://github.com/MHughesDev/ios/releases/tag/v0.2.0")
        XCTAssertEqual(latest.dmgURL?.lastPathComponent, "iOS-Emulator-X.dmg")
        XCTAssertEqual(latest.notes, "notes v0.2.0")
        // One read-only request, to the releases listing, and nothing else.
        XCTAssertEqual(http.requests.count, 1)
        XCTAssertEqual(
            http.requests[0].0.absoluteString, "https://api.github.com/repos/MHughesDev/ios/releases?per_page=30")
        XCTAssertEqual(http.requests[0].1["Accept"], "application/vnd.github+json")
    }

    func testSameOrOlderIsUpToDate() async {
        let http = FakeHTTP(json: "[\(releaseJSON("v0.1.0"))]")
        let same = await UpdateChecker(source: http).check(current: "0.1.0")
        XCTAssertEqual(same, .upToDate(SemanticVersion("0.1.0")!))
        let ahead = await UpdateChecker(source: http).check(current: "0.3.0")
        XCTAssertEqual(ahead, .upToDate(SemanticVersion("0.3.0")!))
    }

    func testRunnerDraftAndPrereleaseTagsAreIgnored() async {
        let list = [
            releaseJSON("runner-v9.9.9"), releaseJSON("v5.0.0", draft: true), releaseJSON("v4.0.0", prerelease: true),
            releaseJSON("v3.0.0-rc.1"), releaseJSON("nightly"), releaseJSON("v0.2.0", dmg: false),
        ].joined(separator: ",")
        let status = await UpdateChecker(source: FakeHTTP(json: "[\(list)]")).check(current: "0.1.0")
        guard case let .available(_, latest) = status else { return XCTFail("\(status)") }
        XCTAssertEqual(latest.tag, "v0.2.0")
        XCTAssertNil(latest.dmgURL)
    }

    func testNoAppReleaseIsUpToDate() async {
        let only = FakeHTTP(json: "[\(releaseJSON("runner-v0.1.0"))]")
        let status = await UpdateChecker(source: only).check(current: "0.1.0")
        XCTAssertEqual(status, .upToDate(SemanticVersion("0.1.0")!))
        let empty = await UpdateChecker(source: FakeHTTP(json: "[]")).check(current: "0.1.0")
        XCTAssertEqual(empty, .upToDate(SemanticVersion("0.1.0")!))
    }

    func testFailures() async {
        let down = await UpdateChecker(source: FakeHTTP(.failure(Boom()))).check(current: "0.1.0")
        guard case let .failed(reason) = down else { return XCTFail("\(down)") }
        XCTAssertTrue(reason.hasPrefix("could not reach GitHub"))
        let limited = await UpdateChecker(source: FakeHTTP(json: "{}", status: 403)).check(current: "0.1.0")
        XCTAssertEqual(limited, .failed("GitHub answered HTTP 403"))
        let junk = await UpdateChecker(source: FakeHTTP(json: "not json")).check(current: "0.1.0")
        XCTAssertEqual(junk, .failed("unreadable release list"))
        let badCurrent = await UpdateChecker(source: FakeHTTP(json: "[]")).check(current: "dev")
        guard case .failed = badCurrent else { return XCTFail("\(badCurrent)") }
    }
}

final class BundleResourcesTests: XCTestCase {
    func testResourcesFromTheHeadlessBinaryInsideTheApp() {
        let exe = URL(fileURLWithPath: "/Applications/iOS Emulator.app/Contents/MacOS/ios-emulator")
        XCTAssertEqual(
            RunnerArtifact.bundleResources(mainBundleResources: nil, executable: exe)?.path,
            "/Applications/iOS Emulator.app/Contents/Resources")
        let elsewhere = URL(fileURLWithPath: "/usr/local/bin/ios-emulator")
        XCTAssertNil(RunnerArtifact.bundleResources(mainBundleResources: nil, executable: elsewhere))
        XCTAssertNil(RunnerArtifact.bundleResources(mainBundleResources: nil, executable: nil))
        let given = URL(fileURLWithPath: "/x/Resources")
        XCTAssertEqual(RunnerArtifact.bundleResources(mainBundleResources: given, executable: exe), given)
    }
}
