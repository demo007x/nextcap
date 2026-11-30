// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// The floating pill that shows recording time and keeps pause, restart,
// stop and delete one click away.

import AppKit
import QuartzCore

/// It floats instead of living in the menu bar on purpose: a full menu bar
/// drops the items that do not fit, and the controls that end a recording can
/// never be the ones that disappear. It is one of this app's own windows, so
/// the capture filter leaves it out and it never shows up in the GIF.
final class RecorderIndicator {

    private var panel: NSPanel?
    private var pill: PillView?
    private let regionGuide = CaptureRegionGuide()
    private let onPause: () -> Void
    private let onRestart: () -> Void
    private let onStop: () -> Void
    private let onDiscard: () -> Void

    /// The windows the capture has to leave out: the guide and the pill.
    var excludedWindowNumbers: [Int] {
        [panel?.windowNumber, regionGuide.windowNumber].compactMap { number in
            guard let number, number > 0 else { return nil }
            return number
        }
    }

    init(onPause: @escaping () -> Void,
         onRestart: @escaping () -> Void,
         onStop: @escaping () -> Void,
         onDiscard: @escaping () -> Void) {
        self.onPause = onPause
        self.onRestart = onRestart
        self.onStop = onStop
        self.onDiscard = onDiscard
    }

    func showRegionGuide(for region: RecorderSupport.Region, backdrop: CGImage?) {
        guard region.windowID == nil else { return }
        regionGuide.show(for: region, backdrop: backdrop)
    }

    /// Shows the pill centered under the recorded region — the same place the
    /// screenshot toolbar takes, where the eye already is. Below the region
    /// first; above it when the screen's bottom edge is near; inside the
    /// region when neither side has room.
    func show(for region: RecorderSupport.Region,
              tooltip: String,
              pauseTooltip: String,
              resumeTooltip: String,
              restartTooltip: String,
              stopTooltip: String,
              discardTooltip: String) {
        guard panel == nil else { return }
        let host = NSScreen.screens.first { $0.displayID == region.displayID }
            ?? NSScreen.main ?? NSScreen.screens.first
        guard let host else { return }

        let pill = PillView(frame: CGRect(origin: .zero, size: PillView.size))
        pill.toolTip = tooltip
        pill.pauseTooltip = pauseTooltip
        pill.resumeTooltip = resumeTooltip
        pill.restartTooltip = restartTooltip
        pill.stopTooltip = stopTooltip
        pill.discardTooltip = discardTooltip
        pill.onPause = { [weak self] in self?.onPause() }
        pill.onRestart = { [weak self] in self?.onRestart() }
        pill.onStop = { [weak self] in self?.onStop() }
        pill.onDiscard = { [weak self] in self?.onDiscard() }

        let panel = OverlayPanel(contentRect: CGRect(origin: .zero, size: PillView.size),
                                 styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered,
                                 defer: false)
        panel.contentView = pill
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = ScreenshotSupport.captureControlsLevel
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary,
                                    .stationary, .ignoresCycle]
        let frame = host.visibleFrame
        let size = PillView.size
        let anchor = region.anchorRect
        let gap: CGFloat = 10
        var y = anchor.minY - size.height - gap          // under the region
        if y < frame.minY + 6 {
            y = anchor.maxY + gap                        // no room below: above
            if y + size.height > frame.maxY - 6 {
                y = anchor.minY + gap                    // neither: inside, bottom
                if y + size.height > anchor.maxY - gap {
                    y = anchor.maxY - size.height - gap  // tiny region: inside, top
                }
            }
        }
        let x = min(max(anchor.midX - size.width / 2, frame.minX + 8),
                    frame.maxX - size.width - 8)
        panel.setFrameOrigin(CGPoint(x: x.rounded(), y: y.rounded()))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().alphaValue = 1
        }

        self.panel = panel
        self.pill = pill
    }

    func update(elapsed: String) {
        pill?.setTime(elapsed)
    }

    func update(paused: Bool) {
        pill?.setPaused(paused)
    }

    func hide() {
        regionGuide.hide()
        guard let panel else { return }
        self.panel = nil
        pill = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }

    // MARK: - The pill

    private final class PillView: NSView {
        static let size = CGSize(width: 216, height: 32)

        var onPause: (() -> Void)?
        var onRestart: (() -> Void)?
        var onStop: (() -> Void)?
        var onDiscard: (() -> Void)?
        var pauseTooltip = ""
        var resumeTooltip = ""
        var restartTooltip = ""
        var stopTooltip = ""
        var discardTooltip = ""

        private let dot = CALayer()
        private let label = NSTextField(labelWithString: "0:00")
        private let pauseButton = IndicatorButton()
        private let restartButton = IndicatorButton()
        private let stopButton = IndicatorButton()
        private let discardButton = IndicatorButton()
        private var paused = false

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true

            dot.backgroundColor = NSColor.systemRed.cgColor
            dot.cornerRadius = 4
            dot.frame = CGRect(x: 12, y: (Self.size.height - 8) / 2, width: 8, height: 8)
            addPulse()
            layer?.addSublayer(dot)

            label.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
            label.textColor = .white
            label.alignment = .center
            label.frame = CGRect(x: 24, y: 6, width: 62, height: 18)
            addSubview(label)

            configure(pauseButton, symbol: "pause.fill",
                      frame: CGRect(x: 96, y: 3, width: 28, height: 26),
                      action: #selector(pausePressed))
            configure(restartButton, symbol: "arrow.counterclockwise",
                      frame: CGRect(x: 126, y: 3, width: 28, height: 26),
                      action: #selector(restartPressed))
            configure(stopButton, symbol: "stop.fill",
                      frame: CGRect(x: 156, y: 3, width: 28, height: 26),
                      action: #selector(stopPressed))
            stopButton.contentTintColor = .systemRed
            configure(discardButton, symbol: "trash",
                      frame: CGRect(x: 186, y: 3, width: 26, height: 26),
                      action: #selector(discardPressed))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        func setTime(_ text: String) {
            guard label.stringValue != text else { return }
            label.stringValue = text
        }

        func setPaused(_ paused: Bool) {
            guard self.paused != paused else { return }
            self.paused = paused
            pauseButton.image = symbolImage(paused ? "play.fill" : "pause.fill")
            pauseButton.toolTip = paused ? resumeTooltip : pauseTooltip
            pauseButton.setAccessibilityLabel(paused ? resumeTooltip : pauseTooltip)
            if paused {
                dot.removeAnimation(forKey: "pulse")
                dot.opacity = 0.4
            } else {
                dot.opacity = 1
                addPulse()
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            let body = bounds.insetBy(dx: 0.5, dy: 0.5)
            // The same 12-pt rounded rectangle the screenshot strip uses,
            // not a capsule: one shape language for every floating pill.
            let path = CGPath(roundedRect: body,
                              cornerWidth: InlineToolbarStyle.pillRadius,
                              cornerHeight: InlineToolbarStyle.pillRadius,
                              transform: nil)
            context.addPath(path)
            context.setFillColor(CGColor(gray: 0.12, alpha: 0.94))
            context.fillPath()
            context.addPath(path)
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.18))
            context.setLineWidth(1)
            context.strokePath()

            context.move(to: CGPoint(x: 92.5, y: 8))
            context.addLine(to: CGPoint(x: 92.5, y: bounds.height - 8))
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.14))
            context.strokePath()
        }

        private func configure(_ button: NSButton,
                               symbol: String,
                               frame: CGRect,
                               action: Selector) {
            button.frame = frame
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.image = symbolImage(symbol)
            button.contentTintColor = .white
            button.focusRingType = .none
            button.target = self
            button.action = action
            addSubview(button)
        }

        private func symbolImage(_ name: String) -> NSImage? {
            NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        }

        private func addPulse() {
            guard dot.animation(forKey: "pulse") == nil else { return }
            // Core Animation keeps the live state visible without waking the app.
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.28
            pulse.duration = 0.85
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            dot.add(pulse, forKey: "pulse")
        }

        @objc private func pausePressed() { onPause?() }
        @objc private func restartPressed() { onRestart?() }
        @objc private func stopPressed() { onStop?() }
        @objc private func discardPressed() { onDiscard?() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            pauseButton.toolTip = paused ? resumeTooltip : pauseTooltip
            pauseButton.setAccessibilityLabel(paused ? resumeTooltip : pauseTooltip)
            restartButton.toolTip = restartTooltip
            restartButton.setAccessibilityLabel(restartTooltip)
            stopButton.toolTip = stopTooltip
            stopButton.setAccessibilityLabel(stopTooltip)
            discardButton.toolTip = discardTooltip
            discardButton.setAccessibilityLabel(discardTooltip)
        }
    }

    private final class IndicatorButton: NSButton {
        private var hovering = false { didSet { needsDisplay = true } }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach { removeTrackingArea($0) }
            addTrackingArea(NSTrackingArea(rect: bounds,
                                           options: [.activeAlways, .mouseEnteredAndExited,
                                                     .inVisibleRect],
                                           owner: self))
        }

        override func draw(_ dirtyRect: NSRect) {
            if hovering || isHighlighted {
                NSColor.white.withAlphaComponent(isHighlighted ? 0.18 : 0.10).setFill()
                NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1),
                             xRadius: 8, yRadius: 8).fill()
            }
            super.draw(dirtyRect)
        }

        override func mouseEntered(with event: NSEvent) { hovering = true }
        override func mouseExited(with event: NSEvent) { hovering = false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}
