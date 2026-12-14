import SwiftUI

/// The UI test target application Xcode requires for a UI testing bundle. DeviceLab never drives it: the runner
/// works on whatever app is in the foreground (or the one named by bundle id) and on SpringBoard.
@main
struct RunnerHostApp: App {
    var body: some Scene {
        WindowGroup {
            Text("DeviceLab iOS UI runner host")
                .padding()
        }
    }
}
