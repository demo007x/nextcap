// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Standalone adaptation: only the wheel-event tagging the scrolling capture
// needs survives from the smooth-scroll engine this file hosted in the
// original app.

import CoreGraphics

enum ScrollWheelSupport {
    /// Marks synthesized scroll events so detectors can tell apart the
    /// scrolling capture's own wheels from hardware ones.
    static let syntheticTag: Int64 = 0x564F5253 // "VORS"
}
