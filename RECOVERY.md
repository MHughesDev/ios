# Simulator recovery checks

Run `python -m unittest -v test_simulator_recovery` from a checkout with the pinned Mac submodule initialized. The fixtures simulate two identical phone names. They check reattachment without duplicate boot, timeout after boot acknowledgement, a changed runtime before cleanup and failed frame capture. No Xcode process runs. The capture test uses a POSIX file lock and skips Windows.

## Verify a reviewed Mac pin

Use a disposable Mac with full Xcode. Record the previous known-good **mobile** commit before updating the dependency. Run the [browser checks](TESTING.md) from a clean checkout of the candidate. Verify the native CI job booted, captured a frame and shut down on the candidate. Then check reconnect locally.

1. Record `git rev-parse HEAD`, `git rev-parse HEAD:mac` and `xcodebuild -version`. Run `python3 readiness.py`. Keep the output of `python3 simulator.py list` private.
2. Identify one already running device and one shutdown test phone. Leave the running device untouched. Copy the test phone's exact UDID into the local shell variable `TARGET`. If either state is unavailable, mark that check blocked.
3. Run `python3 simulator.py open "$TARGET"`. Confirm the exact phone booted. Open Settings on it, close the launcher if needed, and repeat the same command from a fresh process. Verify the same screen is still open and the other device remains running.
4. Only if this test started the phone, run `python3 simulator.py stop "$TARGET"`. Check the inventory again. The test phone should be shut down and the other device still running. If identity or ownership is uncertain, inspect the device in Xcode before taking further action.

## Rehearse rollback

Use a separate worktree with a new path. Set `PREVIOUS` to the recorded known-good mobile commit and `ROLLBACK` to the new directory.

```sh
git worktree add --detach "$ROLLBACK" "$PREVIOUS"
cd "$ROLLBACK"
git submodule update --init
git rev-parse HEAD:mac
git -C mac rev-parse HEAD
python mac/orbit/build.py
python smoke.py
```

The two Mac commits must match. For a production rollback submit a reviewed pin-only revert PR, rerun the checks and follow the release process.

Record mobile and Mac commits, Xcode version and build, device model code, runtime version, native CI link, reconnect result, existing-device state before and after, cleanup result and rollback build result. Mark missing evidence as blocked. Omit names, paths, UDIDs, frames and raw logs. See [lifecycle rules](SIMULATOR.md).
