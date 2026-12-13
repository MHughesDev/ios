import io
from contextlib import redirect_stdout
from unittest import TestCase, mock
import ci_simulator as ci


class CheckTests(TestCase):
    def test_redacted_failure(self):
        with mock.patch.object(ci, "devices", side_effect=ValueError("private name")):
            with self.assertRaises(SystemExit) as outcome:
                ci.check()
            self.assertEqual(str(outcome.exception), "::error::Simulator check failed during discovery")

    def test_only_shutdown_phone_is_owned_and_cleaned_up(self):
        devices = [dict(type="iPhone", state="Booted", id="user"),
                   dict(type="iPhone", state="Shutdown", id="disposable")]
        with mock.patch.object(ci, "devices", return_value=devices), \
                mock.patch.object(ci, "boot") as boot, \
                mock.patch.object(ci, "capture", side_effect=ValueError("private path")), \
                mock.patch.object(ci.host, "run") as run, redirect_stdout(io.StringIO()) as output:
            with self.assertRaisesRegex(SystemExit, "during screen capture"):
                ci.check()
            boot.assert_called_once_with(devices[1], show=False)
            self.assertEqual(run.call_args.args[-2:], ("shutdown", "disposable"))
            self.assertNotIn("disposable", output.getvalue())
