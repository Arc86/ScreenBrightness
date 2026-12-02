# Multi-display Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make Screen Brightness control every connected screen (MacBook built-in included) with its own slider, and add drag-to-arrange and "Larger Text ↔ More Space" resolution controls to the menu.

**Architecture:** Per-screen state moves out of `BrightnessController` into a new `ScreenController` (one per online display), backed by either DDC (one `DDCLink` per monitor, matched to its display by a pure matcher that refuses to guess) or the built-in DisplayServices brightness. `BrightnessController` keeps the shared settings (presets, schedule, idle, lock, hotkeys) and routes keys to the screen under the mouse. Arrangement and resolution are thin CoreGraphics wrappers around pure, unit-tested layout and mode-selection logic.

**Tech Stack:** Swift 6, SwiftUI + AppKit, CoreGraphics display configuration, IOKit, private `IOAVService` and `DisplayServices`, Swift Testing, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-11-03-multi-display-design.md`

## Global Constraints

- Swift 6, macOS 26+, Apple Silicon only, XcodeGen project (`project.yml`). No new third-party dependencies.
- Work on a branch `multi-display`, not `main`.
- DDC safety: one serial queue per monitor, write bursts coalesced, only values a monitor lists in its capabilities.
- **Ambiguous DDC mapping means unavailable:** if a DDC service can't be matched to exactly one display, nothing is written and that screen's brightness shows as unavailable.
- Existing cache keys `capabilities.<vendor>-<product>` keep working. Existing settings (presets, schedule, hotkeys, idle, lock, dimming method) carry over untouched.
- With one screen, the menu is today's menu plus a resolution row. Nothing else changes.
- Built-in screen: left out of presets, schedule and dim-when-idle while auto-brightness is on, or when its state can't be read.
- Pure logic files contain no system calls and are added to the `ScreenBrightnessTests` target's `sources` in `project.yml`, like `BrightnessLevel.swift`.
- Test command: `xcodegen generate && xcodebuild test -scheme ScreenBrightness -destination 'platform=macOS,arch=arm64' -quiet`
- Build command: `xcodegen generate && xcodebuild -scheme ScreenBrightness -configuration Debug -destination 'platform=macOS,arch=arm64' -quiet build`
- Test hardware: a MacBook plus one external monitor at a time (MSI MPG321CX or a Dell).

## Review Focus

1. **A display unplugged mid-fade or while the menu is open.** Expect: its `ScreenController` is dropped, no further writes go to it, no crash. → Task 5: `ScreenRosterTests.unpluggedScreenIsRemoved`.
2. **Two monitors with the same model and no serial number.** Expect: neither gets written to; both show brightness unavailable. → Task 3: `DDCServiceMatcherTests.identicalMonitorsWithoutSerialAreUnmatched`.
3. **A drag that drops one screen on top of another, or leaves a gap.** Expect: the result has no overlaps and every screen touches another. → Task 1: `ArrangementLayoutTests.overlappingDropIsResolved`, `.gapIsClosed`.
4. **A non-HiDPI monitor (1080p/1440p Dell) with no scaled modes.** Expect: resolution row shows plain resolutions at the native aspect ratio, never empty when more than one choice exists. → Task 2: `DisplayModeSelectionTests.nonHiDPIFallsBackToPlainModes`.
5. **Ignoring the "Keep this resolution?" prompt, or unplugging that screen during the countdown.** Expect: reverts after 15 s; if the screen is gone, the prompt closes silently. → Task 8: `ResolutionConfirmationTests` plus manual check.

---

### Task 1: Arrangement layout logic (pure)

**Files:**
- Create: `ScreenBrightness/ArrangementLayout.swift`
- Create: `Tests/ArrangementLayoutTests.swift`
- Modify: `project.yml` (add `ScreenBrightness/ArrangementLayout.swift` to `ScreenBrightnessTests.sources`)

**Interfaces:**
- Produces:
  - `struct ScreenFrame: Equatable, Sendable { var id: UInt32; var frame: CGRect }`. Global CoreGraphics coordinates: y grows downward, the main screen's origin is (0, 0).
  - `enum ArrangementLayout` with:
    - `static func snapped(moving id: UInt32, to proposedOrigin: CGPoint, in screens: [ScreenFrame]) -> [ScreenFrame]`
    - `static func swapped(_ a: UInt32, _ b: UInt32, in screens: [ScreenFrame]) -> [ScreenFrame]`
    - `static func neighbor(of id: UInt32, in screens: [ScreenFrame]) -> UInt32?` returns the right-hand neighbor in the same row, or the left-hand one if `id` is rightmost.
    - `static func bottomsAligned(_ screens: [ScreenFrame]) -> [ScreenFrame]`
    - `static func withMain(_ id: UInt32, in screens: [ScreenFrame]) -> [ScreenFrame]`
    - `static func isValid(_ screens: [ScreenFrame]) -> Bool` means no overlaps and every screen shares an edge segment of at least 1 pt with the main screen's connected group.
  - Every function's output keeps the main screen (the one at origin (0,0) in the input, or `id` for `withMain`) at (0,0).

- [ ] **Step 1: Write the failing tests** in `Tests/ArrangementLayoutTests.swift`, using `macBook = ScreenFrame(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982))` (main) and `dell = ScreenFrame(id: 2, frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440))`:
  - `dropLeftOfMainSnapsToLeftEdge`: `snapped(moving: 2, to: CGPoint(x: -2400, y: 100), in: [macBook, dell])` puts Dell at `x == -2560`, `y == 100`, MacBook still at (0,0), and `isValid` holds.
  - `overlappingDropIsResolved`: moving Dell to (200, 50) yields a valid layout with Dell touching the MacBook's nearest edge (right edge, `x == 1512`).
  - `gapIsClosed`: moving Dell to (3000, 0) yields `x == 1512`.
  - `positionIsClampedToKeepEdgesTouching`: moving Dell to (1512, 5000) puts Dell below the MacBook at `y == 982`, `x == 1511` (edges overlap by 1 pt), and the result is valid.
  - `swapPutsDellOnTheLeft`: `swapped(1, 2, in:)` gives Dell `minX == -2560`, `minY == 0`, MacBook at (0,0).
  - `threeScreensRepackAfterDraggingOutTheMiddle`: MacBook(0,0), Dell at x 1512, a third `msi = ScreenFrame(id: 3, frame: CGRect(x: 4072, y: 0, width: 3840, height: 2160))`. Moving Dell to the left of the MacBook leaves MSI touching the MacBook (`msi.minX == 1512`), and the result is valid.
  - `bottomsAlign`: Dell at (1512, -300) gets `maxY == 982` after `bottomsAligned`.
  - `makeMainShiftsEverything`: `withMain(2, in: [macBook, dell])` puts Dell at (0,0) and MacBook at (-1512, 0).
  - `neighborPicksRightThenLeft`: in the three-screen row, `neighbor(of: 1)` is 2, and `neighbor(of: 3)` is 2.

- [ ] **Step 2: Run tests, expect compile failure** (`ArrangementLayout` undefined).

- [ ] **Step 3: Implement `ArrangementLayout.swift`.** Snapping algorithm (not determined by the tests alone):

```
snapped(moving, proposed):
  others = screens without moving
  for each other o, pick ONE side from the direction of the proposed centre relative to o's centre:
      dx = (proposedCentre.x - o.midX) / ((w + o.width) / 2)
      dy = (proposedCentre.y - o.midY) / ((h + o.height) / 2)
      |dx| >= |dy| → right if dx > 0 else left; otherwise below if dy > 0 else above
      left:   x = o.minX - w, y = clamp(proposed.y, o.minY - h + 1, o.maxY - 1)
      right:  x = o.maxX,     y = same clamp
      above:  y = o.minY - h, x = clamp(proposed.x, o.minX - w + 1, o.maxX - 1)
      below:  y = o.maxY,     x = same clamp
  keep candidates that overlap no other screen; pick the nearest to proposed (Euclidean)
  (if none survive, try the other three sides of each screen the same way)
  then repack: while some screen is not connected to main's group,
      snap it (same candidate rule, from its current origin) to the nearest screen in the group
  translate everything so main is at (0,0)
```

  `swapped`: exchange the two screens' order in their row (sorted by `minX`), keep each screen's `minY`, and lay the row out edge to edge from the row's original leftmost `minX`. Then translate so main is at (0,0). `bottomsAligned`: every screen whose x-range overlaps no other screen's x-range (that is, not stacked) gets `maxY = main.maxY`.

- [ ] **Step 4: Run tests, expect PASS.**

- [ ] **Step 5: Commit** `git add ScreenBrightness/ArrangementLayout.swift Tests/ArrangementLayoutTests.swift project.yml && git commit -m "Add arrangement layout logic for snapping, swapping and aligning screens"`

---

### Task 2: Resolution step selection (pure)

**Files:**
- Create: `ScreenBrightness/DisplayModeSelection.swift`
- Create: `Tests/DisplayModeSelectionTests.swift`
- Modify: `project.yml` (add to test sources)

**Interfaces:**
- Produces:
  - `struct DisplayModeInfo: Equatable, Sendable { let id: Int32; let width: Int; let height: Int; let pixelWidth: Int; let pixelHeight: Int; let refreshRate: Double; let isUsableForDesktop: Bool; var isHiDPI: Bool { pixelWidth > width } }`
  - `enum DisplayModeSelection { static func steps(from modes: [DisplayModeInfo], current: DisplayModeInfo, nativeWidth: Int, nativeHeight: Int, maxSteps: Int = 5) -> [DisplayModeInfo] }` returns modes ordered from Larger Text (smallest `width`) to More Space (largest), and always contains `current`.

- [ ] **Step 1: Write the failing tests:**
  - `macBookShowsFiveHiDPIStepsIncludingCurrent`: native 3024×1964. HiDPI modes at 60 Hz with widths 1024, 1147, 1312, 1512, 1636, 1800, 2056 (heights at the native aspect ratio), plus a 1600×900 mode (wrong aspect), plus 120 Hz duplicates. Current is 1512. Expect 5 results, widths ascending, first 1024, last 2056, containing 1512, all at 60 Hz.
  - `wrongAspectAndNonDesktopModesAreDropped`: a mode with `isUsableForDesktop == false` never appears.
  - `nonHiDPIFallsBackToPlainModes`: native 2560×1440, only non-HiDPI modes (1280×720, 1920×1080, 2560×1440, 1024×768). Expect widths [1280, 1920, 2560].
  - `duplicateWidthsCollapse`: two modes of width 1512 (one at a different pixel size) yield one entry, preferring the one with the larger `pixelWidth`.
  - `fewerThanMaxReturnsAll`: three candidates give three steps.

- [ ] **Step 2: Run tests, expect compile failure.**

- [ ] **Step 3: Implement `steps`.** Filter to usable modes, aspect ratio within 0.01 of native, and `abs(refreshRate - current.refreshRate) < 0.5`. Use HiDPI modes if any exist, otherwise non-HiDPI. Dedupe by `width`, then sort ascending. If there are more than `maxSteps`, pick evenly spaced indices that include the first and last, then swap the nearest pick for `current`.

- [ ] **Step 4: Run tests, expect PASS.**

- [ ] **Step 5: Commit** `"Add resolution step selection"`

---

### Task 3: Per-monitor DDC (matcher plus service per display)

**Files:**
- Create: `ScreenBrightness/DDCServiceMatcher.swift` (pure)
- Create: `Tests/DDCServiceMatcherTests.swift`
- Modify: `ScreenBrightness/DDC.swift` (`DDCService` and `DDCLink`)
- Modify: `project.yml` (add the matcher to test sources)

**Interfaces:**
- Produces:
  - `struct DisplayIdentity: Equatable, Sendable { let vendorID: UInt32; let productID: UInt32; let serial: UInt32; let name: String }`
  - `enum DDCServiceMatcher { static func match(services: [DisplayIdentity], displays: [(id: UInt32, identity: DisplayIdentity)]) -> [Int: UInt32] }` maps a service index to a display ID, and leaves out anything ambiguous.
  - `DDCService.discover() -> [(identity: DisplayIdentity, service: DDCService)]` (system)
  - `DDCService.forDisplay(_ id: CGDirectDisplayID) -> DDCService?` runs `discover`, then `match` against the online CG displays, and returns the match for `id` or nil.
  - `DDCLink.init(displayID: CGDirectDisplayID)` uses `DDCService.forDisplay(displayID)` in `withService` instead of `DDCService()`. Each link gets its own serial queue, labeled with the display ID.

- [ ] **Step 1: Write the failing tests:**
  - `singleMonitorMatches`
  - `twoDifferentModelsMatch`
  - `identicalMonitorsWithoutSerialAreUnmatched` (both serials 0, so the result is `[:]`)
  - `identicalMonitorsWithDistinctSerialsMatch`
  - `serviceWithoutDisplayIsOmitted`
  - `serialMismatchDoesNotMatch` (both serials non-zero and different)

- [ ] **Step 2: Run, expect compile failure.**

- [ ] **Step 3: Implement the matcher.** A service matches a display when vendor and product are equal and, if both serials are non-zero, the serials are equal too. Keep a pair only if it's one-to-one.

- [ ] **Step 4: Run, expect PASS.**

- [ ] **Step 5: Implement discovery in `DDC.swift`.** Walk `IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively))`. Remember the most recent entry that has a `DisplayAttributes` property (the `IOMobileFramebufferShim`/`AppleCLCD2` framebuffer). When an entry of class `DCPAVServiceProxy` with `Location == "External"` follows, pair it with that framebuffer's `ProductAttributes` (`LegacyManufacturerID`, `ProductID`, `SerialNumber`, `ProductName`). The CG side of the match uses `CGDisplayVendorNumber`, `CGDisplayModelNumber` and `CGDisplaySerialNumber`. Replace `init?()` with `init?(entry: io_service_t)`.

- [ ] **Step 6: Build** (build command) and expect it to succeed. `BrightnessController` keeps compiling with `DDCLink(displayID: display?.displayID ?? CGMainDisplayID())` as a temporary bridge until Task 5.

- [ ] **Step 7: Hardware check.** Run the Debug build with the external monitor connected. Brightness from the menu still changes the monitor, and the log (`log stream --predicate 'subsystem == "com.jespermol.ScreenBrightness"'`) shows one matched service. Add a `Logger(category: "ddc")` line in `forDisplay` that logs the match count.

- [ ] **Step 8: Commit** `"Match each DDC service to its display, refusing ambiguous matches"`

---

### Task 4: Screen list, built-in brightness and auto-brightness

**Files:**
- Create: `ScreenBrightness/ScreenInfo.swift` (replaces `ExternalDisplay.swift`; delete that file)
- Create: `ScreenBrightness/BrightnessBackend.swift`
- Create: `ScreenBrightness/BuiltInBrightness.swift`

**Interfaces:**
- Produces:
  - `struct ScreenInfo: Equatable, Sendable { let displayID: CGDirectDisplayID; let name: String; let isBuiltIn: Bool; let identity: DisplayIdentity; var modelKey: String /* "\(vendorID)-\(productID)", same as today's storageKey */; var unitKey: String /* "\(vendorID)-\(productID)-\(serial)" */; static func online() -> [ScreenInfo]; @MainActor var screen: NSScreen?; @MainActor var isHDRActive: Bool }`. `online()` uses `CGGetOnlineDisplayList` and keeps mirrored displays, because brightness is per panel. Task 9 collapses mirrored displays into one tile for the map. `isBuiltIn` comes from `CGDisplayIsBuiltin`, and `name` from `NSScreen.localizedName`. If there's no `NSScreen`, the name is "Built-in Display" or "External Display".
  - `@MainActor protocol BrightnessBackend: AnyObject { func readBrightness() async -> Double?; func writeBrightness(_ percent: Int); func reset() }` uses 0…100. `nil` means not responding.
  - `final class DDCBrightnessBackend: BrightnessBackend { init(link: DDCLink) }` wraps `link.read(.brightness)` and `link.set(.brightness, …)`.
  - `final class BuiltInBrightnessBackend: BrightnessBackend { init(displayID: CGDirectDisplayID) }` uses `BuiltInBrightness`.
  - `enum BuiltInBrightness { static func get(_ id: CGDirectDisplayID) -> Double?; static func set(_ id: CGDirectDisplayID, _ fraction: Double) -> Bool; static func isAutoBrightnessEnabled() -> Bool? }`. Fractions are 0…1.

- [ ] **Step 1: Implement `BuiltInBrightness.get/set`.** `dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)` and `dlsym` for `DisplayServicesGetBrightness(CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32` and `DisplayServicesSetBrightness(CGDirectDisplayID, Float) -> Int32`. Return `nil` or `false` if a symbol is missing or the call returns non-zero.

- [ ] **Step 2: Find where auto-brightness lives (spike, on the MacBook).** Toggle System Settings › Displays › "Automatically adjust brightness" and record which candidate changes:
  - `defaults read /Library/Preferences/com.apple.iokit.AmbientLightSensor "Automatic Display Enabled"`
  - `sudo defaults read /var/root/Library/Preferences/com.apple.CoreBrightness.plist`, looking for a `CBUser-*` › `CBDisplayAutoBrightness`-style key. Read it without sudo if the file allows it.
  - the `CoreBrightness` private framework's `CBClient` / `BrightnessSystemClient` `copyPropertyForKey:` with `"DisplayAutoBrightnessEnabled"`-style keys.

  Implement `isAutoBrightnessEnabled()` with whichever source tracks the toggle. If none is readable without root, return `nil`. Callers treat `nil` as on.

- [ ] **Step 3: Write `ScreenInfo.online()` and the backends, and delete `ExternalDisplay.swift`.** Keep `BrightnessController` compiling by bridging `display` to `ScreenInfo.online().first { !$0.isBuiltIn }` until Task 5.

- [ ] **Step 4: Build and check by hand on the MacBook.** A temporary `#if DEBUG` log line at launch prints every `ScreenInfo`, the built-in brightness from `get`, and `isAutoBrightnessEnabled()`. Toggle auto-brightness and relaunch: the logged value follows. Remove the log line afterwards.

- [ ] **Step 5: Commit** `"Add screen list, built-in brightness backend and auto-brightness check"`

---

### Task 5: ScreenController (per-screen state), single-screen behavior unchanged

**Files:**
- Create: `ScreenBrightness/ScreenController.swift`
- Create: `ScreenBrightness/ScreenRoster.swift` (pure)
- Create: `Tests/ScreenRosterTests.swift`
- Modify: `ScreenBrightness/BrightnessController.swift`, `project.yml`

**Interfaces:**
- Consumes: `ScreenInfo`, `BrightnessBackend` and its implementations, and `DDCLink(displayID:)`.
- Produces:
  - `enum ScreenRoster { static func reconcile(existing: [UInt32], online: [UInt32]) -> (keep: [UInt32], add: [UInt32], remove: [UInt32]) }` (pure, order-preserving)
  - `struct ScreenSettings: Equatable { var minimumLevel: Double; var smoothTransitions: Bool; var dimmingMethod: SoftwareDimmer.Method }`
  - `@MainActor @Observable final class ScreenController: Identifiable`, which takes over from `BrightnessController`:
    - `enum Status { case connecting, ready, unavailable }`. Keep `typealias Status = ScreenController.Status` inside `BrightnessController` so the menu and intents still compile.
    - `let info: ScreenInfo`, `var id: CGDirectDisplayID`, `var settings: ScreenSettings` (its `didSet` reapplies dimming)
    - `private(set)`: `status`, `level`, `targetLevel`, `capabilities`, `currentInput`, `contrast`, `colorPreset`, `volume`, `isMuted`, `changeIgnored`, `isHDRActive`
    - `var inputs`, `var colorPresets` (as today)
    - `init(info: ScreenInfo, settings: ScreenSettings)` chooses `BuiltInBrightnessBackend` for built-in screens, otherwise `DDCBrightnessBackend(link: DDCLink(displayID:))`. Built-in screens have no DDC link, so capabilities stay nil.
    - `func refresh() async`, `func changeLevel(to: Double, duration: Double)`, `func setColorPreset(_:)`, `func setContrast(_:)`, `func setVolume(_:)`, `func setMuted(_:)`, `func switchInput(to:) async`, `func reconnect()`, `func tearDown()` (cancels fades, resets the dimmer, stops writes)
  - Moved as-is: fade loop, `applyLevel`, verification readback, capabilities loading and caching under `capabilities.\(info.modelKey)`, `refreshMonitorControls`, the restore-extra-dimming-after-restart logic.
  - Extra-dim level is saved under `extraDimLevel.\(info.unitKey)`. One-time migration: if the global `extraDimLevel` exists, move it to the first external screen's key and remove the old one.
  - `BrightnessController` gains `private(set) var screens: [ScreenController]` (sorted by `CGDisplayBounds(id).minX`) and `var mainScreen: ScreenController?` (matches `CGMainDisplayID()`, else the first screen). The existing `status`, `level`, `display`-style reads used by intents and the menu bar icon become computed forwards to `mainScreen`. Shared settings changes (`allowsExtraDimming`, `smoothTransitions`, `dimmingMethod`) push a new `ScreenSettings` to every screen.
  - `reconnect()` uses `ScreenRoster.reconcile` against `ScreenInfo.online()`. Removed screens get `tearDown()`, new screens get created and refreshed, and kept screens get `reconnect()`.

- [ ] **Step 1: Write failing `ScreenRosterTests`:** `unpluggedScreenIsRemoved`, `newScreenIsAdded`, `unchangedScreensAreKeptInOrder`.
- [ ] **Step 2: Run, expect failure.** Then **implement `ScreenRoster`** and run again, expecting PASS.
- [ ] **Step 3: Extract `ScreenController`** and rewire `BrightnessController` as described above. Keys, presets, schedule and idle keep acting on `mainScreen` for now (Task 6 changes that).
- [ ] **Step 4: Run all tests, expect PASS. Then build, expect success.**
- [ ] **Step 5: Regression check on the Mac mini or with only the external monitor active.** Slider, presets, F1/F2, scroll on icon, contrast/color/input, extra dimming below 0 surviving a relaunch, and the schedule all behave as before.
- [ ] **Step 6: Commit** `"Move per-screen state into ScreenController"`

---

### Task 6: Keys follow the mouse; presets, schedule and idle cover all screens

**Files:**
- Modify: `ScreenBrightness/BrightnessController.swift`, `ScreenBrightness/SystemInputTap.swift`, `ScreenBrightness/Intents.swift`

**Interfaces:**
- Consumes: `ScreenController`, `BuiltInBrightness.isAutoBrightnessEnabled()`.
- Produces:
  - `BrightnessController.screenUnderMouse: ScreenController?` finds the `NSScreen` containing `NSEvent.mouseLocation`, then the matching `ScreenController`.
  - `BrightnessController.setLevel(_ value: Double, on screen: ScreenController, animated: Bool = false, showHUD: Bool = false)`. It ends idle dim, pauses the schedule (a manual change on any screen pauses it), and shows the HUD on `screen.info.screen` with `screen.info.name`. The old `setLevel(_:animated:showHUD:)` stays and targets `mainScreen`, for the intents.
  - `BrightnessController.sharedScreens: [ScreenController]` returns the screens with `status == .ready`, minus the built-in screen when `isAutoBrightnessEnabled() != false`.
  - `SystemInputTap.onBrightnessKey` becomes `((BrightnessDirection, Bool) -> Bool)?`. Returning `false` passes the key through to macOS.

- [ ] **Step 1: Route keys.**
  - `step(direction:fine:)` and `scroll` act on `screenUnderMouse`.
  - If there's no screen under the mouse, or it isn't `.ready`, the tap callback returns `false`. Hotkeys do nothing in that case.
  - `perform(.step)` from Control Center targets `mainScreen`.
- [ ] **Step 2: Shared changes across screens.**
  - `apply(preset:)` fades every screen in `sharedScreens` to the preset level and applies the color preset to each screen that lists it.
  - `updateSchedule` keeps `scheduleFadeStart` and the idle restore level as `[CGDirectDisplayID: Double]`, fading each shared screen from its own start.
  - Idle dimming fades each shared screen to 0 and restores each one to its own level.
  - Volume keys go to the first screen whose capabilities support volume, while display audio is active (as today).
  - The lock behavior is unchanged.
- [ ] **Step 3: Run all tests, then build.**
- [ ] **Step 4: Manual check on the MacBook plus the external monitor.**
  - F1/F2 with the mouse on each screen changes only that screen, and the HUD shows on it.
  - A preset changes both screens when auto-brightness is off, and only the external one when it's on.
  - Control Center's brightness slider and the app's built-in slider stay in sync.
- [ ] **Step 5: Commit** `"Route brightness keys to the screen under the mouse; apply presets and schedule to all screens"`

---

### Task 7: Menu with a block per screen

**Files:**
- Modify: `ScreenBrightness/BrightnessMenu.swift`

**Interfaces:**
- Consumes: `BrightnessController.screens`, `ScreenController`.
- Produces: `private struct ScreenBlock: View { let screen: ScreenController; let controller: BrightnessController; let isCollapsible: Bool }`. Task 8 adds the resolution row to it.

- [ ] **Step 1: Restructure `BrightnessMenu.body`.**
  - Show one `ScreenBlock` per screen, in `screens` order, separated by `Divider()`.
  - Each block holds `MenuHeader` (icon `laptopcomputer` for built-in, `display` otherwise), the slider bound to `controller.setLevel(_:on:)`, that screen's unavailable and ignored-change notices, and `MonitorControls(screen:)`.
  - Next come the shared `PresetGrid` (with `current` set to the main screen's level) and `ScheduleStatus`.
  - Then the arrangement section (placeholder until Task 9), the key access row and the footer.
- [ ] **Step 2: Collapse extra controls.** When there's more than one screen, each block's `MonitorControls` sits behind a chevron disclosure, collapsed by default and remembered per `unitKey` in `UserDefaults`. With one screen, there's no disclosure: the layout is identical to today's.
- [ ] **Step 3: Cap the height.** Wrap the content in a `ScrollView` when its ideal height exceeds 85% of the current screen's `visibleFrame` height.
- [ ] **Step 4: Build and check by hand.**
  - With one screen, compare against `docs/menu.png`: it should be identical.
  - With two screens, both blocks show, and each slider moves only its own screen.
- [ ] **Step 5: Commit** `"Show a brightness block for each screen in the menu"`

---

### Task 8: Resolution row and confirmation

**Files:**
- Create: `ScreenBrightness/DisplayModes.swift` (system)
- Create: `ScreenBrightness/ResolutionConfirmation.swift`
- Create: `Tests/ResolutionConfirmationTests.swift`
- Modify: `ScreenBrightness/BrightnessMenu.swift`, `project.yml`

**Interfaces:**
- Consumes: `DisplayModeInfo`, `DisplayModeSelection.steps`.
- Produces:
  - `enum DisplayModes { static func all(for: CGDirectDisplayID) -> [DisplayModeInfo]; static func current(for:) -> DisplayModeInfo?; static func native(for:) -> (width: Int, height: Int)?; static func apply(_ modeID: Int32, to: CGDirectDisplayID) -> Bool }`.
    - `all` uses `CGDisplayCopyAllDisplayModes` with `kCGDisplayShowDuplicateLowResolutionModes: true`.
    - `native` is the largest `pixelWidth × pixelHeight` mode.
    - `apply` looks the mode up by `ioDisplayModeID` and applies it inside a configuration transaction committed with `.permanently`.
  - `struct ResolutionCountdown: Equatable { let startedAt: Date; let duration: TimeInterval = 15; func remaining(at: Date) -> Int; func shouldRevert(at: Date) -> Bool }` (pure, added to the test sources).
  - `@MainActor final class ResolutionConfirmation { func ask(on displayID: CGDirectDisplayID, revertTo modeID: Int32) }` shows a small `NSPanel` (same style and window level as `LevelHUD`) centered on that screen, with the text "Keep this resolution?", a "Revert in N s" countdown, and the buttons **Keep** and **Revert**. When the countdown runs out or the user clicks Revert, it calls `DisplayModes.apply(revertTo, to:)`. If the display goes offline (`didChangeScreenParametersNotification` and the display is no longer in `ScreenInfo.online()`), it closes without applying anything.

- [ ] **Step 1: Write failing `ResolutionConfirmationTests`:** `remainingCountsDown` (at +4.2 s, 11 remain), `revertsAtFifteenSeconds` (false at 14.9 s, true at 15 s).
- [ ] **Step 2: Run, expect failure. Implement `ResolutionCountdown`, then run, expecting PASS.**
- [ ] **Step 3: Implement `DisplayModes` and `ResolutionConfirmation`.**
- [ ] **Step 4: Add `ResolutionRow(screen:)` to `ScreenBlock`, under the slider.**
  - It shows the "Larger Text" label on the left and "More Space" on the right, with one small round button per step between them. The current step is filled.
  - Each button's help text is "Looks like W × H".
  - Clicking a step calls `DisplayModes.apply`, then `ResolutionConfirmation.ask` with the previous mode.
  - The row is hidden when `steps` returns fewer than 2.
- [ ] **Step 5: Manual check on both screens.**
  - Each step changes the resolution.
  - Keep holds it, Revert restores it, and ignoring the prompt for 15 s restores it.
  - Unplugging the monitor during the countdown closes the prompt without a crash.
- [ ] **Step 6: Commit** `"Add Larger Text / More Space resolution steps with a revert prompt"`

---

### Task 9: Arrangement map and quick fixes

**Files:**
- Create: `ScreenBrightness/DisplayArrangement.swift` (system)
- Create: `ScreenBrightness/ArrangementSection.swift` (view)
- Modify: `ScreenBrightness/BrightnessMenu.swift`

**Interfaces:**
- Consumes: `ScreenFrame`, `ArrangementLayout`, `ScreenInfo`.
- Produces:
  - `enum DisplayArrangement { static func current() -> [ScreenFrame]; static func apply(_ screens: [ScreenFrame]) -> Bool }`.
    - `current()` returns active displays from `CGDisplayBounds`, leaving out mirror slaves, so a mirrored set is one tile.
    - `apply` runs `CGBeginDisplayConfiguration`, then `CGConfigureDisplayOrigin` for each screen, then `CGCompleteDisplayConfiguration(config, .permanently)`. On any error it calls `CGCancelDisplayConfiguration` and returns `false`.
  - `struct ArrangementSection: View { let controller: BrightnessController }`, shown only when `DisplayArrangement.current().count >= 2`.

- [ ] **Step 1: Implement `DisplayArrangement`.**
- [ ] **Step 2: Build the map.**
  - Tiles are drawn scaled to fit the 288 pt menu content width and at most 120 pt tall. Each tile shows the screen's short name, and the main screen has a white menu-bar strip on top.
  - The selected tile has an accent border. Tapping a tile selects it. The default selection is the first non-main screen.
  - Dragging a tile moves it live. On release, convert the drop point to global coordinates and call `ArrangementLayout.snapped`, then `DisplayArrangement.apply`.
  - If `apply` returns `false`, animate back and show "macOS didn't accept that arrangement." for 4 s.
  - The map refreshes on `didChangeScreenParametersNotification`.
- [ ] **Step 3: Add the quick-fix buttons** under the map:
  - **⇄ Swap left/right:** `swapped(selected, neighbor(of: selected))`. Disabled when `neighbor` is nil.
  - **⤓ Align bottoms:** `bottomsAligned`.
  - **★ Make main…:** a `Menu` listing the screens by name. Picking one calls `withMain`, then `apply`, then closes the menu window, because the menu bar moves.
- [ ] **Step 4: Manual check with the MacBook plus the external monitor.**
  - Drag the external monitor to each side, and the mouse crosses at the matching edge.
  - Swap works, and so does Align bottoms.
  - Make main moves the menu bar and Dock.
  - A deliberately overlapping drop snaps to a valid layout.
  - Mirroring the displays in System Settings hides the section.
- [ ] **Step 5: Commit** `"Add drag-to-arrange screen map with swap, align and make-main"`

---

### Task 10: README, hardware checklist, final verification

**Files:**
- Modify: `README.md` (Features: per-screen brightness, built-in screen, arrangement, resolution. Requirements: MacBook built-in supported. Project layout table: new files.)
- Create: `docs/manual-checklist.md`

- [ ] **Step 1: Update the README.** Keep its voice: short, plain, second person.
- [ ] **Step 2: Write `docs/manual-checklist.md`**: every manual/hardware check from Tasks 3–9 (agents don't run them), plus a section for the day two external monitors are connected:
  - Each slider moves only its own monitor.
  - With two identical monitors, brightness shows as unavailable if they can't be told apart, and nothing changes on either.
  - Contrast and input go to the right monitor.
  - Unplugging one mid-fade causes no stray writes.
- [ ] **Step 3: Run the full test suite, then a Release build** (`./build.sh`). Expect PASS and "Built build/ScreenBrightness.app".
- [ ] **Step 4: Commit** `"Document multi-display support and the two-monitor checklist"`
