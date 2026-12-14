// swift-tools-version:5.9
// The devicelab-guest/1 protocol core of the iOS UI runner: request framing, the handshake, the capability
// registry, method dispatch and the unified UI tree. Foundation only (no XCTest, no UIKit), so it builds and is
// unit-tested on macOS and Linux without a simulator. The XCUITest side (runner/RunnerUITests) implements
// `RunnerDriver` and serves `Dispatcher` over loopback HTTP.
import PackageDescription

let package = Package(
    name: "GuestProtocol",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "GuestProtocol", targets: ["GuestProtocol"]),
    ],
    targets: [
        .target(name: "GuestProtocol"),
        .testTarget(name: "GuestProtocolTests", dependencies: ["GuestProtocol"]),
    ]
)
