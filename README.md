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

## Install from source

Use macOS 26 or later and Xcode with Swift 6.3 and the macOS 26 SDK. The build targets the current Mac’s architecture. No third-party packages, account or API keys are required.

```sh
git clone https://github.com/Navipro70/Ridgebar.git
cd Ridgebar
./Tools/build.sh --install
open "$HOME/Applications/Ridgebar.app"
```

The script builds and verifies the app and its WidgetKit extension. Omit `--install` to keep the bundle under `build/`. Local builds use an ad hoc signature by default. You can set `SIGN_IDENTITY` to a local signing identity. Rebuilding with a different signature may require granting permissions again. This project ships source and has no notarized download yet.

## First use

- **[AI usage](docs/Usage.md)** — click Connect next to a provider. Claude reads the Claude Code cache or checks online if enabled. Codex reads local sessions or, if selected, checks the ChatGPT usage service. Pro and Pro Lite prefer the weekly limit. Gemini reads the Antigravity CLI’s Gemini model quotas or accepts manual entries for Gemini Apps. The plan label is editable. **Resets in** shows time remaining, such as **5d 7h**. Click it for local times. A separate ↺ count shows banked resets when reported. Choose Online for Claude or Codex to check credits directly.
- **[Recents](docs/History.md)** — choose a screenshot folder and optionally turn on clipboard history. Search with ⌘F. Click to copy, or Control-click for file actions. The ••• menu can copy the latest screenshot or text even when it has left the three most recent rows.
- **Record** — choose a screen, area or window. Select **No audio** (default), **System audio** or **Microphone** on the capture bar and click Start. Microphone permission is only requested for the last option. Allow screen recording in System Settings if prompted. Stop from the capture bar or the menu bar timer. Finder selects the completed H.264 MP4 with optional AAC audio in `~/Movies/Ridgebar`. The app caps the long edge at 1920 pixels and requests 30 fps. Automatic cleanup is off unless you opt to keep the latest 20 recordings.
- **[Resources](docs/Resources.md)** — click the metrics strip for processes, CPU cores, GPU work, memory, swap and network rates. The GPU tab uses milliseconds per second to compare applications. Availability depends on the driver.
- **Settings** — use ••• or right-click the menu bar icon to control launch at login, CPU text, the movable desktop panel and hiding other menu bar icons. With hiding enabled, ⌘-drag icons left of the arrow. Option-click the mountain to toggle them. If macOS changes the layout or another icon manager is active, turn hiding off.
- **Widgets** — look for Ridgebar, Resources and AI usage in Edit Widgets. WidgetKit controls refresh timing. Registration and reading the local snapshot depend on signing and system policy. The desktop panel is available directly from the app.

When you dismiss the panel, Ridgebar releases its dashboard view. The menu bar, resource history, widgets and enabled sources keep updating. To [measure background CPU and memory](docs/Verification.md#idle-measurements), close the panel and run `swift Tools/measure-idle.swift`.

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
