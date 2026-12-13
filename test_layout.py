"""Mobile overlay checks using the pinned shared builder on ephemeral loopback."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread
import unittest

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent


class LayoutTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        for name in ("profiles.js", "client.css", "client.js"):
            if (ROOT / name).exists():
                shutil.copy(ROOT / name, root)
        subprocess.run([sys.executable, ROOT / "mac/orbit/build.py"], cwd=root, check=True)
        server = ThreadingHTTPServer(("127.0.0.1", 0),
                                     partial(SimpleHTTPRequestHandler, directory=root / "dist"))
        Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        pw = sync_playwright().start()
        self.addCleanup(pw.stop)
        browser = pw.chromium.launch(executable_path=shutil.which("chromium") or shutil.which("google-chrome"))
        self.addCleanup(browser.close)
        self.page = browser.new_page(has_touch=True, is_mobile=True, reduced_motion="reduce")
        self.page.set_default_timeout(3000)
        self.page.goto(f"http://127.0.0.1:{server.server_port}/")

    def button(self, name):
        return self.page.get_by_role("button", name=name, exact=True)

    def reachable(self, control):
        self.assertTrue(control.evaluate("""el => {
            const r = el.getBoundingClientRect()
            return r.top >= 0 && r.left >= 0 && r.right <= innerWidth && r.bottom <= innerHeight &&
                r.width >= 44 && r.height >= 44 &&
                el.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2))
        }"""), control)

    def capture(self, name):
        if folder := os.getenv("ORBIT_CAPTURES"):
            self.page.screenshot(path=Path(folder) / f"mobile-{name}.png")

    def test_phone_and_tablet(self):
        page = self.page
        for width, height in ((320, 568), (390, 844), (844, 390), (1024, 768)):
            with self.subTest(width=width):
                page.set_viewport_size(dict(width=width, height=height))
                self.assertTrue(page.evaluate("""document.documentElement.scrollWidth <= innerWidth &&
                    document.documentElement.scrollHeight <= innerHeight"""))
                for name in ("Tasks", "Notes", "Timer", "Settings", "About", "Home", "New workspace"):
                    self.reachable(self.button(name))
                for button in page.locator(".orbit-nav button").all():
                    self.reachable(button)
                    self.assertTrue(button.evaluate("""button => {
                        const nav = getComputedStyle(button.parentElement)
                        const style = getComputedStyle(button)
                        return style.color === nav.color && style.backgroundColor === nav.backgroundColor &&
                            style.color !== style.backgroundColor
                    }"""))
                self.capture(f"{width}-home")
                self.button("Tasks").tap()
                self.reachable(self.button("Add"))
                self.reachable(self.button("Close"))
                self.reachable(self.button("Home"))
                self.capture(f"{width}-tasks")
                if width == 1024:
                    self.reachable(self.button("Notes"))
                else:
                    self.assertFalse(page.locator(".apps").is_visible())
                self.button("Close").tap()

    def test_rotation_and_resized_keyboard(self):
        page = self.page
        page.set_viewport_size(dict(width=390, height=820))
        page.add_style_tag(content=":root { font-size: 125% }")
        self.button("Notes").tap()
        note = page.locator("textarea").first
        note.fill("A quiet afternoon")
        note.evaluate("el => el.setSelectionRange(2, 7)")
        for width, height in ((390, 820), (844, 390), (390, 320), (320, 320), (320, 568), (390, 820)):
            with self.subTest(width=width, height=height):
                page.set_viewport_size(dict(width=width, height=height))
                self.assertEqual(note.input_value(), "A quiet afternoon")
                self.assertEqual(note.evaluate("el => [el.selectionStart, el.selectionEnd]"), [2, 7])
                self.reachable(note)
                # The M2 pin adds search, active-note selection, creation and title fields.
                for control in page.locator(".orbit-tool input, .orbit-tool select, .orbit-tool .action").all():
                    self.reachable(control)
                self.assertTrue(page.locator(".panel").evaluate(
                    "panel => panel.scrollWidth <= panel.clientWidth && panel.scrollHeight <= panel.clientHeight"))
                self.reachable(self.button("Save a copy"))
                self.reachable(self.button("Close"))
                self.reachable(self.button("Home"))
                self.capture(f"{width}x{height}-draft")

    def test_enlarged_text_navigation_and_long_note(self):
        page = self.page
        page.set_viewport_size(dict(width=320, height=568))
        page.emulate_media(forced_colors="active")
        page.add_style_tag(content=":root { font-size: 200% }")
        self.reachable(page.locator("#environment"))
        for control in page.locator("#info, .orbit-nav button, .apps button").all():
            self.reachable(control)
            self.assertTrue(control.evaluate("""el =>
                el.scrollWidth <= el.clientWidth && el.scrollHeight <= el.clientHeight"""),
                control.inner_text())
        self.capture("320-forced-large")
        draft = "Tea and a walk · 東京\n" * 450
        notes = self.button("Notes")
        notes.press("Enter")
        editor = page.get_by_role("textbox", name="Note", exact=True)
        editor.fill(draft)
        page.keyboard.press("Escape")
        self.assertTrue(notes.evaluate("el => el === document.activeElement"))
        page.keyboard.press("Tab")
        self.assertTrue(self.button("Timer").evaluate("el => el === document.activeElement"))
        notes.press("Enter")
        self.assertEqual(editor.input_value(), draft)
        self.button("Close").press("Enter")
        self.assertTrue(notes.evaluate("el => el === document.activeElement"))
