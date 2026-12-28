"""Exercise release policy and signature checks without private signing material or macOS."""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import apple_distribution as gate


class DistributionTests(unittest.TestCase):
    def credentials(self, *groups):
        return {key: "configured" for group in groups for key in group}

    def test_unsigned_development(self):
        self.assertEqual(gate.distribution_mode({}), "development")
        with self.assertRaises(gate.VerificationError):
            gate.distribution_mode({}, True)

    def test_signing_only(self):
        env = self.credentials(gate.SIGN)
        self.assertEqual(gate.distribution_mode(env), "signed")
        with self.assertRaises(gate.VerificationError):
            gate.distribution_mode(env, True)

    def test_production(self):
        self.assertEqual(gate.distribution_mode(self.credentials(gate.SIGN, gate.NOTARY), True), "notarized")

    def test_partial_and_orphan_notary_credentials(self):
        for env in ({"MACOS_CERTIFICATE": "configured"},
                    {"APPLE_ID": "configured"},
                    self.credentials(gate.NOTARY),
                    {**self.credentials(gate.SIGN), "APPLE_TEAM_ID": "configured"}):
            with self.subTest(env=tuple(env)), self.assertRaises(gate.VerificationError):
                gate.distribution_mode(env)

    def test_signed_dmg_and_app_and_headless(self):
        with tempfile.TemporaryDirectory() as root:
            dmg = Path(root) / "test.dmg"
            app = Path(root) / "iOS Emulator.app"
            binaries = app / "Contents" / "MacOS"
            binaries.mkdir(parents=True)
            headless = binaries / "ios-emulator"
            headless.touch()
            details = "Authority=Developer ID Application: Test (TEAM123)\nTeamIdentifier=TEAM123\n"
            with patch.object(gate, "checked", return_value=details) as call:
                gate.verify_dmg(dmg, app, "notarized", "TEAM123")
                call.assert_any_call("codesign", "--verify", "--strict", str(dmg))
                call.assert_any_call("codesign", "--verify", "--deep", "--strict", str(app))
                call.assert_any_call("codesign", "--verify", "--strict", str(headless))
                call.assert_called_with("xcrun", "stapler", "validate", str(dmg))
            with patch.object(gate, "checked", return_value="Signature=adhoc"), self.assertRaises(gate.VerificationError):
                gate.verify_dmg(dmg, app, "signed")
            with patch.object(gate, "checked", return_value=details), self.assertRaises(gate.VerificationError):
                gate.verify_dmg(dmg, app, "notarized", "WRONG")
            def checked(*args):
                if args[0] == "xcrun":
                    raise gate.VerificationError("missing ticket")
                if args[1] == "--display" and args[-1] == str(headless):
                    return details.replace("TEAM123", "OTHER")
                return details
            with patch.object(gate, "checked", side_effect=checked), self.assertRaises(gate.VerificationError):
                gate.verify_dmg(dmg, app, "signed")
            def missing_ticket(*args):
                if args[0] == "xcrun":
                    raise gate.VerificationError("missing ticket")
                return details
            with patch.object(gate, "checked", side_effect=missing_ticket), self.assertRaises(gate.VerificationError):
                gate.verify_dmg(dmg, app, "notarized", "TEAM123")
            headless.unlink()
            with patch.object(gate, "checked", return_value=details), self.assertRaises(gate.VerificationError):
                gate.verify_dmg(dmg, app, "signed")


if __name__ == "__main__":
    unittest.main()
