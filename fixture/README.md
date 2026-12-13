# OrbitProbe

OrbitProbe is a small, original UIKit application and XCUITest built for iPhone Simulator only. It has one text field and a Save button. Its only persisted data is a string in the app's UserDefaults. The browser package contains none of these files.

## Reading the matrix

See [Owned Simulator fixture](https://github.com/MHughesDev/ios/actions/workflows/fixture.yml) and select a commit. Its job summary records the date, revision, runner, Xcode and SDK versions, iOS runtime, model and outcome. Use that exact run link when citing a result. A verified row with successful cleanup means the simulator installed and launched this app, entered “orbit”, saved it, terminated and relaunched the app, read “orbit” again, uninstalled the app and deleted the disposable device. A failed stage, missing row or unavailable runtime supplies no passing evidence. A single runtime supplies no cross-version evidence. Physical devices and other apps remain untested.

The job runs when the fixture or its workflow changes. It selects the oldest and newest available iOS runtimes with iPhone models that meet the fixture’s iOS 16 deployment floor. It never downloads a runtime. Each test uses a fresh simulator with a unique name and verifies identity against the created device before cleanup. A mismatch stops cleanup. Hosted runner disposal is the fallback for interrupted runs. The job discards raw build logs, test results and simulator identities. No distribution certificate, development team or provisioning profile is required.

Run the Python selection and ownership checks locally with `python3 -m unittest test_fixture` after initializing the shared submodule. Native testing runs only in GitHub-hosted macOS CI. Revert the fixture PR to remove this gate without changing the browser or launcher.
