// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Standalone adaptation: the two window-identity helpers the capture engine
// borrows from the switcher feature, plus its coverage check.

import ApplicationServices
import CoreGraphics
import Foundation

/// Resolves an Accessibility window element to its WindowServer id.
/// Exported by ApplicationServices and SkyLight / HIServices; used by macOS window switchers.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement,
                                   _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

enum AXWindowResolver {
    static func windowID(for element: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        guard _AXUIElementGetWindow(element, &id) == .success, id != 0 else { return id == 0 ? nil : id }
        return id
    }
}

enum SwitcherSupport {
    /// How far a capture's aspect may drift from the window's before the
    /// capture counts as clipped or padded rather than whole.
    static let captureCoverageTolerance = 0.08

    /// Whether a window-server capture plausibly shows the whole window:
    /// the capture covers the window when its aspect matches within
    /// tolerance, so a partial capture or letterboxed one is refused.
    static func captureCoversWindow(imageWidth: Int,
                                    imageHeight: Int,
                                    windowSize: CGSize,
                                    tolerance: Double = captureCoverageTolerance) -> Bool {
        guard windowSize.width.isFinite, windowSize.height.isFinite,
              windowSize.width > 1, windowSize.height > 1
        else { return true }
        let horizontal = Double(imageWidth) / Double(windowSize.width)
        let vertical = Double(imageHeight) / Double(windowSize.height)
        guard horizontal > 0, vertical > 0 else { return true }
        return max(horizontal, vertical) / min(horizontal, vertical) <= 1 + tolerance
    }
}
