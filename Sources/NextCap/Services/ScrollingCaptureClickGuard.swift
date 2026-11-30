// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreGraphics

/// Swallows mouse clicks inside a scrolling capture's region while leaving
/// the wheel completely alone: the page keeps scrolling natively, but a
/// stray click can neither land on it nor hand keyboard focus away from the
/// session. An active session event tap, so it needs Accessibility; without
/// it nothing is installed and clicks pass as before.
final class ScrollingCaptureClickGuard {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var regionCG: CGRect = .zero
    private let guideWindowNumber: () -> CGWindowID?

    init(guideWindowNumber: @escaping () -> CGWindowID?) {
        self.guideWindowNumber = guideWindowNumber
    }

    /// The region is in Cocoa (bottom-up) points; the events carry the
    /// window server's top-down display coordinates.
    func start(over region: CGRect) {
        guard tap == nil,
              Permissions.shared.accessibility,
              let main = NSScreen.screens.first
        else { return }
        regionCG = CGRect(x: region.minX,
                          y: main.frame.maxY - region.maxY,
                          width: region.width,
                          height: region.height)
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp,
                                    .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let guardObject = Unmanaged<ScrollingCaptureClickGuard>
                    .fromOpaque(refcon).takeUnretainedValue()
                return guardObject.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        source = nil
        tap = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        // A tap the system switched off (timeout or fast user input) must be
        // switched back on, or every click would sail into the page.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        let point = event.location
        guard regionCG.contains(point) else { return pass }
        // The session's own controls — the HUD above all — keep their clicks.
        if ownsInteractiveWindow(at: point) { return pass }
        return nil
    }

    /// Whether the window a click would land on belongs to this process,
    /// ignoring the full-screen dim guide that is only a backdrop.
    private func ownsInteractiveWindow(at point: CGPoint) -> Bool {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return true }
        let guide = guideWindowNumber()
        for entry in windows {
            guard let number = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  number != guide,
                  let bounds = entry[kCGWindowBounds as String] as? [String: CGFloat]
            else { continue }
            if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha <= 0.01 { continue }
            let frame = CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0,
                               width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
            guard frame.contains(point) else { continue }
            let owner = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            return owner == getpid()
        }
        // Nothing under the point: a click there would fall to the desktop.
        return false
    }
}
