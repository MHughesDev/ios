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
        phone = dict(type="com.apple.CoreSimulator.SimDeviceType.iPhone-15",
                     developer="/private", runtime="iOS-18", version="18.1")
        devices = [dict(phone, state="Booted", id="user"),
                   dict(phone, state="Shutdown", id="disposable")]
        with mock.patch.object(ci, "devices", return_value=devices), \
                mock.patch.object(ci, "session") as session, \
                mock.patch.object(ci, "capture", side_effect=ValueError("private path")), \
                redirect_stdout(io.StringIO()) as output:
            live = session.return_value.__enter__.return_value
            with self.assertRaisesRegex(SystemExit, "during screen capture"):
                ci.check()
            session.assert_called_once_with(devices[1])
            live.boot.assert_called_once_with(show=False)
            live.shutdown.assert_called_once_with()
            self.assertNotIn("disposable", output.getvalue())
