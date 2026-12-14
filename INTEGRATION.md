# Orbit Mobile integration contract

## Supported today

The public dependency direction is [ios](https://github.com/MHughesDev/ios) → [mac](https://github.com/MHughesDev/mac). Mobile pins a reviewed Mac commit in the `mac` gitlink. Mac never requires an iOS checkout to build. Both clients run their build from their own repository root. The browser package contains the generated HTML, reviewed shared and client assets, license and notices. The [package check](tests/mobile/check.py) compares the build to its source files and rejects unexpected entries. Python test helpers stay outside the distributed site.

The client supplies a nonempty profiles array for one family and version comparison helpers. Each profile includes a stable id, family, integer major version, name and features text. Current clients initialize new users from the last listed profile. Keep historical IDs and explicitly test ordering.

## Change sequence

1. Propose shared changes in Mac first. Write contract fixtures for both families. Keep the current mobile checkout working while the new API is optional.
2. Merge the Mac PR after checks. Record its exact main SHA and release notes. The mobile lead reviews the range from the current gitlink.
3. In the mobile repo use `git -C mac fetch origin main`, check out the reviewed SHA detached inside mac, then stage only the gitlink for a pin PR. Verify from a fresh recursive checkout. Never track a moving branch or commit local changes inside the submodule.
4. Merge dependent mobile features only after their required pin lands. To roll back, revert dependent changes before reverting the pin. Test profile recovery at each boundary.

## Shared browser overlay v1

Mac’s builder accepts optional client.js and client.css from the client root. Load shared styles first, client styles second, then the profile catalog, shell and client script. Expose a versioned `Orbit.mountClient` registration point with read-only workspace snapshots, change subscription with cleanup and explicit commands for opening tools, returning home and switching workspaces. Route writes through the store. Keep these trusted, reviewed modules in the build. Do not execute downloaded extensions. Missing optional modules use the baseline UI. Reject unsupported contract majors before loading client state.

## Automation and native devices

The proposed M3 automation contract and the native Simulator adapter moved to [DeviceLab](https://github.com/MHughesDev/device_lab) under [ADR-0029](https://github.com/MHughesDev/device_lab/blob/master/docs/adr/0029-apple-guest-layers-and-repo-boundaries.md). DeviceLab owns devices, agent access and the guest protocol (`docs/api/guest-protocol.md` in DeviceLab). This repository consumes no host interfaces from the mac submodule.

CI adds LICENSE and any NOTICE to each distributed static bundle. Preserve these files when repackaging.
