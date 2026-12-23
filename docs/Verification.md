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
