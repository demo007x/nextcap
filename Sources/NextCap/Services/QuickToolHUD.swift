// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// Small floating confirmation used by the quick tools (color picked, text
/// copied, mic muted): a non-activating panel near the top of the screen with
/// the mouse, fading out on its own. Purely visual; never takes focus.
enum QuickToolHUD {
    private static var panel: NSPanel?
    private static var scrollingPanel: ScrollingCapturePanel?
    private static var scrollingPill: ScrollingCapturePill?
    private static var dismissWork: DispatchWorkItem?
    /// Confirmations size to their text up to this width. Persistent capture
    /// instructions wrap at this width and grow vertically to remain readable.
    fileprivate static let messageWidthLimit: CGFloat = 360
    /// Bumped by every show(). A dismiss whose fade-out was overtaken by a
    /// newer show() must not order the panel out from its completion handler.
    private static var generation = 0

    /// The confirmation panel, when one is on screen. A recording in progress
    /// leaves it out of the picture; nothing else needs to know it exists.
    static var currentWindowNumber: Int? {
        guard let panel, panel.isVisible else { return nil }
        return panel.windowNumber
    }

    /// The scrolling capture controls, when they are on screen. They belong to
    /// the capture in progress and must stay out of its own pictures.
    static var currentScrollingWindowNumber: Int? {
        guard let scrollingPanel, scrollingPanel.isVisible else { return nil }
        return scrollingPanel.windowNumber
    }

    static func show(icon: String, message: String, swatch: NSColor? = nil, showsFullMessage: Bool = false) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { show(icon: icon, message: message, swatch: swatch, showsFullMessage: showsFullMessage) }
            return
        }
        let content = HStack(spacing: 8) {
            if let swatch {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(nsColor: swatch))
                    .frame(width: 18, height: 18)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5)
                    )
            } else {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            Text(message)
                .font(.system(size: 12, weight: .semibold))
                // What was copied can be a whole paragraph, and the panel is
                // laid out at whatever the text asks for. Unbounded, one long
                // line measures wider than the screen and the panel, centred on
                // that width, hangs off both edges with nothing readable left.
                //
                // Truncating at the tail rather than the middle so that the
                // ellipsis is always drawn: a value whose first paragraph ends
                // on the second line is cut at a line break, not inside one,
                // and middle truncation leaves no mark at all there — the
                // preview then reads as the whole of what was copied.
                .lineLimit(showsFullMessage ? nil : 2)
                .truncationMode(.tail)
                // The hosting panel measures its ideal size before showing.
                // Give full instructions a width at which Text can wrap.
                .fixedSize(horizontal: false, vertical: showsFullMessage)
                .frame(width: showsFullMessage ? messageWidthLimit : nil, alignment: .leading)
                .frame(maxWidth: messageWidthLimit, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        present(AnyView(content), dismissAfter: showsFullMessage ? 4 : 1.5)
    }

    static func showCountdown(_ value: Int) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { showCountdown(value) }
            return
        }
        let startedAt = Date()
        let content = TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let progress = ScreenshotSupport.countdownRingProgress(
                elapsed: context.date.timeIntervalSince(startedAt))
            QuickToolCountdownView(value: value, progress: progress)
        }
        .frame(width: 82, height: 82)
        .padding(12)

        // The countdown ticks while the recorder's mask is up: it has to sit
        // above that mask, not under it.
        present(AnyView(content), dismissAfter: 0.92, windowShadow: false,
                level: ScreenshotSupport.captureControlsLevel)
    }

    /// The scrolling capture's controls, in the same dark pill the recorder
    /// uses: an icon, the stitched height, and two icon buttons — no prose.
    /// The non-activating panel takes key focus only so Return and Escape do
    /// not leak into the page being captured.
    static func showScrollingCapture(finishTooltip: String,
                                     cancelTooltip: String,
                                     region: CGRect?,
                                     avoiding scrollPoint: CGPoint?,
                                     onFinish: @escaping () -> Void,
                                     onCancel: @escaping () -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async {
                showScrollingCapture(finishTooltip: finishTooltip,
                                     cancelTooltip: cancelTooltip,
                                     region: region,
                                     avoiding: scrollPoint,
                                     onFinish: onFinish,
                                     onCancel: onCancel)
            }
            return
        }
        let pill = ScrollingCapturePill(frame: CGRect(origin: .zero, size: ScrollingCapturePill.size))
        pill.finishTooltip = finishTooltip
        pill.cancelTooltip = cancelTooltip
        pill.onFinish = onFinish
        pill.onCancel = onCancel
        scrollingPill = pill
        let panel = ensureScrollingPanel()
        panel.contentView = pill
        panel.setFrame(ScreenshotSupport.scrollingControlsFrame(
            size: ScrollingCapturePill.size, region: region,
            visibleFrame: NSScreen.pointerVisibleFrame, avoiding: scrollPoint), display: false)
        // Drawn before it is shown: the pill lands with the mask as the
        // selection panels leave, not a frame of bare desktop later.
        pill.layoutSubtreeIfNeeded()
        panel.display()
        panel.animationBehavior = .none
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    static func updateScrollingCapture(height: Int) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { updateScrollingCapture(height: height) }
            return
        }
        scrollingPill?.setHeight(height)
    }

    static func markScrollingCaptureFinishing() {
        scrollingPill?.setFinishing(true)
    }

    static func dismissScrollingCapture() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { dismissScrollingCapture() }
            return
        }
        scrollingPanel?.orderOut(nil)
        scrollingPanel?.contentView = nil
        scrollingPill = nil
    }

    private static func present(_ content: AnyView,
                                dismissAfter: Double,
                                windowShadow: Bool = true,
                                level: NSWindow.Level = .statusBar) {
        let host = NSHostingController(rootView: content)
        host.view.layoutSubtreeIfNeeded()
        let size = host.view.fittingSize

        let panel = ensurePanel()
        panel.level = level
        panel.hasShadow = windowShadow
        panel.contentViewController = host

        let frame = NSScreen.pointerVisibleFrame
        panel.setFrame(NSRect(x: frame.midX - size.width / 2,
                              y: frame.maxY - size.height - 24,
                              width: size.width,
                              height: size.height),
                       display: true)
        generation += 1
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }

        dismissWork?.cancel()
        let work = DispatchWorkItem { dismiss() }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + dismissAfter, execute: work)
    }

    private static func dismiss() {
        guard let panel else { return }
        let dismissed = generation
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            panel.animator().alphaValue = 0
        }, completionHandler: {
            guard generation == dismissed else { return }
            panel.orderOut(nil)
            panel.contentViewController = nil
            dismissWork = nil
        })
    }

    private static func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = makePanel()
        self.panel = panel
        return panel
    }

    private static func ensureScrollingPanel() -> ScrollingCapturePanel {
        if let scrollingPanel { return scrollingPanel }
        let panel = ScrollingCapturePanel(contentRect: .zero,
                                          styleMask: [.borderless, .nonactivatingPanel],
                                          backing: .buffered,
                                          defer: false)
        configure(panel)
        // The pill floats over the scrolling guide's mask, so it rides above
        // the level that mask clears.
        panel.level = ScreenshotSupport.captureControlsLevel
        panel.ignoresMouseEvents = false
        scrollingPanel = panel
        return panel
    }

    private static func makePanel() -> NSPanel {
        let panel = OverlayPanel(contentRect: .zero,
                                 styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered,
                                 defer: false)
        configure(panel)
        return panel
    }

    private static func configure(_ panel: NSPanel) {
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }
}

private struct QuickToolCountdownView: View {
    let value: Int
    let progress: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            // 毛玻璃底：薄材质 + 一层由左上向右下淡出的白色柔光，浅色主题下
            // 是一块透亮的玻璃，深色主题下也不会变成一块死黑圆饼。
            Circle().fill(.regularMaterial)
            Circle().fill(sheen)
            // 发丝边压在玻璃边缘，读作一片有厚度的玻璃而不是一块色块。
            Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            Circle()
                .trim(from: 0.04, to: 0.04 + progress * 0.92)
                .stroke(Color.accentColor,
                        style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(6)
            Text("\(value)")
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.10),
                        radius: 1, y: 1)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.34 : 0.16),
                radius: 12, y: 5)
    }

    /// 柔光的强度跟着外观走：浅色主题需要一层更实的白才显得"玻璃"，深色主题
    /// 只要一点提亮，否则会在暗背景上糊成一片。开启"降低透明度"时直接去掉，
    /// 交给材质本身的不透明外观。
    private var sheen: LinearGradient {
        let top = reduceTransparency ? 0 : (colorScheme == .dark ? 0.14 : 0.52)
        let bottom = reduceTransparency ? 0 : (colorScheme == .dark ? 0.02 : 0.10)
        return LinearGradient(colors: [Color.white.opacity(top), Color.white.opacity(bottom)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// A non-activating panel that can still own Return and Escape while the
/// underlying window continues receiving pointer and scrolling events.
private final class ScrollingCapturePanel: OverlayPanel {
    override var canBecomeKey: Bool { true }
}

/// The scrolling session's controls: the recorder pill's look — a dark
/// capsule, a mono status readout, icon buttons with hover wells — carrying
/// the stitched height instead of a timer.
private final class ScrollingCapturePill: NSView {
    static let size = CGSize(width: 168, height: 32)

    var onFinish: (() -> Void)?
    var onCancel: (() -> Void)?
    var finishTooltip = ""
    var cancelTooltip = ""

    private let icon = NSImageView()
    private let spinner = NSProgressIndicator()
    private let label = NSTextField(labelWithString: "0 px")
    private let cancelButton = PillIconButton()
    private let finishButton = PillIconButton()
    private var finishing = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        icon.image = NSImage(systemSymbolName: "rectangle.stack.fill",
                             accessibilityDescription: nil)?.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        icon.contentTintColor = NSColor.controlAccentColor
        icon.frame = CGRect(x: 13, y: 9, width: 16, height: 14)
        addSubview(icon)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.frame = CGRect(x: 11, y: 7, width: 16, height: 16)
        spinner.isHidden = true
        addSubview(spinner)

        label.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.frame = CGRect(x: 34, y: 6, width: 54, height: 18)
        addSubview(label)

        configure(cancelButton, symbol: "xmark",
                  frame: CGRect(x: 98, y: 3, width: 28, height: 26),
                  action: #selector(cancelPressed))
        cancelButton.keyEquivalent = "\u{1b}"
        configure(finishButton, symbol: "checkmark",
                  frame: CGRect(x: 128, y: 3, width: 28, height: 26),
                  action: #selector(finishPressed))
        finishButton.contentTintColor = NSColor.controlAccentColor
        finishButton.keyEquivalent = "\r"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func setHeight(_ height: Int) {
        let text = "\(height) px"
        guard label.stringValue != text else { return }
        label.stringValue = text
    }

    func setFinishing(_ finishing: Bool) {
        self.finishing = finishing
        icon.isHidden = finishing
        spinner.isHidden = !finishing
        if finishing { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        finishButton.isEnabled = !finishing
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let body = bounds.insetBy(dx: 0.5, dy: 0.5)
        // The same 12-pt rounded rectangle the screenshot strip uses: one
        // shape language for every floating pill.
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

        context.move(to: CGPoint(x: 94.5, y: 8))
        context.addLine(to: CGPoint(x: 94.5, y: bounds.height - 8))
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
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        button.contentTintColor = .white
        button.focusRingType = .none
        button.target = self
        button.action = action
        addSubview(button)
    }

    @objc private func finishPressed() {
        guard !finishing else { return }
        setFinishing(true)
        onFinish?()
    }

    @objc private func cancelPressed() { onCancel?() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        cancelButton.toolTip = cancelTooltip
        cancelButton.setAccessibilityLabel(cancelTooltip)
        finishButton.toolTip = finishTooltip
        finishButton.setAccessibilityLabel(finishTooltip)
    }
}

private final class PillIconButton: NSButton {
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
