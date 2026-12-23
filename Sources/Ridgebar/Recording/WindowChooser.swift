import ScreenCaptureKit
import SwiftUI

struct WindowItem: Identifiable {
    let id: CGWindowID
    let app: String
    let title: String
    let icon: NSImage?
    /// AppKit coordinates
    let frame: CGRect
    var thumb: NSImage?
}

@MainActor final class WindowChooserModel: ObservableObject {
    @Published var items: [WindowItem] = []
    @Published var selected: CGWindowID?
    @Published var loading = true

    func load() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        // CGWindowList is ordered front to back; ScreenCaptureKit's list is not
        let order =
            ((CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? [])
            .compactMap { $0[kCGWindowNumber as String] as? Int }
        let rank = Dictionary(
            order.enumerated().map { (CGWindowID($0.element), $0.offset) }, uniquingKeysWith: { a, _ in a })
        let me = ProcessInfo.processInfo.processIdentifier
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let wins = content.windows
            .filter { w in
                guard let app = w.owningApplication, app.processID != me, w.windowLayer == 0, w.isOnScreen,
                    w.frame.width >= 120, w.frame.height >= 80
                else { return false }
                return !["com.apple.dock", "com.apple.controlcenter", "com.apple.WindowManager"].contains(
                    app.bundleIdentifier)
            }
            .sorted { (rank[$0.windowID] ?? .max) < (rank[$1.windowID] ?? .max) }
        items = wins.map { w in
            let app = w.owningApplication
            let icon = NSRunningApplication(processIdentifier: app?.processID ?? 0)?.icon
            let f = w.frame
            return WindowItem(
                id: w.windowID, app: app?.applicationName ?? "", title: w.title ?? "", icon: icon,
                frame: CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height))
        }
        selected = items.first?.id
        loading = false
        // previews arrive one by one; a failed one keeps the app icon
        for w in wins {
            try Task.checkCancellation()
            let filter = SCContentFilter(desktopIndependentWindow: w)
            let cfg = SCStreamConfiguration()
            let k = 440 / max(w.frame.width, w.frame.height)
            cfg.width = even(w.frame.width * k)
            cfg.height = even(w.frame.height * k)
            cfg.showsCursor = false
            guard let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg),
                let i = items.firstIndex(where: { $0.id == w.windowID })
            else { continue }
            items[i].thumb = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
        }
    }
}

@MainActor enum WindowChooser {
    private static var loading: Task<Void, Never>?
    private static var window: NSWindow?
    private static var done: ((WindowItem?) -> Void)?
    private static var closeObserver: NSObjectProtocol?

    @MainActor static func show(onError: @escaping (Error) -> Void, done: @escaping (WindowItem?) -> Void) {
        close(with: nil)
        self.done = done
        let model = WindowChooserModel()
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = L("Record a window")
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(Color(white: 0.095))
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        w.contentView = NSHostingView(
            rootView: WindowChooserView(
                model: model,
                onPick: { item in close(with: item) }, onCancel: { close(with: nil) }))
        let screen =
            NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let vf = screen?.visibleFrame { w.setFrameOrigin(NSPoint(x: vf.midX - 360, y: vf.midY - 260)) }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: w, queue: .main
        ) { _ in
            MainActor.assumeIsolated { finish(nil) }  // the red close button = cancel
        }
        window = w
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        loading = Task { @MainActor in
            do {
                try await model.load()
            } catch {
                guard !Task.isCancelled else { return }
                close(with: nil)
                onError(error)
            }
        }
    }

    @MainActor private static func close(with item: WindowItem?) {
        guard let w = window else { return }
        if let o = closeObserver {
            NotificationCenter.default.removeObserver(o)
            closeObserver = nil
        }
        window = nil
        w.orderOut(nil)
        w.close()
        finish(item)
    }

    @MainActor private static func finish(_ item: WindowItem?) {
        if let o = closeObserver {
            NotificationCenter.default.removeObserver(o)
            closeObserver = nil
        }
        window = nil
        loading?.cancel()
        loading = nil
        let d = done
        done = nil
        d?(item)
    }
}

struct WindowChooserView: View {
    @ObservedObject var model: WindowChooserModel
    let onPick: (WindowItem) -> Void
    let onCancel: () -> Void

    private let columns = [GridItem(.adaptive(minimum: 200, maximum: 240), spacing: 14)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Which window to record?")).font(.system(size: 17, weight: .semibold)).foregroundStyle(
                    Color.primary)
                Text(L("Only this window gets into the video, even if other windows cover it or it moves."))
                    .font(.system(size: 12)).foregroundStyle(Color.secondary)
            }
            .padding(.horizontal, 22).padding(.top, 34).padding(.bottom, 14)

            ScrollView {
                if model.loading {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 60)
                } else if model.items.isEmpty {
                    Text(L("No windows to record")).font(.system(size: 13)).foregroundStyle(Color.secondary)
                        .frame(maxWidth: .infinity).padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(model.items) { item in
                            card(item)
                                .onTapGesture(count: 2) { onPick(item) }
                                .onTapGesture { model.selected = item.id }
                        }
                    }
                    .padding(.horizontal, 22).padding(.bottom, 16)
                }
            }

            HStack(spacing: 10) {
                Text(L("Double-click a window to start right away")).font(.system(size: 11)).foregroundStyle(
                    Color.secondary)
                Spacer()
                Button(L("Cancel"), action: onCancel).keyboardShortcut(.cancelAction)
                Button {
                    if let item = model.items.first(where: { $0.id == model.selected }) { onPick(item) }
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(.white).frame(width: 8, height: 8)
                        Text(L("Start recording")).font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Capsule().fill(model.selected == nil ? Color.gray : Color.accentColor))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .disabled(model.selected == nil)
            }
            .padding(.horizontal, 22).padding(.vertical, 14)
            .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1) }
        }
        .frame(width: 720, height: 520)
        .background(Color(white: 0.095))
    }

    func card(_ item: WindowItem) -> some View {
        let on = model.selected == item.id
        return VStack(alignment: .leading, spacing: 7) {
            ZStack {
                Rectangle().fill(Color.white.opacity(0.08))
                if let t = item.thumb {
                    Image(nsImage: t).resizable().aspectRatio(contentMode: .fit).padding(6)
                } else if let i = item.icon {
                    Image(nsImage: i).resizable().frame(width: 44, height: 44).opacity(0.8)
                }
            }
            .frame(height: 128)
            HStack(spacing: 6) {
                if let i = item.icon { Image(nsImage: i).resizable().frame(width: 16, height: 16) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.app).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.primary)
                        .lineLimit(1)
                    if !item.title.isEmpty, item.title != item.app {
                        Text(item.title).font(.system(size: 11)).foregroundStyle(Color.secondary).lineLimit(1)
                    }
                }
            }
        }
        .padding(8)
        .background(on ? Color.accentColor.opacity(0.10) : Color.clear)
        .overlay(
            RoundedRectangle(cornerRadius: 6).strokeBorder(
                on ? Color.accentColor : Color.white.opacity(0.22), lineWidth: on ? 2 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }
}
