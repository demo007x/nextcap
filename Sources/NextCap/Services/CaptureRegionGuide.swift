// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Shared capture outline. It stays visible over the selected display while
/// allowing input through to the app, and callers exclude it from capture.
final class CaptureRegionGuide {
    private var panel: NSPanel?

    var windowNumber: Int? { panel?.windowNumber }

    /// Callers show the guide before preparing their capture filter so its
    /// window can be excluded from the resulting image or video.
    ///
    /// `backdrop` is the still the selection dim was showing. Painting it
    /// under the same dim keeps the masked area pixel-continuous at release;
    /// the hole stays clear so the page under it stays live and scrollable.
    func show(for region: RecorderSupport.Region, backdrop: CGImage? = nil) {
        guard panel == nil,
              let screen = NSScreen.screens.first(where: { $0.displayID == region.displayID })
        else { return }

        let selection = CGRect(x: region.anchorRect.minX - screen.frame.minX,
                               y: region.anchorRect.minY - screen.frame.minY,
                               width: region.anchorRect.width,
                               height: region.anchorRect.height)
            .intersection(CGRect(origin: .zero, size: screen.frame.size))
        guard selection.width >= 1, selection.height >= 1 else { return }

        let guide = RegionGuideView(frame: CGRect(origin: .zero, size: screen.frame.size),
                                    selection: selection,
                                    backdrop: backdrop)
        let panel = OverlayPanel(contentRect: screen.frame,
                                 styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered,
                                 defer: false)
        panel.contentView = guide
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = ScreenshotSupport.captureMaskLevel
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary,
                                    .stationary, .ignoresCycle]
        // Fill the backing store before the window is on screen: the
        // selection panels retire in this same call, and a mask that has not
        // drawn yet lets the undimmed desktop through for a frame — the full
        // screen flashes at the moment the mouse is released.
        guide.layoutSubtreeIfNeeded()
        panel.display()
        panel.animationBehavior = .none
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        // Transparent before leaving: a fade would stack this dim with the
        // mask that took over for the length of the fade.
        panel?.alphaValue = 0
        panel?.orderOut(nil)
        panel = nil
    }

    final class RegionGuideView: NSView {
        private let selection: CGRect
        private let backdrop: CGImage?

        init(frame frameRect: NSRect, selection: CGRect, backdrop: CGImage?) {
            self.selection = selection
            self.backdrop = backdrop
            super.init(frame: frameRect)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            if let backdrop {
                // The frozen still the selection dim was showing, under the
                // same dim: without it the release swaps the whole screen's
                // content from the frozen frame to the live desktop at once,
                // which reads as the screen flashing. Black first, so an
                // image that does not quite fill never leaks live pixels.
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.fill(bounds)
                context.draw(backdrop, in: bounds)
            }
            let chrome = ScreenshotSupport.CaptureRegionChrome.self
            let hole = CGPath(roundedRect: selection,
                              cornerWidth: chrome.cornerRadius,
                              cornerHeight: chrome.cornerRadius,
                              transform: nil)
            // The backdrop covers the whole view, so dimming only outside the
            // hole would leave its frozen pixels painted inside the opening.
            // Clear the rounded hole itself to reveal the live page beneath.
            context.saveGState()
            context.beginPath()
            context.addPath(hole)
            context.setBlendMode(.clear)
            context.fillPath()
            context.restoreGState()
            context.beginPath()
            context.addRect(bounds)
            context.addPath(hole)
            // The same black, the same rounded hole and the same glowing
            // stroke as the selection itself: releasing the mouse swaps the
            // panels for this guide without a pixel of the mask moving.
            context.setFillColor(CGColor(gray: 0,
                                         alpha: ScreenshotSupport.selectionDimBlack))
            context.fillPath(using: .evenOdd)

            let half = chrome.borderWidth / 2
            let frame = CGPath(roundedRect: selection.insetBy(dx: half, dy: half),
                               cornerWidth: chrome.cornerRadius,
                               cornerHeight: chrome.cornerRadius,
                               transform: nil)
            context.saveGState()
            context.setShadow(offset: .zero,
                              blur: chrome.glowRadius,
                              color: CGColor(srgbRed: chrome.blue.red,
                                             green: chrome.blue.green,
                                             blue: chrome.blue.blue,
                                             alpha: Double(chrome.glowOpacity)))
            context.addPath(frame)
            context.setStrokeColor(CGColor(srgbRed: chrome.blue.red,
                                           green: chrome.blue.green,
                                           blue: chrome.blue.blue, alpha: 1))
            context.setLineWidth(chrome.borderWidth)
            context.strokePath()
            context.restoreGState()
        }
    }
}
