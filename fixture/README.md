# OrbitProbe

OrbitProbe is a small, original UIKit application and XCUITest built for iPhone Simulator only. It has one text field and a Save button. Its only persisted data is a string in the app's UserDefaults. The browser package contains none of these files.

## Reading the matrix

See [Owned Simulator fixture](https://github.com/MHughesDev/ios/actions/workflows/fixture.yml) and select a commit. Its job summary records the date, revision, runner, Xcode and SDK versions, iOS runtime, model and outcome. Use that exact run link when citing a result. A verified row with successful cleanup means the simulator installed and launched this app, entered “orbit”, saved it, terminated and relaunched the app, read “orbit” again, uninstalled the app and deleted the disposable device. A failed stage, missing row or unavailable runtime supplies no passing evidence. A single runtime supplies no cross-version evidence. Physical devices and other apps remain untested.

The job runs when the fixture or its workflow changes. It selects the oldest and newest available iOS runtimes with iPhone models that meet the fixture’s iOS 16 deployment floor. It never downloads a runtime. Each test uses a fresh simulator with a unique name and verifies identity against the created device before cleanup. A mismatch stops cleanup. Hosted runner disposal is the fallback for interrupted runs. The job discards raw build logs, test results and simulator identities. No distribution certificate, development team or provisioning profile is required.

Run the Python selection and ownership checks locally with `python3 -m unittest test_fixture` after initializing the shared submodule. Native testing runs only in GitHub-hosted macOS CI. Revert the fixture PR to remove this gate without changing the browser or launcher.

## Read-only status evidence

After relaunch, the fixture checks the shared broker and mobile adapter against
a fresh, identity-verified snapshot of its own disposable phone. It expects
denial before a grant, only the device kind and power state after an observe
grant, rejection of input, and denial after takeover. It closes the session and
verifies the same phone is still booted before uninstall. An identity mismatch
stops further device operations. The harness never requests a grant for an
existing phone. This check covers the in-process adapter only. It does not
exercise the interactive permission prompt or authorize an external client.

## Recorded application coverage

The [application run on 13 December 2026](https://github.com/MHughesDev/ios/actions/runs/49179391137/job/151288393260) used revision 147e76e on a macOS 26.7.3 arm64 runner with Xcode 26.6 (17F113) and the iOS 26.5 SDK. An iPhone 17 Pro Simulator running iOS 26.2 and another running iOS 26.5 each passed installation, launch, typing, save, termination, relaunch, retrieval, uninstall and disposable device deletion. This was the application baseline before adding the observation check. It supplies no evidence for other apps or physical devices.
