# Apple distribution acceptance

The iOS Emulator DMG has three validation modes: ad-hoc development, Developer ID signed,
and Developer ID signed plus notarized. These do not prove a live simulator or an installed
UI runner starts; keep the real-simulator tests separate.

Configure Actions secrets in the iOS repository, never in code:

- `MACOS_CERTIFICATE`, `MACOS_CERTIFICATE_PASSWORD`: password-protected PKCS#12
  with a Developer ID Application identity and private key.
- `MACOS_SIGN_IDENTITY`: the Developer ID Application identity.
- `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_PASSWORD`: notarization account,
  team and app-specific password.

Run the Release workflow with **Require Developer ID signing and notarization** selected.
A manual run produces an artifact; it publishes nothing. Missing or partial credentials fail
before packaging. The mounted app, headless binary and DMG must be Developer ID signed by
the expected team, and a notarized DMG must also have a valid stapled ticket.

After a successful rehearsal, set the repository Actions variable
`REQUIRE_APPLE_NOTARIZATION=true` to enforce the same requirements on future tag releases.
Ordinary pull requests continue building ad-hoc artifacts without secrets. Release notes
distinguish the verified distribution modes.

To recheck a notarized DMG on a Mac using the matching source version:

```sh
export APPLE_DISTRIBUTION_MODE=notarized
export APPLE_TEAM_ID=YOUR_TEAM_ID
scripts/verify-dmg.sh "dist/iOS-Emulator-$(scripts/check-version.sh).dmg" --runner-version "$(cat runner/VERSION)"
```

Compare the downloaded
SHA-256 checksums. Boot a real simulator and verify actual input and DeviceLab's guest
bridge before publishing a production release.
