// Hide other apps' menu bar icons behind a "‹/›" arrow; a click on Ridgebar or the arrow shows them.
//
// How it works (no private API, no extra permissions): Ridgebar adds two status items, an
// always-visible arrow and, only while collapsed, an invisible spacer just left of it. The spacer is
// so wide that every status item to its LEFT is pushed off the screen; expanded, it is removed (a
// 0 pt item still takes the menu bar's padding) and those items are back in their real place, so clicking them opens their own menus as usual. Users move
// icons left of the arrow with ⌘-drag. The spacer idea is the one Hidden Bar (MIT, dwarvesf/hidden)
// uses; see NOTICE.
// This feature depends on the system menu bar layout.
import AppKit
import SwiftUI

@MainActor final class HiddenItemsController: ObservableObject {
    var showSettings: () -> Void = {}

    /// apps that move menu bar items themselves; two managers fight over the same items
    static let conflicting: [(bundle: String, name: String)] = [
        ("com.jordanbaird.Ice", "Ice"),
        ("com.stonerl.Thaw", "Thaw"),
        ("com.surteesstudios.Bartender", "Bartender"),
        ("com.dwarvesv.minimalbar", "Hidden Bar"),
        ("com.mortennn.Dozer", "Dozer"),
    ]
    /// 0 = never
    static let delays = [5, 10, 20, 30, 60, 0]
    static let toggleLength: CGFloat = 14
    /// where AppKit keeps the items' places in the menu bar (set by autosaveName); larger = further left
    static let togglePosKey = "NSStatusItem Preferred Position RidgebarDivider"
    static let spacerPosKey = "NSStatusItem Preferred Position RidgebarSpacer"

    @Published var enabled = UserDefaults.standard.bool(forKey: "hideIcons") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "hideIcons")
            refresh()
        }
    }
    @Published var delay = UserDefaults.standard.object(forKey: "hideIconsDelay") as? Int ?? 10 {
        didSet { UserDefaults.standard.set(delay, forKey: "hideIconsDelay") }
    }
    /// names of running menu bar managers; non-empty = the feature stays off
    @Published private(set) var conflict: [String] = []
    /// the toggle sits right of Ridgebar: collapsing would hide Ridgebar itself
    @Published fileprivate(set) var wrongOrder = false
    @Published private(set) var expanded = true
    /// shown with the arrow: stays open until the arrow is clicked again (no auto-hide)
    private var pinned = false

    private weak var main: NSStatusItem?
    /// always visible arrow: › icons hidden, ‹ icons shown
    private var toggleItem: NSStatusItem?
    /// invisible, left of the toggle, only while hidden: wider than the screen
    private var spacer: NSStatusItem?
    private var lastActivity = Date()
    private var timer: Timer?
    private var menuObservers: [NSObjectProtocol] = []
    private var screenObserver: NSObjectProtocol?
    private var appsObservation: NSKeyValueObservation?
    private var clickMonitor: Any?
    /// the user clicked a shown icon: its menu or panel is probably open
    private var interactingSince: Date?
    /// some app is tracking a menu (HIToolbox broadcasts this to every process)
    private var menuTracking = false
    private var warnedOrder = false
    /// true while the settings window is open: icons stay visible so they can be arranged
    var arranging = false { didSet { if arranging { expand() } else { touch() } } }
    var isPopoverShown: () -> Bool = { false }

    /// the feature is on and working (enabled, no conflicting app)
    var active: Bool { toggleItem != nil }

    func attach(main: NSStatusItem, isPopoverShown: @escaping () -> Bool) {
        self.main = main
        self.isPopoverShown = isPopoverShown
        refresh()
    }

    private func startMonitoring() {
        // KVO sees every launch and quit, including menu-bar-only (LSUIElement) apps like Ice or Bartender
        appsObservation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard self?.appsObservation != nil else { return }
                self?.refresh()
            }
        }
        // Without Screen Recording, macOS hides other apps' windows from CGWindowList, so a menu or panel
        // opened from a shown icon is noticed through the click that opened it and HIToolbox's menu
        // tracking broadcasts instead. Global mouse monitors need no permission.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] _ in
            self?.globalClick()
        }
        let dnc = DistributedNotificationCenter.default()
        menuObservers.append(
            dnc.addObserver(
                forName: .init("com.apple.HIToolbox.beginMenuTrackingNotification"), object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.menuTracking = true }
            })
        menuObservers.append(
            dnc.addObserver(
                forName: .init("com.apple.HIToolbox.endMenuTrackingNotification"), object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.menuTracking = false
                    self?.touch()
                }
            })
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyLength() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        appsObservation?.invalidate()
        appsObservation = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        for token in menuObservers { DistributedNotificationCenter.default().removeObserver(token) }
        menuObservers.removeAll()
        menuTracking = false
        interactingSince = nil
        pinned = false
    }

    // MARK: state

    /// create or remove the two items to match the setting and the running apps.
    /// Left to right: [hidden icons] [spacer] [toggle ‹/›] [shown icons] [Ridgebar]
    func refresh() {
        let monitoring = enabled && main != nil
        if monitoring && appsObservation == nil { startMonitoring() }
        if !monitoring && appsObservation != nil { stop() }
        let conflicts = monitoring ? runningConflicts() : []
        if conflicts != conflict { conflict = conflicts }
        let want = monitoring && conflicts.isEmpty
        if want, toggleItem == nil {
            let ud = UserDefaults.standard
            // macOS forgets an item's position when it is removed; put back the one saved below.
            // The toggle keeps the old single divider's name, so an existing layout carries over.
            if ud.object(forKey: Self.togglePosKey) == nil,
                let saved = ud.object(forKey: "hideIconsDividerPosition")
            {
                ud.set(saved, forKey: Self.togglePosKey)
            }
            let t = NSStatusBar.system.statusItem(withLength: Self.toggleLength)
            t.autosaveName = "RidgebarDivider"
            t.behavior = []  // not removable by dragging out
            if let b = t.button {
                b.target = self
                b.action = #selector(toggleClicked)
                b.setAccessibilityLabel(L("Show or hide the icons left of this arrow"))
                b.toolTip = L(
                    "Icons left of this arrow are hidden. Click to show or hide them, right-click for settings.")
                b.sendAction(on: [.leftMouseUp, .rightMouseUp])
            }
            toggleItem = t
            expanded = true
            touch()
            startTimer()
            applyLength()
        } else if !want, let t = toggleItem {
            if let pos = UserDefaults.standard.object(forKey: Self.togglePosKey) {
                UserDefaults.standard.set(pos, forKey: "hideIconsDividerPosition")
            }
            if let s = spacer { NSStatusBar.system.removeStatusItem(s) }
            NSStatusBar.system.removeStatusItem(t)
            toggleItem = nil
            spacer = nil
            expanded = true
            pinned = false
            interactingSince = nil
            wrongOrder = false
            timer?.invalidate()
            timer = nil
        }
    }

    /// the spacer goes right next to the toggle, on its left: a preferred position (distance from the
    /// screen's right edge) one point further left. macOS saves the toggle's position once it has been
    /// placed or ⌘-dragged; before that it is read from where the toggle is drawn.
    private func makeSpacer() {
        let ud = UserDefaults.standard
        var pos = ud.object(forKey: Self.togglePosKey) as? Double
        if pos == nil, let tw = toggleItem?.button?.window, let scr = tw.screen {
            pos = Double(scr.frame.maxX - tw.frame.maxX)
        }
        if let pos {
            ud.set(pos + 1, forKey: Self.spacerPosKey)
        } else {
            ud.removeObject(forKey: Self.spacerPosKey)
        }
        let s = NSStatusBar.system.statusItem(withLength: 0)
        s.autosaveName = "RidgebarSpacer"
        s.behavior = []
        s.button?.setAccessibilityElement(false)
        spacer = s
    }

    func runningConflicts() -> [String] {
        let apps = NSWorkspace.shared.runningApplications.map {
            (bundle: $0.bundleIdentifier ?? "", name: $0.localizedName ?? "")
        }
        var out: [String] = []
        for c in Self.conflicting
        where apps.contains(where: {
            $0.bundle == c.bundle || $0.bundle.hasPrefix(c.bundle + ".")
                || $0.name == c.name || (c.name == "Bartender" && $0.name.hasPrefix("Bartender "))
        }) { out.append(c.name) }
        return out
    }

    // MARK: expand / collapse

    func expand() {
        guard toggleItem != nil else { return }
        touch()
        guard !expanded else { return }
        expanded = true
        startTimer()
        applyLength()
    }
    func collapse() {
        guard toggleItem != nil, !arranging else { return }
        checkOrder()
        if wrongOrder {
            expand()
            warnOrderOnce()
            return
        }
        expanded = false
        timer?.invalidate()
        timer = nil
        pinned = false
        interactingSince = nil
        applyLength()
    }
    func toggle() { expanded ? collapse() : expand() }
    /// restart the auto-hide countdown
    func touch() { lastActivity = Date() }

    @objc private func toggleClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showSettings()
            return
        }
        if expanded {
            collapse()
        } else {
            expand()
            pinned = true
        }
    }

    private func applyLength() {
        guard let t = toggleItem, let b = t.button else { return }
        if expanded {
            if let s = spacer {
                NSStatusBar.system.removeStatusItem(s)
                spacer = nil
            }
        } else {
            // created next to the toggle each time, so it follows wherever the toggle was ⌘-dragged.
            // Wider than any screen, so everything left of it is pushed out of view;
            // 10 000 pt is the largest length macOS accepts for a status item.
            if spacer == nil { makeSpacer() }
            let widest = NSScreen.screens.map(\.frame.width).max() ?? 2000
            spacer?.length = max(500, min(widest * 2, 10_000))
        }
        // the toggle never moves away: › = icons hidden (click to show), ‹ = shown (click to hide)
        t.length = Self.toggleLength
        let cfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        let img = NSImage(
            systemSymbolName: expanded ? "chevron.left" : "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        img?.isTemplate = true
        b.image = img
        b.imagePosition = .imageOnly
        b.title = ""
    }

    /// the toggle (and the spacer on its left) must be left of Ridgebar; all live on one menu bar
    private func checkOrder() {
        guard let tw = toggleItem?.button?.window, let mw = main?.button?.window else {
            wrongOrder = false
            return
        }
        let invalid = tw.frame.minX > mw.frame.minX
        if wrongOrder != invalid { wrongOrder = invalid }
    }
    func recheckOrder() { if toggleItem != nil, expanded { checkOrder() } }

    private func warnOrderOnce() {
        if warnedOrder { return }
        warnedOrder = true
        showSettings()
    }

    // MARK: auto-hide

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated { self.tick() }
        }
    }
    private func tick() {
        guard toggleItem != nil else { return }
        if expanded { checkOrder() }
        guard expanded, !pinned, delay > 0 else { return }
        if isBusy() {
            touch()
            return
        }
        if Date().timeIntervalSince(lastActivity) >= Double(delay) { collapse() }
    }

    /// a click left of the arrow (on a shown icon) marks the menu bar as in use until a click elsewhere
    private func globalClick() {
        guard toggleItem != nil, expanded else { return }
        let p = NSEvent.mouseLocation
        guard let s = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }) else { return }
        let inBar = p.y >= s.frame.maxY - menuBarHeight(s)
        if inBar, let dx = toggleItem?.button?.window?.frame.minX, p.x < dx {
            interactingSince = Date()
        } else if !inBar {
            interactingSince = nil  // clicked away: the shown icon's panel closes
        }
        touch()
    }

    /// something in the menu bar is in use: our popover, a menu opened from it, the mouse on it
    private func isBusy() -> Bool {
        if arranging || isPopoverShown() || menuTracking || NSEvent.pressedMouseButtons != 0 { return true }
        // a panel opened from a shown icon closes on a click elsewhere; give up after 2 minutes (Esc, no click)
        if let t = interactingSince {
            if Date().timeIntervalSince(t) < 120 { return true }
            interactingSince = nil
        }
        let mouse = NSEvent.mouseLocation
        if let s = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }),
            mouse.y >= s.frame.maxY - menuBarHeight(s)
        {
            return true
        }
        return foreignMenuOpen()
    }

    private func menuBarHeight(_ s: NSScreen) -> CGFloat {
        let h = s.frame.maxY - s.visibleFrame.maxY
        return h > 0 ? h : NSStatusBar.system.thickness  // auto-hidden menu bar: visibleFrame reaches the top
    }

    /// a menu or a status-item panel of another app is on screen. Only works when Ridgebar has the
    /// Screen Recording permission (it does for the recorder); without it the list holds system windows only.
    private func foreignMenuOpen() -> Bool {
        guard
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let statusLevel = Int(CGWindowLevelForKey(.statusWindow))
        let barH = (NSScreen.screens.first.map(menuBarHeight) ?? 24) + 6
        for w in list {
            guard let pid = w[kCGWindowOwnerPID as String] as? Int32, pid != me,
                let layer = w[kCGWindowLayer as String] as? Int,
                let bd = w[kCGWindowBounds as String] as? NSDictionary,
                let r = CGRect(dictionaryRepresentation: bd)
            else { continue }
            if layer == menuLevel && r.height > 4 { return true }
            // status-item popovers and panels: above normal windows, hanging from the menu bar
            if layer >= statusLevel && layer != Int(CGWindowLevelForKey(.mainMenuWindow))
                && r.minY <= barH && r.height > barH + 20 && r.width < 1200
            {
                return true
            }
        }
        return false
    }

    // MARK: environment notes

    var hasNotch: Bool { NSScreen.screens.contains { $0.safeAreaInsets.top > 0 } }
    var menuBarAutoHides: Bool { UserDefaults.standard.bool(forKey: "_HIHideMenuBar") }
    var isMacOS27OrLater: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 }
}
