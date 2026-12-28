# Working on Ridgebar

Ridgebar is an independent macOS menu bar app. Read [architecture](docs/Architecture.md) and the [verification checklist](docs/Verification.md) before changing behavior. Feature guides are [history](docs/History.md), [resources](docs/Resources.md) and [subscriptions](docs/Usage.md).

## Product requirements

- Keep the 416 × 538 pt A1 overview, dark background, local-time mountain landscape, uptime, device and chip. Use system fonts, symbols, keyboard navigation and native menus. Keep all primary actions and three recent rows visible. Avoid resource alarms, red thresholds and battery UI.
- Preserve the CPU, GPU, available RAM and available disk strip. Show process-level GPU time separately from device utilization. Missing data must remain unavailable.
- Keep used percentages and resets together on the home screen. Never relabel a weekly window as five hours. Prefer the actual weekly window on Codex Pro and Pro Lite. Default to compact countdowns. Distinguish banked credits from timed resets and never spend them. Support explicit Antigravity CLI and manual Gemini modes. Keep the plan label editable and distinguish model quotas from Gemini Apps usage. Respect Reduce Motion.
- Keep Recents, search, filters, quick copy, Finder reveal, all four capture modes, login, menu bar icon controls, floating panel and three widgets. Start video silent. Default audio notes to microphone. Offer system audio, microphone with device selection, or a single mixed track. Request microphone access only when needed. Never trim audio notes. Reveal finalized recordings selected in Finder. Playback requires an explicit action.
- New sources must be opt-in. Preserve local-only history and the sensitive-type filters. Never add automatic online fallback. Do not send clipboard contents, files or machine stats to a server. Scope widget access to the summary.
- Maintain English and Russian in both app and widget. Any product, layout, privacy or build change must update the related guide, README files, tests and these instructions where affected.

## Engineering

Use Swift 6.3 strict concurrency, SwiftUI, AppKit and the system frameworks already present. Keep the executable in one SwiftPM target. Group files by feature, keep blocking work away from the main actor and cancel loops at teardown. Keep the hidden dashboard detached while summary sampling, enabled history sources, usage refresh and widgets continue. Check repeated open and close cycles after panel changes. Keep shade click-through and optional, preserve keyboard shortcut opt-in and exclude overlay windows from Ridgebar recordings. Keep update checks user-initiated. Verify signed archives and increasing builds before replacement. Preserve the installed signing identity across local installs and updates. Accept a renewal only for the same developer and team, and reject ambiguous matches. Only re-sign verified ad hoc releases after confirmation. Never replace a certificate-signed install with an ad hoc copy. Keep the extension entry point and entitlement separate. No runtime host, companion service or third-party package is required.

Run `swift test -Xswiftc -warnings-as-errors` and `./Tools/build.sh`. Render both localizations when editing UI. Verify the app bundle, extension, menus and permission-denied cases as applicable. Report untested behavior clearly. Use synthetic fixtures, private pasteboards, temporary folders and isolated defaults. Never start a real recording, read personal sessions, change login settings or grant privacy permissions from automated tests.

Public repository. Review the staged diff and filenames. Exclude credentials, auth files, session logs, private clips, copied text, identifiable screenshots, signing assets and build products. Only use demo data for published previews. Do not publish a binary as notarized without verifying it. Keep LICENSE and NOTICE.
