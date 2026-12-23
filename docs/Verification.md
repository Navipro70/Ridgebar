# Verification

From the repository root on macOS 26 or newer with Swift 6.3, run

```sh
swift test -Xswiftc -warnings-as-errors
./Tools/build.sh
codesign --verify --deep --strict build/Ridgebar.app
app=build/Ridgebar.app/Contents/MacOS/Ridgebar
"$app" -AppleLanguages '(en)' -AppleLocale en_US --snapshots build/en
"$app" -AppleLanguages '(ru)' -AppleLocale ru_RU --snapshots build/ru
"$app" --demo
```

The snapshots use sample values and local app icons. Check the three audio menus, Reduce Motion, the four landscapes, six-window density, percentages, reset alignment, search, settings and long labels. Check accessibility labels, keyboard focus, escape and both light and dark system appearances. The dashboard itself stays dark.

## Manual checks on a test Mac

1. Install with `./Tools/build.sh --install`. Open the bundle. Confirm that only the menu bar item appears by default, that an outside click dismisses the dashboard and that the desktop panel can move and remain visible.
2. On a clean launch, confirm no subscriptions are connected and history sources are off. Test opt-in, permission denial, recovery and clearing. Copy disposable text, a file and an image. Take a screenshot to the selected folder and check search, filters, copy and reveal. Confirm that an existing clipboard is skipped when enabling.
3. Check each provider with a test account. Compare the reset time and countdown. Check stale windows, disconnection, offline UI and a manual Gemini reset and both Antigravity windows. Compare available reset credits separately from countdowns. Confirm that read-only requests leave the credit balance intact. Deny Keychain permission and check that automatic retries pause. Do not attach real logs to issues.
4. Open Resources, generate CPU and GPU load, then leave. Confirm that the process list stops sampling. Check an unavailable driver and a machine with readable GPU time.
5. On a disposable desktop, test screen, area, window, cancellation, denied permission and stop from both controls. Confirm that the overlays are absent from the MP4, Finder selects the file and no player launches. Check silent, system audio and microphone settings. Deny microphone access and verify that capture is cancelled. Inspect audio track count, AAC format, timestamp alignment and duration without starting playback. Test interruption and quit during a save.
6. Verify all widget sizes in Edit Widgets and the deep links. Check changes after disconnecting an account. Test login and menu bar hiding on a separate account and restore settings after testing.
7. For publication, inspect all staged filenames and content, run `git diff --cached --check` and confirm only sample data is visible in the preview images. Do not include signing identities or local application state.

## Idle measurements

Use the same Mac, release build configuration, source settings and workload for each run. Open Home and dismiss it once to warm up the app. Leave desktop mode off, stop any recording and wait for startup and account refreshes to settle. Run three samples for each build.

```sh
for i in 1 2 3; do swift Tools/measure-idle.swift 30; done
```

The script samples the main process once per second and reports elapsed seconds, CPU as a percentage of one core and average physical footprint in decimal MB. It uses window geometry to reject samples when the dashboard is visible. It does not record screen contents. A brief appearance between samples can be missed. Compare the median of the runs. CPU and memory depend on the machine, enabled sources and background activity, so avoid fixed pass thresholds in unit tests.

Open and dismiss the panel repeatedly, including via the widget links. Check that Escape returns from a detail page to Home and then hides the panel. Reopen Resources immediately after closing it and check that the process list updates. Verify that Settings only holds icons open while active. Cancel capture in desktop mode and check that the dashboard returns with fresh data.
