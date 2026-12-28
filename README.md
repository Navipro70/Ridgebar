<p align="center">
  <img src="Resources/Icon.png" width="112" alt="Ridgebar sunset icon">
</p>

<h1 align="center">Ridgebar</h1>

<p align="center">Check your Mac, track AI limits and find recent captures from the menu bar.</p>

<p align="center">
  <a href="README.ru.md">Русский</a> · macOS 26+ · Swift 6.3 · <a href="LICENSE">MIT</a>
</p>

<p align="center">
  <img src="docs/previews/overview.png" width="380" alt="Overview at sunset with usage windows and recent items">
  <img src="docs/previews/resources.png" width="380" alt="GPU utilization and per-process GPU time">
</p>

Ridgebar runs as a standalone Mac app. Click the mountain in the menu bar to see uptime, CPU, GPU, available RAM, disk space and subscription resets. The landscape follows the Mac’s local clock. The screenshots here use sample data.

## Install and update

On Apple silicon with macOS 26+, [download Ridgebar.zip](https://github.com/Navipro70/Ridgebar/releases/latest/download/Ridgebar.zip), extract it and move Ridgebar.app to `~/Applications`. The app uses an ad hoc Apple signature and is not notarized. macOS may require approval or ask for permissions again. Open **••• → Check for updates…** to check GitHub, verify the release signature and install a newer build in place. Checks only run on request.

## Install from source

Use macOS 26 or later and Xcode with Swift 6.3 and the macOS 26 SDK. The build targets the current Mac’s architecture. No third-party packages, account or API keys are required.

```sh
git clone https://github.com/Navipro70/Ridgebar.git
cd Ridgebar
./Tools/build.sh --install
open "$HOME/Applications/Ridgebar.app"
```

Omit `--install` to keep the verified app and widget in `build/`. New installs default to ad hoc signing. For recording access that survives rebuilds, run `security find-identity -v -p codesigning`, then use `SIGN_IDENTITY="<Apple Development fingerprint>" ./Tools/build.sh --install` once. Later installs reuse the installed certificate. The in-app updater asks before signing a verified ad hoc release locally with that certificate. If the original certificate expires, both paths accept one valid renewal for the same developer and team. A missing key, ambiguous match or incompatible signature stops the update. Manually replacing the app with the GitHub download loses this protection.

After switching signatures, allow Ridgebar once in **System Settings → Privacy & Security → Screen & System Audio Recording** and reopen the app. If an old entry is still enabled, remove it and add the installed copy again.

## First use

- **[AI usage](docs/Usage.md)** — click Connect next to a provider. Claude reads the Claude Code cache or checks online if enabled. Codex reads local sessions or, if selected, checks the ChatGPT usage service. Pro and Pro Lite prefer the weekly limit. Gemini reads the Antigravity CLI’s Gemini model quotas or accepts manual entries for Gemini Apps. The plan label is editable. **Resets in** shows time remaining, such as **5d 7h**. Click it for local times. A separate ↺ count shows banked resets when reported. Choose Online for Claude or Codex to check credits directly.
- **[Recents](docs/History.md)** — choose a screenshot folder and optionally turn on clipboard history. Search with ⌘F. Click to copy, or Control-click for file actions. The ••• menu can copy the latest screenshot or text even when it has left the three most recent rows.
- **Record** — choose Screen, Area, Window or Audio only. Video starts silent. Audio notes default to Microphone. Choose System audio, Microphone or System + Mic, and select the input beside the source. Stop with the timer or Stop. Finder reveals the H.264 MP4 in `~/Movies/Ridgebar` or the AAC M4A in `~/Music/Ridgebar`. Both appear in Recents. The optional 20-file limit applies only to video.
- **Sound** — one AAC track at 48 kHz, 160 kbps mono for the microphone or 256 kbps stereo for system and mixed audio. Voice notes only need microphone permission. ScreenCaptureKit needs screen and system audio access for system sound and video.
- **Display shade** — click the sun in the header to adjust all displays. The switch remembers the last brightness. Enable shortcuts in Settings for ⌃⌥⌘S (toggle) and ⌃⌥⌘↑/↓ (brighter/darker).
- **[Resources](docs/Resources.md)** — click the metrics strip for processes, CPU cores, GPU work, memory, swap and network rates. The GPU tab uses milliseconds per second to compare applications. Availability depends on the driver.
- **Settings** — use ••• or right-click the menu bar icon to control launch at login, CPU text, the movable desktop panel and hiding other menu bar icons. With hiding enabled, ⌘-drag icons left of the arrow. Option-click the mountain to toggle them. If macOS changes the layout or another icon manager is active, turn hiding off.
- **Widgets** — look for Ridgebar, Resources and AI usage in Edit Widgets. WidgetKit controls refresh timing. Registration and reading the local snapshot depend on signing and system policy. The desktop panel is available directly from the app.

When you dismiss the panel, Ridgebar releases its dashboard view. Reopening restores the 416 × 538 pt panel even if the hidden window lost its size. The menu bar, resource history, widgets and enabled sources keep updating. To [measure background CPU and memory](docs/Verification.md#idle-measurements), close the panel and run `swift Tools/measure-idle.swift`.

## Privacy

Clipboard, screenshot and subscription sources start off. The local clipboard archive has a seven-day lifetime, a limit of 100 items and a 32 MiB payload budget. It skips marked secrets, but unmarked passwords can be saved. Records have no separate encryption. See [retention, permissions and clearing history](docs/History.md).

The optional online modes send the corresponding CLI access token to ChatGPT or Anthropic over HTTPS. The Antigravity source runs `agy usage --json` using the CLI’s own sign-in. The app has no analytics or account server. The [provider guide](docs/Usage.md) explains exactly which local files each source reads. Widgets use a local summary under `~/Library/Application Support/Ridgebar/Widgets`. It includes metrics, usage windows, recent item categories and, when available, top CPU process names. Clipboard contents, filenames and thumbnails stay out of the summary.

## Development

```sh
swift test
./Tools/build.sh
build/Ridgebar.app/Contents/MacOS/Ridgebar --demo
```

Read [architecture and behavior](docs/Architecture.md), [verification](docs/Verification.md) and [contributor instructions](AGENTS.md). Use demo mode for screenshots. Report problems with the macOS version and reproduction steps. Remove private data first.
