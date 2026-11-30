// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreGraphics

/// The scrolling capture's live preview: a card on the selection's left whose
/// size never changes while scrolling — a fixed width, the region's height.
/// The page slides through it at one steady scale, following the edge new
/// content arrives on, so progress is readable without the card breathing.
final class ScrollingCapturePreview {
    /// Card width, in points. The height is the region's, so the preview sits
    /// beside the selection as a strip of the same height.
    private static let cardWidth: CGFloat = 180

    private var panel: NSPanel?
    private var view: PreviewView?

    var windowNumber: Int? { panel?.windowNumber }

    /// Shown before the capture filter is built, so the preview belongs to
    /// the workflow windows the picture leaves out.
    func show(region: CGRect) {
        guard panel == nil else { return }
        let screen = NSScreen.screens.first { $0.frame.intersects(region) } ?? NSScreen.main
        let visible = (screen?.frame ?? region).insetBy(dx: 16, dy: 16).integral
        let size = CGSize(width: Self.cardWidth,
                          height: min(max(80, region.height), max(80, visible.height)))
        let frame = Self.cardFrame(size: size, region: region, visible: visible)
        let view = PreviewView(frame: CGRect(origin: .zero, size: size))
        let panel = PreviewPanel(contentRect: frame,
                                 styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered,
                                 defer: false)
        panel.contentView = view
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Clicks land on the card and stop there: the preview floats over
        // the page, and a stray click must not reach what is underneath.
        panel.ignoresMouseEvents = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // Above the guide's mask and the strips it clears, like every other
        // control that floats over a capture.
        panel.level = ScreenshotSupport.captureControlsLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // Same first-frame guarantee as the guide: the card is on screen the
        // instant the selection panels leave, not a frame later.
        view.layoutSubtreeIfNeeded()
        panel.display()
        panel.animationBehavior = .none
        panel.orderFrontRegardless()
        self.panel = panel
        self.view = view
    }

    /// The page so far. `newestAtTop` says which edge the freshly captured
    /// rows arrive on: upward captures grow at the top, forward ones at the
    /// bottom. The card itself never changes size.
    func update(image: CGImage, newestAtTop: Bool) {
        view?.newestAtTop = newestAtTop
        view?.image = image
    }

    private static func cardFrame(size: CGSize, region: CGRect, visible: CGRect) -> CGRect {
        func clamped(_ rect: CGRect) -> CGRect {
            CGRect(x: min(max(rect.minX, visible.minX), max(visible.maxX - rect.width, visible.minX)),
                   y: min(max(rect.minY, visible.minY), max(visible.maxY - rect.height, visible.minY)),
                   width: rect.width,
                   height: rect.height)
        }
        let centeredY = region.midY - size.height / 2
        let left = clamped(CGRect(x: region.minX - 12 - size.width, y: centeredY,
                                  width: size.width, height: size.height))
        let right = clamped(CGRect(x: region.maxX + 12, y: centeredY,
                                   width: size.width, height: size.height))
        let below = clamped(CGRect(x: region.midX - size.width / 2,
                                   y: region.minY - 12 - size.height,
                                   width: size.width, height: size.height))
        let above = clamped(CGRect(x: region.midX - size.width / 2,
                                   y: region.maxY + 12,
                                   width: size.width, height: size.height))
        func covered(_ rect: CGRect) -> CGFloat {
            let overlap = rect.intersection(region)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        var best = left
        var bestCoverage = covered(left)
        for candidate in [right, below, above] {
            let coverage = covered(candidate)
            if coverage < bestCoverage {
                best = candidate
                bestCoverage = coverage
            }
        }
        return best
    }

    func hide() {
        panel?.alphaValue = 0
        panel?.orderOut(nil)
        panel = nil
        view = nil
    }

    private final class PreviewPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private final class PreviewView: NSView {
        private let spinner = NSProgressIndicator()

        var newestAtTop = false

        var image: CGImage? {
            didSet {
                spinner.stopAnimation(nil)
                spinner.isHidden = image != nil
                needsDisplay = true
            }
        }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            // The card is a dark surface like the other floating pills; the
            // spinner has to read against it, not against a white page.
            appearance = NSAppearance(named: .darkAqua)
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.isDisplayedWhenStopped = false
            spinner.startAnimation(nil)
            addSubview(spinner)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            spinner.sizeToFit()
            spinner.frame.origin = CGPoint(x: (bounds.width - spinner.frame.width) / 2,
                                           y: (bounds.height - spinner.frame.height) / 2)
        }

        // A click on the preview stops here instead of reaching the page it
        // floats over.
        override func mouseDown(with event: NSEvent) {}
        override func rightMouseDown(with event: NSEvent) {}
        override func otherMouseDown(with event: NSEvent) {}

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            let radius = ScreenshotSupport.CaptureRegionChrome.cornerRadius
            let card = CGPath(roundedRect: bounds.insetBy(dx: 1, dy: 1),
                              cornerWidth: radius, cornerHeight: radius, transform: nil)
            context.saveGState()
            context.addPath(card)
            context.clip()
            // The pill's own surface, so the card lands as one more floating
            // element instead of a white flash beside the dimmed selection.
            context.setFillColor(CGColor(gray: 0.12, alpha: 0.94))
            context.fill(bounds)
            if let image, image.width > 0 {
                // One scale for the whole session: the page slides through
                // the card at the card's width instead of being re-fitted.
                let width = bounds.width
                let height = width * CGFloat(image.height) / CGFloat(image.width)
                // Top-down placement: forward captures hold the top until the
                // page outgrows the card, then follow the newest rows at the
                // bottom; upward captures always follow the top.
                let topInset = newestAtTop ? 0 : min(0, bounds.height - height)
                let rect = CGRect(x: 0,
                                  y: bounds.height - topInset - height,
                                  width: width,
                                  height: height)
                context.interpolationQuality = .high
                context.draw(image, in: rect)
            }
            context.restoreGState()
            context.addPath(card)
            let blue = ScreenshotSupport.CaptureRegionChrome.blue
            context.setStrokeColor(CGColor(red: blue.red, green: blue.green,
                                           blue: blue.blue, alpha: 0.95))
            context.setLineWidth(ScreenshotSupport.CaptureRegionChrome.borderWidth)
            context.strokePath()
        }
    }
}
