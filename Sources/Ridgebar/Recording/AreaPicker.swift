import ScreenCaptureKit
import SwiftUI

final class SelectionWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

final class SelectionView: NSView {
    var start: NSPoint?
    var current: NSPoint?
    var onDone: ((CGRect?) -> Void)?
    var selection: CGRect? {
        guard let a = start, let b = current else { return nil }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseDown(with e: NSEvent) {
        start = convert(e.locationInWindow, from: nil)
        current = start
        needsDisplay = true
    }
    override func mouseDragged(with e: NSEvent) {
        current = convert(e.locationInWindow, from: nil)
        needsDisplay = true
    }
    override func mouseUp(with e: NSEvent) {
        current = convert(e.locationInWindow, from: nil)
        if let r = selection, r.width > 20, r.height > 20 {
            onDone?(r.intersection(bounds))
        } else {
            start = nil
            current = nil
            needsDisplay = true
        }
    }
    override func keyDown(with e: NSEvent) { if e.keyCode == 53 { onDone?(nil) } }  // Esc
    override func draw(_ dirty: NSRect) {
        NSColor.black.withAlphaComponent(0.45).setFill()
        bounds.fill()
        let hint = L("Select an area to record · Esc to cancel") as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor.white,
        ]
        if let r = selection {
            NSColor.clear.setFill()
            r.fill(using: .copy)
            NSColor(Color.accentColor).setStroke()
            let p = NSBezierPath(rect: r.insetBy(dx: -1, dy: -1))
            p.lineWidth = 2
            p.stroke()
            let label = "\(Int(r.width)) × \(Int(r.height))" as NSString
            let la: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            let sz = label.size(withAttributes: la)
            let box = NSRect(
                x: r.maxX - sz.width - 14, y: r.minY - sz.height - 12, width: sz.width + 12, height: sz.height + 6)
            NSColor.black.withAlphaComponent(0.75).setFill()
            NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
            label.draw(at: NSPoint(x: box.minX + 6, y: box.minY + 3), withAttributes: la)
        } else {
            let sz = hint.size(withAttributes: attrs)
            hint.draw(
                at: NSPoint(x: bounds.midX - sz.width / 2, y: bounds.midY - sz.height / 2), withAttributes: attrs)
        }
    }
}

@MainActor enum AreaPicker {
    static var window: SelectionWindow?
    /// Calls back with the chosen rect in global coordinates, or nil when cancelled.
    static func pick(on screen: NSScreen, done: @escaping (CGRect?) -> Void) {
        let w = SelectionWindow(
            contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .screenSaver
        w.backgroundColor = .clear
        w.isOpaque = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let v = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
        v.onDone = { r in
            w.contentView = nil
            w.orderOut(nil)
            window = nil
            done(r.map { $0.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) })
        }
        w.contentView = v
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(v)
        window = w
    }
}
