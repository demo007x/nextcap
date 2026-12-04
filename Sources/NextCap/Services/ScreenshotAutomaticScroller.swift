// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreGraphics

/// Sends small downward steps to the window selected at capture start. The
/// target stays fixed even if the pointer moves onto the capture controls.
final class ScreenshotAutomaticScroller: ScreenshotScrollingCapture.AutomaticScroller {
    private let windowID: CGWindowID
    private let processID: pid_t
    private let bounds: CGRect
    private let point: CGPoint
    private let step: Int32

    init?(region: RecorderSupport.Region, hideNextCapWindows: Bool,
          protectedWindowIDs: Set<CGWindowID>) {
        guard let target = Self.targetWindow(
            region: region,
            hideNextCapWindows: hideNextCapWindows,
            protectedWindowIDs: protectedWindowIDs) else { return nil }
        windowID = target.id
        processID = target.pid
        bounds = target.bounds
        point = target.point
        step = Int32(min(160, max(1, region.anchorRect.height * 0.15)))
    }

    /// The page a scrolling capture should scroll. The inline editor re-runs a
    /// scrolling capture while its own window still covers the region, so the
    /// plain hit test lands on NextCap; look past our windows there. The same
    /// target is activated by the caller so manual wheel events reach the page
    /// even though the editor left NextCap frontmost.
    static func targetWindow(region: RecorderSupport.Region,
                             hideNextCapWindows: Bool,
                             protectedWindowIDs: Set<CGWindowID>)
        -> (id: CGWindowID, pid: pid_t, bounds: CGRect, point: CGPoint)? {
        guard let mainHeight = NSScreen.screens.first?.frame.maxY else { return nil }
        let point = CGPoint(x: region.anchorRect.midX, y: mainHeight - region.anchorRect.midY)
        let pickable = ScreenshotCaptureEngine.pickableWindows(
            hideNextCapWindows: hideNextCapWindows, protectedWindowIDs: protectedWindowIDs)
        let hit = WindowServerSupport.receivingWindow(at: point)
        let windows = WindowServerSupport.onScreenWindowInfo()
        let targetID = targetWindowID(
            hit: hit,
            pickableIDs: Set(pickable.map(\.id)),
            windows: windows,
            point: point,
            ownProcessID: Int32(ProcessInfo.processInfo.processIdentifier))
        guard let id = targetID,
              region.windowID == nil || region.windowID == id,
              let target = pickable.first(where: { $0.id == id && $0.bounds.contains(point) }),
              let pid = WindowServerSupport.ownerProcessID(ofWindowID: id)
        else {
            // #region debug-point A:target-miss
            InlineScrollWheelDebug.report("ScreenshotAutomaticScroller.targetWindow", hypothesis: "A",
                                          "target miss", data: [
                "point": "\(point)", "hitID": hit as Any,
                "targetID": targetID as Any,
                "regionWindowID": region.windowID as Any,
                "pickable": pickable.map { ["id": $0.id, "bounds": "\($0.bounds)"] },
                "windowsAtPoint": InlineScrollWheelDebug.windows(at: point),
                "frontmostPID": NSWorkspace.shared.frontmostApplication?.processIdentifier as Any])
            // #endregion
            return nil
        }
        // #region debug-point A:target-selected
        InlineScrollWheelDebug.report("ScreenshotAutomaticScroller.targetWindow", hypothesis: "A",
                                      "target selected", data: [
            "point": "\(point)", "hitID": hit as Any, "targetID": id,
            "targetPID": pid, "bounds": "\(target.bounds)",
            "regionWindowID": region.windowID as Any,
            "pickable": pickable.map { ["id": $0.id, "bounds": "\($0.bounds)"] },
            "windowsAtPoint": InlineScrollWheelDebug.windows(at: point),
            "frontmostPID": NSWorkspace.shared.frontmostApplication?.processIdentifier as Any])
        // #endregion
        return (id, pid, target.bounds, point)
    }

    /// The window the capture should scroll. The hit test wins when it lands
    /// on a pickable window; otherwise scan past NextCap's own editor window.
    static func targetWindowID(hit: CGWindowID?,
                               pickableIDs: Set<CGWindowID>,
                               windows: [[String: Any]],
                               point: CGPoint,
                               ownProcessID: pid_t) -> CGWindowID? {
        if let hit, pickableIDs.contains(hit) { return hit }
        return WindowServerSupport.windowCandidate(
            in: windows,
            at: point,
            ownProcessID: ownProcessID,
            pidIsEligible: { _ in true })?.windowID
    }

    func isCurrent() -> Bool {
        guard WindowServerSupport.receivingWindow(at: point) == windowID,
              let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID)
                as? [[String: Any]] else { return false }
        return WindowServerSupport.ownerProcessID(ofWindowID: windowID, in: info) == processID
            && WindowServerSupport.frame(ofWindowID: windowID, in: info) == bounds
    }

    func scroll() -> Bool {
        guard CGPreflightPostEventAccess(), isCurrent(),
              let event = Self.scrollEvent(processID: processID,
                                           point: point, step: step)
        else { return false }
        // New wheel events need the window server's routing metadata. Direct
        // process delivery works for copied hardware events, but can leave a
        // newly created event without a destination window.
        event.post(tap: .cgSessionEventTap)
        return true
    }

    static func scrollEvent(processID: pid_t,
                            point: CGPoint, step: Int32) -> CGEvent? {
        guard step > 0,
              let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                  wheelCount: 1, wheel1: -step, wheel2: 0, wheel3: 0)
        else { return nil }
        event.location = point
        event.flags = []
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(processID))
        // Inversion and smoothing leave our tagged events alone as they pass
        // through the session stream to the selected app and position.
        event.setIntegerValueField(.eventSourceUserData, value: ScrollWheelSupport.syntheticTag)
        event.setIntegerValueField(.eventSourceUnixProcessID,
                                   value: Int64(ProcessInfo.processInfo.processIdentifier))
        return event
    }
}
