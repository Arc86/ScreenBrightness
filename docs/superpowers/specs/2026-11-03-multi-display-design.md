# Multi-display: built-in screen, per-screen brightness, arrangement and resolution

Date: 2026-11-03
Status: draft, awaiting approval

## Why

Screen Brightness was built for a Mac mini with one external monitor. The owner also uses it on a MacBook. There, plugging in a second or third screen often leaves the arrangement wrong: macOS places a screen on the wrong side, so the mouse leaves the wrong edge and moving between screens gets hard. Fixing it means opening System Settings › Displays, which is several clicks away. Changing resolution has the same problem.

The goal is one menu bar menu that handles everything about the connected screens in as few clicks as possible: brightness on every screen (the MacBook's built-in screen included), the arrangement, and the resolution.

## Goals

1. **Brightness on every screen.** The MacBook's built-in screen and every DDC-capable external monitor each get their own slider.
2. **Arrangement from the menu.** A small map of the connected screens that you drag to rearrange, with one-click buttons for the common fixes.
3. **Resolution from the menu.** For each screen, the same "Larger Text … More Space" steps System Settings offers.
4. **Keys follow the mouse.** Brightness keys and custom shortcuts change the screen the mouse pointer is on.
5. **No regression for the one-monitor case.** A Mac mini with one external monitor gets the same menu it has today.

## Non-goals (for this version)

- **Saved layouts per desk** that apply automatically when a known set of screens connects. The owner wants this later, so build the arrangement code in a way that lets a saved layout be applied with the same calls. Don't build the saving or the auto-apply now.
- Exact pixel resolutions, refresh rates, rotation, color profiles, HDR toggles. "Larger Text ↔ More Space" is enough.
- Mirroring controls. Mirrored screens have to display correctly, but there's no toggle to turn mirroring on or off.
- Letting Shortcuts/Siri actions and the Control Center controls pick a screen. They target the main screen for now.
- Intel Macs. Requirements stay Apple Silicon and macOS 26 or later.

## Anti-goals (would make this a failure even if it works)

- The menu turns slower or more cluttered for the everyday case. Fewer clicks than System Settings is the whole point.
- A resolution change leaves a screen unusable with no way back.
- An arrangement change leaves the mouse unable to reach a screen (gaps, overlaps).
- Writing to the wrong monitor over DDC, or sending a monitor a value it doesn't list. On the MSI MPG321CX, unlisted values hang its DDC controller until it's power-cycled (see README › How it works).
- Fighting macOS over the built-in screen's brightness, so that Control Center and the app disagree or jump back and forth.

## What the owner decided

- **Arrangement style: "mini map plus quick fixes"** (option C of the mockups). The map is draggable and the change applies when you let go. Under the map sit one-click buttons: **Swap left/right**, **Align bottoms**, **Make main…** (the main screen holds the menu bar and Dock).
- **Arrangement is manual for now.** Automatic per-desk layouts come later (see non-goals).
- **Resolution:** the System Settings "Larger Text ↔ More Space" scale only.
- **Brightness: each screen gets its own slider.**
- **Brightness keys** (F1/F2 and the custom global shortcuts): change **the screen the mouse is on**, and the on-screen indicator appears on that screen.
- The owner reviewed and accepted the following list, which Claude proposed:
  - Presets and the schedule set **all screens to the same level** together. A preset's color temperature only goes to monitors that support it.
  - Built-in screen: brightness goes through **the Mac's own brightness control**, so the app and Control Center stay in sync. Contrast, volume, input and color temperature don't apply to it. Extra dimming below 0% still works on it in software.
  - Each external monitor keeps every control it has today (contrast, volume, input switching, color presets), each shown only when that monitor supports it.
  - Dim when idle and turn off on lock cover every screen.
  - Mac mini with one monitor: the menu looks like today. New sections appear only when there's something to show.
  - Volume keys still go to the monitor that's playing the sound, not to the one under the mouse.
  - Shortcuts/Siri actions and Control Center controls act on the main screen for now.
- Arrangement, as played back and not corrected:
  - The section only appears when two or more screens are connected.
  - Dragged screens snap edge to edge the way System Settings does, so there are no gaps or overlaps.
  - Mirrored screens show as one tile.
  - If macOS rejects a change, the map snaps back and the menu says why.
  - Screens are labeled with the names macOS reports.
- Resolution, as played back and not corrected: clicking a step applies it immediately. A confirmation asks "Keep this resolution?" and reverts after 15 seconds if nobody answers.
- **Resolution shows even with a single screen** (a MacBook on its own, or the Mac mini with one monitor). This is the one intended change to the single-screen menu. Goal 5 still holds for everything else.
- **Auto-brightness on the built-in screen:** while macOS's "Automatically adjust brightness" is on, the built-in screen is **left out of presets, the schedule and dim when idle**. The user can still move its slider and use its keys. When auto-brightness is off, the built-in screen takes part like any other screen.
- **Test hardware:** a MacBook plus **one external monitor at a time** (MSI MPG321CX or a Dell). There's no way to test two external monitors at once.

## Current state of the code (what has to change)

The app assumes exactly one external display end to end:

- `ExternalDisplay.current()` returns the first display found in the IORegistry.
- `DDCService.init?()` opens the first `DCPAVServiceProxy` whose `Location` is `External`.
- `BrightnessController` holds a single `display`, `level`, `capabilities`, `contrast`, `colorPreset`, `volume`, and so on, plus one `DDCLink`, one `SoftwareDimmer` and one `LevelHUD`.
- `BrightnessMenu` renders one header and one slider.
- Saved per-monitor data (capabilities string, color preset mapping) is already keyed by `ExternalDisplay.storageKey` (`vendorID-productID`). The extra-dim level (`extraDimLevel`) isn't per-monitor.

The core change: split per-screen state out of `BrightnessController` into a per-screen model, and have the controller keep a list of screens plus the settings shared across all of them (presets, schedule, idle, lock, hotkeys).

## Shape of the solution (decided parts)

### Screens

- One model object per connected screen, holding what `BrightnessController` holds today for its single monitor: level and target level, hardware readback, capabilities, contrast, color preset, volume and mute, HDR state, "change ignored" notice, extra-dim level and software dimmer.
- Two kinds of screen behind one interface:
  - **Built-in:** brightness through the system's built-in display brightness (the same value Control Center and the keyboard set, through the private DisplayServices brightness functions or an equivalent). The app reads it back on menu open and on change so it stays in sync.
  - **External, DDC:** today's `DDCLink`/`DDCService` path, one link (and one serial queue) per monitor.
- External screens that don't answer DDC (some ports, some monitors) still show in the arrangement and resolution sections, with brightness shown as unavailable for that screen. Today's "monitor isn't responding" notice becomes per screen.
- The screen list rebuilds on `didChangeScreenParametersNotification` and on wake, as `reconnect()` does today.

### Menu layout

From top to bottom:

1. One block per screen: name, brightness slider, and that screen's extra controls (contrast, volume, input, color). The order follows the arrangement, left to right.
2. Presets grid and schedule status, shared across screens (unchanged).
3. **Arrangement** section (two or more screens only): the map and the three quick-fix buttons.
4. Footer (unchanged).

Resolution steps sit inside each screen's block. With a single screen, the menu is today's plus that resolution row.

### Arrangement

- The map draws every online screen at its real relative size and position (`CGDisplayBounds`), scaled to fit the menu width. The main screen is marked.
- Dragging a tile and releasing it applies the new origins with the CoreGraphics display configuration calls (`CGBeginDisplayConfiguration` / `CGConfigureDisplayOrigin` / `CGCompleteDisplayConfiguration`), saved permanently so the layout survives reconnects the same way a System Settings change does.
- Snapping: on release, the tile snaps to the nearest edge of the nearest other screen so every screen touches at least one other screen, and none overlap.
- **Swap left/right:** for two side-by-side screens, swaps them. With three or more screens, it swaps the dragged or selected screen with its neighbor. Builder's choice how to select.
- **Align bottoms:** aligns the bottom edges of screens that sit side by side.
- **Make main…:** picks which screen becomes the main screen (moved to origin 0,0, everything else shifted so the layout looks the same).
- Keep the logic that computes the new origins (snapping, swap, align, make-main) in plain Swift with no system calls, with unit tests, following the existing pattern (`BrightnessLevel`, `DDCProtocol`, `Schedule`). That same logic is what later saved layouts will reuse.

### Resolution

- Per screen, list the scaled modes the way System Settings does: HiDPI modes usable for desktop, same aspect ratio as the native mode, at the current refresh rate, typically 4 to 5 steps from "Larger Text" to "More Space", with the current one marked. Displays that offer no scaled modes (some non-HiDPI monitors) show the plain resolutions at the native aspect ratio instead.
- Clicking a step applies it immediately (`CGConfigureDisplayWithDisplayMode` or the configuration transaction).
- After a change, a small confirmation ("Keep this resolution?" Keep / Revert) appears on the changed screen and reverts automatically after 15 seconds.

### Brightness keys and shortcuts

- F1/F2 (through `SystemInputTap`) and the custom hotkeys change the screen under the mouse pointer. The level indicator (`LevelHUD`) shows on that screen with that screen's name.
- Scrolling on the menu bar icon: the screen under the mouse, too (the menu bar icon sits on whatever screen the pointer is on).
- When the mouse is on a screen whose brightness the app can't control, the key passes through to macOS untouched.

### Presets, schedule, idle, lock

- Applying a preset (menu, Control Center, Shortcuts, schedule) sets every controllable screen to the preset's level with the existing fade, except the built-in screen while auto-brightness is on (see "What the owner decided"). Color temperature only goes to monitors that list it.
- A manual change on any screen pauses the schedule (today's behavior), so the schedule doesn't overwrite it.
- Dim when idle fades every screen to 0% and restores each to its own previous level.
- Turn off on lock is unchanged (`pmset displaysleepnow` already sleeps all displays).

### Shortcuts, Siri, Control Center

- Existing actions and controls act on the main screen. "Apply preset" applies to all screens, consistent with the menu.
- Shared data (presets, commands through `SharedStore`) doesn't change format.

## Constraints

- Swift 6, macOS 26+, Apple Silicon, XcodeGen project (`project.yml`). No new third-party dependencies.
- The app is ad hoc signed or Developer ID signed and notarized, not sandboxed. Private APIs are already in use (`IOAVService`); using DisplayServices for the built-in screen fits that pattern.
- DDC safety rules stay as they are: one serial queue per monitor, write bursts coalesced, and only values a monitor lists in its capabilities.
- Existing per-monitor cache keys (`capabilities.<vendor>-<product>`) keep working, so a user's cached capabilities and color preset mapping survive the update.
- Existing user settings (presets, schedule, hotkeys, idle, lock, dimming method) carry over without the user having to redo them.

## Claude's calls (settled during review, owner to check)

- **Menu layout:** with one screen, the menu is today's plus a resolution row under the slider. Resolution lives inside each screen's block, not under the arrangement map.
- **Ambiguous DDC mapping means unavailable.** Two external monitors can't be tested, so the mapping code must refuse to guess. If a DDC service can't be matched to exactly one display, brightness for the screens involved shows as unavailable, and nothing gets written. The plan ends with a short checklist the owner runs if they ever connect two external monitors.
- **Mirrored screens** get one brightness block per physical monitor (brightness is per panel), but one tile on the map.
- **"Main screen"** for Shortcuts and Control Center means the screen with the menu bar (`CGMainDisplayID`). Since presets apply to all screens anyway, this only matters for step up/down.
- **Make main while the menu is open:** the menu closes after the change, because the menu bar moves to another screen.
- **Snapping:** after dragging a screen out of a row, the snapping logic re-packs the layout so every screen still touches another one. No gaps are left behind.
- **Extra-dim level** is saved per screen. The existing global `extraDimLevel` value moves over to the first external monitor found, once.
- **Auto-brightness detection:** read the system's auto-brightness setting when deciding whether presets, the schedule and idle dimming include the built-in screen. If it can't be read reliably, treat it as on (built-in excluded), which is the safe side.

## Left to the builder

- **Mapping each `DCPAVServiceProxy` to its `CGDirectDisplayID` and screen.** This is the key technical risk: the current code just grabs the first external service. MonitorControl and Lunar solve it by matching IORegistry entries (EDID/product attributes, IORegistry location or transport path). Pick a reliable approach. It can only be tested with one external monitor at a time, so follow "ambiguous means unavailable" above.
- The per-screen storage key when two monitors share vendor and product IDs (add the serial number if available).
- How much per-screen detail to collapse so a three-screen menu stays shorter than the screen it's on.
- How "Swap left/right" picks screens when there are three or more.
- Whether the built-in screen's F1/F2 handling goes through the app (so extra dimming below 0% is reachable from the keys) or passes through to macOS when the level is above 0%. Either is fine as long as the app and Control Center stay in sync.
- Settings window changes, if any (for example, a per-screen "include in presets and schedule" toggle is not required now).
- Test strategy beyond the pure arrangement and mode-selection logic, which must have unit tests.
- Updating the README to describe the new features.
