# Architecture and interaction contract

The app is a SwiftPM executable. The separate WidgetKit extension is built by the packaging script. Both targets use the same local strings and snapshot schema. There are no package dependencies.

## App lifecycle

`App/Ridgebar.swift` owns the NSStatusItem, the key-capable NSPanel and the app delegate. The panel becomes a movable persistent window in desktop mode. Floating controls its level. Both modes mount the same fixed-size SwiftUI view when shown. Hiding the panel detaches its hosting view so that timers and animated metrics cannot trigger layout while hidden. The dashboard model remains alive. Restoring a desktop panel after capture mounts the view again. Route changes control detailed resource sampling and icon arrangement directly, independently of SwiftUI transition timing. Status text samples CPU or displays the recording timer. The menu bar button stops an active recording. The app waits for an in-progress save when asked to quit.

`App/Dashboard.swift` owns the independent observable stores and routes. The home hierarchy follows A1. Header, metrics, usage, toolbar and recents have heights of 116, 64, 148, 52 and 138 points. The usage table fits up to six windows. A clock refreshes countdown labels and credit expiry each minute without refreshing accounts. The default format is 5d 7h. A separate badge represents banked resets. Navigation, metric changes and landscape transitions respect Reduce Motion. Between 06–10 and 17–20 the header shows a warm horizon, 10–17 daylight, 20–23 aurora and otherwise moonlight. Only the local clock is needed. The header uses system uptime in place of a quota countdown.

`Settings/` owns login via SMAppService and an optional menu bar divider. The latter relies on positioning a spacer status item, so test on each target macOS release. Global click and menu observers only run with icon hiding enabled. The auto-hide timer stops while the icons are collapsed. Option-click toggles the hidden icons. The app handles `ridgebar://home`, `ridgebar://resources`, `ridgebar://limits`, `ridgebar://history`, `ridgebar://settings` and `ridgebar://icons?show` with hide, toggle and settings variants. URL actions cannot start recording or write to the clipboard.

## Feature boundaries

- `Library/` polls new pasteboard generations only after consent. ClipArchive serializes archive updates. HistoryFiles indexes configured folders and HistoryPreview makes in-memory thumbnails. Store data and actions are documented in [History](History.md).
- `ResourcesMonitor/` samples Mach, process and driver counters outside the UI actor. Detailed sampling starts with Resources and ends when leaving. See [Resources](Resources.md) for units and availability.
- `Usage/` separates source decoding, bounded local file reads, the optional Antigravity command, opt-in HTTPS requests and UI state. Source changes discard old readings and cancel outstanding tasks. See [Usage](Usage.md) for consent and reset behavior.
- `Recording/` separates target selection, overlay controls, the stream lifecycle and a serial H.264 writer. Every selection stops at the capture bar. RecordingAudio starts silent and chooses at most one ScreenCaptureKit audio output. Only microphone capture requests microphone permission. MovieSink appends AAC to the video timeline, skipping any audio before the first video frame. The display filter excludes the app’s windows. Window capture uses a desktop-independent window filter. A hidden partial file becomes visible after the encoder finishes. The saved URL goes to history and Finder. Retention is disabled by default and uses a list of app-generated names.
- `Widget/` consumes an atomic snapshot in a private folder using a read-only sandbox exception. The host refreshes the snapshot every five minutes and after usage changes. The extension cannot read the clipboard archive through that exception. The system schedules refreshes independently. Only the app can poll providers. Top CPU processes appear if the Resources screen supplied a sample.

## Packaging

The bundle identifier is `com.navipro70.Ridgebar`. The widget adds `.widget`. Keep bundle versions and the deployment target aligned in the two property lists, Package.swift and Tools/build.sh. Changes to the icon source only require rebuilding the bundle. The script creates an icon set with sips, packs it with iconutil, signs the extension before the app and runs strict signature verification.
