"""Playwright checks for the built, mobile-only client overlay."""
import shutil
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread

from playwright.sync_api import sync_playwright, expect


def exercise(page, touch):
    page.set_default_timeout(3000)
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.goto(f"http://127.0.0.1:{server.server_port}/")

    def activate(label, surface=page):
        button = surface.get_by_role("button", name=label, exact=True)
        if touch:
            button.tap()
        else:
            button.focus()
            button.press("Enter")

    nav = page.get_by_role("navigation", name="Workspace navigation")
    expect(nav.get_by_role("button")).to_have_text(["Back", "Home", "Recents"])
    expect(nav.get_by_role("button", name="Back")).to_be_disabled()
    activate("Recents")
    dialog = page.get_by_role("dialog", name="Recent tools")
    expect(dialog).to_contain_text("Open a tool")
    activate("Close")
    activate("Notes")
    note = page.get_by_label("Note", exact=True)
    draft = "Practice piano\n" * 120
    note.fill(draft)
    note.evaluate("el => el.setSelectionRange(2, 6)")
    assert page.locator(".apps").evaluate("grid => grid.inert") == touch
    if touch:
        page.set_viewport_size({"width": 1024, "height": 768})
        expect(page.locator(".apps")).to_have_js_property("inert", False)
        page.set_viewport_size({"width": 390, "height": 844})
        expect(page.locator(".apps")).to_have_js_property("inert", True)
    # Wait for selection and viewport layout before scrolling the editor.
    note.evaluate("""el => new Promise(done => requestAnimationFrame(() => {
        el.scrollTop = 210;
        requestAnimationFrame(() => done());
    }))""")
    expect(note).to_have_js_property("scrollTop", 210)
    activate("Home")
    expect(page.get_by_role("button", name="Notes")).to_be_focused()
    activate("Tasks")
    task = page.get_by_label("New task")
    task.fill("Schedule a lesson")
    activate("Recents")
    expect(dialog).to_be_visible()
    expect(dialog.get_by_role("button")).to_have_text(["Tasks", "Notes", "Close"])
    expect(dialog.get_by_role("button", name="Tasks")).to_be_focused()
    page.keyboard.press("Tab")
    expect(dialog.get_by_role("button", name="Notes")).to_be_focused()
    activate("Notes", dialog)
    expect(note).to_have_value(draft)
    expect(note).to_have_js_property("scrollTop", 210)
    assert note.evaluate("el => [el.selectionStart, el.selectionEnd]") == [2, 6]
    activate("Recents")
    page.keyboard.press("Escape")
    expect(dialog).to_be_hidden()
    expect(page.get_by_role("button", name="Recents")).to_be_focused()
    expect(note).to_be_visible()
    activate("Back")
    expect(page.get_by_role("button", name="Notes")).to_be_focused()
    if touch:
        def swipe(dx, dy):
            start = {"pointerType": "touch", "pointerId": 1, "isPrimary": True,
                     "clientX": 200, "clientY": 700}
            nav.dispatch_event("pointerdown", start)
            nav.dispatch_event("pointerup", {**start, "clientX": 200 + dx, "clientY": 700 + dy})

        activate("Notes")
        swipe(1, -8)
        expect(note).to_be_visible()
        swipe(3, -91)
        expect(note).to_be_hidden()
        swipe(-104, -2)
        expect(dialog).to_be_visible()
        activate("Close", dialog)
    activate("Tasks")
    expect(task).to_have_value("Schedule a lesson")
    activate("Add")
    expect(task).to_have_value("")
    activate("New workspace")
    activate("Create")
    activate("Recents")
    expect(dialog).to_contain_text("Open a tool")
    activate("Close")
    activate("Notes")
    expect(note).to_have_value("")
    page.select_option("#environment", "0")
    activate("Recents")
    expect(dialog.get_by_role("button")).to_have_text(["Tasks", "Notes", "Close"])
    activate("Notes", dialog)
    expect(note).to_have_value(draft)
    activate("Versions")
    original = page.input_value("#compare-target")
    page.fill("#compare-target", "17.5")
    page.fill("#min", "17.5.1")
    expect(page.locator("#check")).to_contain_text("Below")
    activate("Done")
    activate("Versions")
    expect(page.locator("#compare-target")).to_have_value(original)
    activate("Done")
    assert not errors, errors


with sync_playwright() as pw:
    browser = pw.chromium.launch(executable_path=shutil.which("chromium") or shutil.which("google-chrome"))
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(SimpleHTTPRequestHandler, directory="dist"))
    Thread(target=server.serve_forever, daemon=True).start()
    try:
        for touch, width, height in [(True, 390, 844), (False, 1280, 720)]:
            page = browser.new_page(viewport={"width": width, "height": height}, has_touch=touch)
            exercise(page, touch)
            page.close()
    finally:
        browser.close()
        server.shutdown()
