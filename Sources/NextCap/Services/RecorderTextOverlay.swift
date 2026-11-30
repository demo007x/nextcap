// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Standalone adaptation: only the nine-place anchor grid survives from the
// recorder's text overlay; the screenshot watermark shares it so both editors
// mean the same thing by a placement.

import CoreGraphics

struct RecorderTextOverlay: Codable, Equatable {
    enum Anchor: String, Codable, CaseIterable {
        case topLeading, top, topTrailing
        case leading, center, trailing
        case bottomLeading, bottom, bottomTrailing

        /// Where the text sits, 0...1 with a top-left origin, before the
        /// margin is taken off.
        var unitPoint: CGPoint {
            switch self {
            case .topLeading: return CGPoint(x: 0, y: 0)
            case .top: return CGPoint(x: 0.5, y: 0)
            case .topTrailing: return CGPoint(x: 1, y: 0)
            case .leading: return CGPoint(x: 0, y: 0.5)
            case .center: return CGPoint(x: 0.5, y: 0.5)
            case .trailing: return CGPoint(x: 1, y: 0.5)
            case .bottomLeading: return CGPoint(x: 0, y: 1)
            case .bottom: return CGPoint(x: 0.5, y: 1)
            case .bottomTrailing: return CGPoint(x: 1, y: 1)
            }
        }

        /// Where something of `contentSize` sits on the canvas, in Core
        /// Image's bottom-left space, with a margin off every edge it touches.
        /// Captions and pictures place the same way, so the nine places mean
        /// the same thing whatever is put in them.
        func origin(of contentSize: CGSize, in canvas: CGSize) -> CGPoint {
            let margin = min(canvas.width, canvas.height) * 0.05
            let point = unitPoint
            let x = margin + (canvas.width - contentSize.width - margin * 2) * point.x
            // The anchor counts down from the top, the way the screen does.
            let topY = margin + (canvas.height - contentSize.height - margin * 2) * point.y
            return CGPoint(x: x, y: canvas.height - topY - contentSize.height)
        }
    }
}
