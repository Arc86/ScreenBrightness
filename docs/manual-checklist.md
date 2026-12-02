# Manual checklist

Checks that need real hardware. The unit tests can't cover them. Run the group that matches what you have connected.

Build and launch a Debug build first. To watch the log:

```sh
log stream --predicate 'subsystem == "com.jespermol.ScreenBrightness"'
```

Two checks matter most:

- [ ] With an external monitor connected, the log shows "N DDC services, M matched" (one monitor: 1 and 1).
- [ ] Toggling "Automatically adjust brightness" in System Settings › Displays is noticed by the app (see group 1).

## 1. MacBook alone

### Built-in screen
- [ ] Open the menu. Expect a block for the built-in screen with a slider, no chevron.
- [ ] Turn "Automatically adjust brightness" **off** in System Settings › Displays, then run the app. Expect the slider to move the panel.
- [ ] Turn it **on**. Expect the app to treat the built-in as auto-managed: presets, schedule and idle dimming leave it alone.
- [ ] If auto-brightness never seems to register either way, the detection key doesn't track the toggle. Note it and report.
- [ ] F1/F2 and the menu bar scroll change the built-in. Control Center's brightness slider stays in sync.

### Extra dimming
- [ ] Go below 0% with the gamma method, then relaunch. Expect the dimming to come back.
- [ ] Switch gamma to overlay while dimmed. Expect the dimming to switch.
- [ ] Quit while dimmed. Expect normal brightness.

## 2. MacBook and one external monitor

### Matching and the log
- [ ] The external's slider moves the external. The built-in's slider moves the built-in.
- [ ] Open the menu. Expect one block per screen, collapsed by default, and the state remembered after relaunch.

### Keys follow the mouse
- [ ] Mouse on the external, F1/F2. Only the external changes and the HUD shows there with its name.
- [ ] Mouse on the built-in, F1/F2. Only the built-in changes and the HUD shows there.
- [ ] Scroll over the menu bar icon on each screen. It changes the screen you're on.
- [ ] Mouse on a screen the app can't control (Sidecar, AirPlay), if you have one. F1/F2 go to macOS; custom shortcuts do nothing.
- [ ] Volume keys with sound through the monitor. The monitor's volume changes and the HUD shows there.

### Presets, schedule and idle
- [ ] Auto-brightness **off**: apply a preset. Both screens fade to its level; color changes only on the monitor that lists it.
- [ ] Auto-brightness **on**: apply a preset. Only the external changes.
- [ ] Set a short idle time. Both screens fade to 0 and each returns to its own earlier level on input.
- [ ] Press F2 on one screen while idle-dimmed. The other screen comes back too.
- [ ] Schedule on, then change a screen with the keys. The schedule pauses and the menu shows "resumes at …".

### Extra dimming per screen
- [ ] Gamma method: dim both below 0. Raise one above 0; the other stays dimmed.
- [ ] Unplug the monitor while both are dimmed. The built-in stays dimmed.
- [ ] Quit the app. Both return to normal.

### Menu
- [ ] Expand a block. Contrast, color and input show for that screen only.
- [ ] The volume row shows only in the block whose monitor carries the audio.
- [ ] Unavailable and HDR-locked notices appear in the right block.
- [ ] With many screens or a small display, the menu scrolls instead of overflowing.
- [ ] Picking an sRGB-style color preset: about 1.5 s later the brightness re-reads and the state catches up.

### Resolution (Larger Text ↔ More Space)
- [ ] The row appears under the slider on each screen with several steps. Each step changes that screen's resolution.
- [ ] Keep: the new resolution stays, and survives a relaunch and a reboot.
- [ ] Revert, or ignoring the prompt for 15 s: the old resolution returns.
- [ ] Press Return. It acts as Keep. The prompt is centred on the screen.
- [ ] Quit or kill the app during the countdown. The old resolution is back afterwards.
- [ ] Unplug the monitor during the countdown. The prompt closes, no crash.
- [ ] Pick step B, then step C before answering. B is kept, then C is offered, and Revert goes back to B.
- [ ] Change a second screen while a prompt is open. The first change is kept.

### Arrangement map
- [ ] The section shows only with two or more screens, and disappears when you mirror in System Settings.
- [ ] Drag the external to each side. The pointer crosses at the matching edge.
- [ ] Drop it overlapping the built-in. It snaps to a valid layout.
- [ ] Swap and Align bottoms work. In a stacked layout, Align bottoms shows an error and changes nothing.
- [ ] Make main moves the menu bar and Dock, and the menu closes. The next click on the icon opens it first time.
- [ ] Button row and tile labels look right.

### Lifecycle
- [ ] Unplug and replug the monitor, then sleep and wake. The menu recovers and no dimming is left on.

## 3. Mac mini and one monitor (same as before)

### Everything still works
- [ ] The log shows "1 DDC services, 1 matched".
- [ ] The menu looks like `docs/menu.png`: monitor name, no chevron, no extra dividers.
- [ ] The slider moves the monitor smoothly and the menu bar icon follows.
- [ ] Presets fade and apply their color preset.
- [ ] F1/F2, ⌥⇧ fine steps, custom shortcuts and icon scrolling change the monitor. The HUD shows there.

### Controls and state
- [ ] Contrast, color preset and input switching work. Volume and mute work with audio through the monitor.
- [ ] Below 0% dimming survives a relaunch.
- [ ] On first launch after upgrading, `defaults read com.jespermol.ScreenBrightness | grep extraDim` shows `extraDimLevel.<vendor>-<product>-<serial>` and no plain `extraDimLevel`.
- [ ] Turn "Allow extra dimming" off while below 0. The level goes to 0 and the dimming clears.

### Schedule, idle, lifecycle
- [ ] The schedule fades on time. A manual change pauses it and Resume works.
- [ ] Dim when idle dims and restores on input.
- [ ] Unplug or replug, and sleep or wake. The menu recovers and no dimming is left on.
- [ ] Quit while extra-dimmed. Gamma returns to normal.

## 4. Two external monitors (when you have them)

### Matching
- [ ] The log shows "2 DDC services, 2 matched".
- [ ] With two identical monitors that can't be told apart, brightness shows as unavailable on both and nothing changes on either.

### Independence
- [ ] Each slider moves only its own monitor.
- [ ] Contrast and input go to the right monitor.
- [ ] Keys follow the mouse between the two.

### Unplugging
- [ ] Unplug one mid-fade. No stray writes reach the other, and the other keeps working.

## 5. Two Macs on one monitor (each on its own input, both running the app)

Each Mac remembers the input it first sees while you're using it. Start with the monitor on Mac A, use Mac A for a moment, then switch the monitor to Mac B and use Mac B.

### Learning
- [ ] On each Mac, the menu shows no "Showing …" notice while the monitor is on that Mac.
- [ ] Switch the monitor to the other Mac. The menu on the Mac you left (if it has another screen to show it on) says "Showing <other input>", the slider is greyed out and the monitor controls are gone.
- [ ] If a Mac learned the wrong input, "This Mac Uses …" on that Mac fixes it, and it stays fixed after relaunch.

### Hands off while the monitor shows the other Mac
- [ ] Set a short idle time on Mac B and leave it alone while you work on Mac A. The monitor doesn't dim.
- [ ] Schedule on, on Mac B. While you work on Mac A through a schedule change, the brightness and colour preset don't change.
- [ ] Press F1/F2 on Mac B with its pointer on the monitor's screen. The HUD says "<monitor> is on <input>" and the monitor doesn't change.
- [ ] Apply a preset on Mac B. The monitor doesn't change.
- [ ] Volume keys on Mac B go to macOS, not the monitor.

### Coming back
- [ ] "Switch to <home input>" in the notice brings the monitor back, and the slider works again within a few seconds.
- [ ] Switch back with the monitor's own buttons, then press F2 on that Mac. The first press works (it re-reads the input).
- [ ] Mac B idle-dimmed the monitor, then you moved to Mac A with the monitor's buttons and touched Mac B's keyboard. The monitor stays as Mac A set it.
