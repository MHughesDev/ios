"""Verify the pinned checkout, build, package and exercise the mobile shell."""
import argparse
import shutil
import subprocess
import sys
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread

ROOT = Path(__file__).resolve().parents[2]
REPAIR = "Run git submodule update --init --recursive in a clean Orbit Mobile checkout."


def verify_pin(root):
    if not (root / "mac/orbit/build.py").is_file():
        raise SystemExit(f"Missing Mac dependency. {REPAIR}")
    try:
        def git(*args):
            return subprocess.check_output(["git", *args], cwd=root, text=True).strip()
        expected = git("rev-parse", "HEAD:mac")
        actual = git("-C", "mac", "rev-parse", "HEAD")
        changes = git("-C", "mac", "status", "--porcelain")
    except (OSError, subprocess.CalledProcessError):
        raise SystemExit(f"Cannot verify the checked-out Mac revision. {REPAIR}") from None
    if expected != actual or changes:
        raise SystemExit(f"Mac dependency differs from its reviewed pin. Preserve local work. {REPAIR}")
    print(f"Verified Orbit Mac {actual}")


def check_missing_pin():
    with TemporaryDirectory() as temp:
        root = Path(temp)
        try:
            verify_pin(root)
        except SystemExit as exc:
            if REPAIR not in str(exc):
                raise
        else:
            raise AssertionError("Missing Mac dependency passed preflight")


def check_package():
    output = ROOT / "dist"
    pinned = ROOT / "mac/orbit"
    required = {"app.js", "profiles.js", "index.html", "style.css", "LICENSE"}
    shared = {"app.js", "style.css", "tokens.css", "storage.js", "tools.js",
              "tools.css", "windows.js", "windows.css"}
    client = {"profiles.js", "LICENSE", "NOTICE", "client.js", "client.css"}
    sources = {name: base / name for names, base in ((shared, pinned), (client, ROOT))
               for name in names if (base / name).is_file()}
    allowed = {"index.html"} | sources.keys()
    required |= {"NOTICE", "client.js", "client.css", "tokens.css"} & sources.keys()
    files = {item.name for item in output.iterdir()}
    if not required <= files <= allowed:
        raise AssertionError(f"Unexpected package. Missing {required - files}, extra {files - allowed}")
    for name in files:
        asset = output / name
        if asset.is_symlink() or not asset.is_file():
            raise AssertionError(f"Invalid asset: {name}")
        if name in sources and asset.read_bytes() != sources[name].read_bytes():
            raise AssertionError(f"Stale package input: {name}")


def exercise(page):
    from playwright.sync_api import expect

    page.set_default_timeout(5000)
    def button(name):
        return page.get_by_role("button", name=name, exact=True)

    def wait_for_storage():
        if (ROOT / "dist/storage.js").exists():
            page.wait_for_selector('body[data-storage="saved"]')

    wait_for_storage()
    # Keyboard-only access to the first workspace dialog, including focus return.
    page.keyboard.press("Tab")
    expect(page.get_by_role("combobox", name="Workspace", exact=True)).to_be_focused()
    page.keyboard.press("Tab")
    expect(button("New workspace")).to_be_focused()
    page.keyboard.press("Enter")
    expect(page.get_by_role("dialog")).to_be_visible()
    page.keyboard.press("Escape")
    expect(button("New workspace")).to_be_focused()

    note = page.get_by_role("textbox", name="Note", exact=True)
    for version in (17, 18):
        button("New workspace").tap()
        page.locator("#profile").select_option(f"mobile-{version}-r1")
        page.locator("#title").fill(f"Phone {version}")
        button("Create").tap()
        button("Notes").tap()
        expect(note).to_be_focused()
        expect(note).to_have_value("")
        note.fill(f"Saved on {version} 🌙")
        button("Close").tap()

    for version in (17, 18):
        page.locator("#environment").select_option(label=f"Phone {version}")
        wait_for_storage()
        page.reload()
        wait_for_storage()
        button("Notes").tap()
        expect(note).to_have_value(f"Saved on {version} 🌙")
        page.keyboard.press("Escape")
        expect(note).to_have_count(0)


def browser_check():
    from playwright.sync_api import sync_playwright

    handler = partial(SimpleHTTPRequestHandler, directory=str(ROOT / "dist"))
    with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server, sync_playwright() as pw:
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            browser = pw.chromium.launch(executable_path=shutil.which("chromium") or shutil.which("google-chrome"))
            page = browser.new_page(viewport={"width": 390, "height": 844}, has_touch=True)
            errors = []
            page.on("pageerror", lambda error: errors.append(str(error)))
            page.goto(f"http://127.0.0.1:{server.server_port}/")
            exercise(page)
            if errors:
                raise AssertionError(errors)
            browser.close()
        finally:
            server.shutdown()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pin-only", action="store_true")
    args = parser.parse_args()
    check_missing_pin()
    verify_pin(ROOT)
    if not args.pin_only:
        output = ROOT / "dist"
        if output.is_symlink() or (output.exists() and any(p.is_symlink() for p in output.iterdir())):
            raise SystemExit("Unexpected links in dist. Inspect the output and use a fresh checkout.")
        subprocess.run([sys.executable, "mac/orbit/build.py"], cwd=ROOT, check=True)
        for name in ("LICENSE", "NOTICE"):
            if (ROOT / name).is_file():
                shutil.copyfile(ROOT / name, ROOT / "dist" / name)
        check_package()
        browser_check()
