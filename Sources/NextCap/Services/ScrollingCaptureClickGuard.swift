// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreGraphics

/// Swallows mouse clicks inside a scrolling capture's region while leaving the
/// wheel alone when the page is frontmost. When the inline editor left
/// NextCap in front, wheel events inside the region are forwarded to the
/// page's process instead, so it scrolls as if the pointer passed through.
/// An active session event tap, so it needs Accessibility; without it nothing
/// is installed and clicks pass as before.
final class ScrollingCaptureClickGuard {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var regionCG: CGRect = .zero
    private var scrollTargetPID: pid_t?
    private let guideWindowNumber: () -> CGWindowID?

    init(guideWindowNumber: @escaping () -> CGWindowID?) {
        self.guideWindowNumber = guideWindowNumber
    }

    /// The region is in Cocoa (bottom-up) points; the events carry the
    /// window server's top-down display coordinates.
    func start(over region: CGRect, scrollTargetPID: pid_t?) {
        // #region debug-point C:tap-start
        InlineScrollWheelDebug.report("ScrollingCaptureClickGuard.start", hypothesis: "C",
                                      "tap start requested", data: [
            "accessibility": Permissions.shared.accessibility,
            "screenAvailable": NSScreen.screens.first != nil,
            "region": "\(region)", "targetPID": scrollTargetPID as Any,
            "frontmostPID": NSWorkspace.shared.frontmostApplication?.processIdentifier as Any])
        // #endregion
        guard tap == nil,
              Permissions.shared.accessibility,
              let main = NSScreen.screens.first
        else { return }
        self.scrollTargetPID = scrollTargetPID
        regionCG = CGRect(x: region.minX,
                          y: main.frame.maxY - region.maxY,
                          width: region.width,
                          height: region.height)
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp,
                                    .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .scrollWheel]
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
        else {
            // #region debug-point C:tap-create-failed
            InlineScrollWheelDebug.report("ScrollingCaptureClickGuard.start", hypothesis: "C",
                                          "tap create failed", data: [
                "targetPID": scrollTargetPID as Any,
                "frontmostPID": NSWorkspace.shared.frontmostApplication?.processIdentifier as Any])
            // #endregion
            return
        }
        // #region debug-point C:tap-created
        InlineScrollWheelDebug.report("ScrollingCaptureClickGuard.start", hypothesis: "C",
                                      "tap created", data: [
            "regionCG": "\(regionCG)", "targetPID": scrollTargetPID as Any,
            "frontmostPID": NSWorkspace.shared.frontmostApplication?.processIdentifier as Any])
        // #endregion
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
        scrollTargetPID = nil
    }

    /// Forward only when the wheel is over the selected page and that page is
    /// not already frontmost; otherwise the system's own routing works.
    static func forwardsScroll(isSynthetic: Bool,
                               inRegion: Bool,
                               targetPID: pid_t?,
                               frontmostPID: pid_t?) -> Bool {
        guard let targetPID, !isSynthetic, inRegion else { return false }
        return frontmostPID != targetPID
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        // A tap the system switched off (timeout or fast user input) must be
        // switched back on, or every click would sail into the page.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        if type == .scrollWheel {
            return handleScroll(event)
        }
        let point = event.location
        guard regionCG.contains(point) else { return pass }
        // The session's own controls — the HUD above all — keep their clicks.
        if ownsInteractiveWindow(at: point) { return pass }
        return nil
    }

    private func handleScroll(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        let pid = scrollTargetPID
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let synthetic = event.getIntegerValueField(.eventSourceUserData)
            == ScrollWheelSupport.syntheticTag
        let inRegion = regionCG.contains(event.location)
        let forwards = Self.forwardsScroll(isSynthetic: synthetic,
                                           inRegion: inRegion,
                                           targetPID: pid,
                                           frontmostPID: frontmostPID)
        // #region debug-point B:scroll-received
        InlineScrollWheelDebug.report("ScrollingCaptureClickGuard.handleScroll", hypothesis: "B",
                                      "scroll received", data: [
            "location": "\(event.location)", "delta1": event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
            "delta2": event.getIntegerValueField(.scrollWheelEventDeltaAxis2),
            "sourceTag": event.getIntegerValueField(.eventSourceUserData),
            "sourcePID": event.getIntegerValueField(.eventSourceUnixProcessID),
            "targetField": event.getIntegerValueField(.eventTargetUnixProcessID),
            "targetPID": pid as Any, "frontmostPID": frontmostPID as Any,
            "inRegion": inRegion, "synthetic": synthetic, "forwards": forwards,
            "regionCG": "\(regionCG)", "windowsAtPoint": InlineScrollWheelDebug.windows(at: event.location)])
        // #endregion
        guard let pid else { return pass }
        guard Self.forwardsScroll(isSynthetic: synthetic,
                                  inRegion: inRegion,
                                  targetPID: pid,
                                  frontmostPID: frontmostPID)
        else { return pass }
        guard let copy = event.copy() else {
            // #region debug-point C:scroll-copy-failed
            InlineScrollWheelDebug.report("ScrollingCaptureClickGuard.handleScroll", hypothesis: "C",
                                          "scroll copy failed", data: ["targetPID": pid])
            // #endregion
            return pass
        }
        copy.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(pid))
        copy.setIntegerValueField(.eventSourceUserData,
                                  value: ScrollWheelSupport.syntheticTag)
        copy.setIntegerValueField(.eventSourceUnixProcessID,
                                  value: Int64(ProcessInfo.processInfo.processIdentifier))
        // #region debug-point C:scroll-forward
        InlineScrollWheelDebug.report("ScrollingCaptureClickGuard.handleScroll", hypothesis: "C",
                                      "forwarding scroll", data: [
            "location": "\(copy.location)", "targetPID": pid,
            "sourcePID": copy.getIntegerValueField(.eventSourceUnixProcessID)])
        // #endregion
        copy.post(tap: .cgSessionEventTap)
        // Consume the original so the page does not scroll twice when the
        // system also delivers it to the inactive window.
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
