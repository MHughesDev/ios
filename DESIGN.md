# Orbit Mobile design specification

## Default surface

Prioritize a one-handed home screen, legible clock, four-column app grid at normal phone widths and a bottom area for frequent actions. Reduce columns at large text sizes. Keep navigation clear of system gestures and keyboard insets. Expand to two panes only when both remain readable.

- **Create** opens a named workspace dialog. Default to the most recent reviewed style. Make the historical style optional. Place version comparison under advanced details. Cancel creates nothing. Switch to the new workspace after a successful save.
- **Resume** restores the last workspace without flashing another user's content. Show actionable empty states, never fake messages, weather, activity or device battery readings.
- **Personalize** offers original wallpapers, light, dark and system colors, icon contrast, motion reduction and a solid surface option. Persist choices per workspace.
- **Recover** keeps failed input visible, describes what was saved and offers retry or export. Avoid technical identifiers unless details are expanded.

## Shared visual rules

Use system fonts, 16px body text, 13px supporting labels and 24–32px titles. Use a 4px spacing scale, 12px controls and 20px panels. Use deep indigo and warm light neutrals with one primary accent. Reserve translucency for navigation and transient surfaces. Keep document backgrounds opaque. Meet WCAG AA contrast, including 4.5:1 for normal text, and maintain visible keyboard focus. Use 44×44 CSS pixel touch targets. Limit motion to 120–220ms and honor reduced motion. Never use color alone to indicate status.

## Interaction acceptance

Provide tappable Home, Back and Recents alternatives to gestures. Test touch, mouse, keyboard and screen readers. Never require a hover interaction. A text field must scroll above the keyboard without losing selection. Dialogs trap focus until dismissed and return it to the invoking control. In automation mode keep Pause and Take over reachable even when a tool is fullscreen.

Include before and after captures using original sample data. Compare the default, a long workspace name, an empty tool and a failed save against [TESTING.md](TESTING.md).

## Current browser layout

The mobile overlay in `client.css` uses shared tokens where available and fallback values with the first overlay pin. A tool occupies the foreground on phones, removing the covered grid from keyboard navigation. At 54rem wide and 35rem high the launcher and tool appear side by side. The launcher remains available when switching tools.

The overlay uses dynamic viewport height and browser-provided safe area and keyboard insets. A short viewport collapses the status bar. Some keyboards overlay the page without reporting an inset or resizing the layout viewport. Test those devices separately before claiming keyboard support.

Run `python -m unittest test_layout` for Chromium touch checks. Set `ORBIT_CAPTURES` to a scratch directory for screenshots. The rotation check preserves note selection at larger root text size and simulates a keyboard by resizing the viewport. Verify actual keyboards, gesture areas, forced colors and screen readers on hardware.

For shared versions with multiple notes, the short-screen editor places search beside the heading and keeps the note controls above the draft. The reserved navigation row supplies its own foreground and background so changing shared button colors cannot hide its labels. The layout suite checks these controls when present in the built workspace.

At large text sizes, container queries allow the workspace picker and navigation labels to use more space. The header drops duplicate branding, and the launcher drops the oversized clock while retaining the time in the status bar when space permits. App rows grow with their labels. The mobile layout tests cover 200% root text at 320×568 with forced colors and keyboard dismissal of a long note.
