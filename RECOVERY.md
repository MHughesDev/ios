# Web shell pin recovery

This page covers the browser workspace only. Simulator recovery, reattachment and cleanup checks moved to DeviceLab, which owns devices and their lifecycle ([ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md)).

## Verify a reviewed Mac pin

Record the previous known-good **mobile** commit before updating the dependency. Run the [browser checks](TESTING.md) from a clean checkout of the candidate. Record `git rev-parse HEAD` and `git rev-parse HEAD:mac`.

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

Record the mobile and Mac commits and the rollback build result. Mark missing evidence as blocked. Omit names, paths and raw logs.
