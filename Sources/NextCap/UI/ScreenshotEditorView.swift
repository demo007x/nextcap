// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI
import UniformTypeIdentifiers

/// Screenshot annotation editor with a tool rail, actions, contextual styles
/// and a shared renderer for the canvas and exported image.
struct ScreenshotEditorView: View {
    @ObservedObject var model: ScreenshotEditorModel
    @ObservedObject var controller: ScreenshotEditorController
    /// Set when the editor is pinned over the captured region: the canvas
    /// then fills exactly that rectangle and a compact tool strip floats
    /// beside it instead of the full window chrome.
    var inlineRegionSize: CGSize? = nil
    /// A scrolling capture's result card: the canvas keeps the page's width
    /// and scrolls vertically instead of being fitted into a small box.
    var inlineDetached = false
    @ObservedObject private var l10n = L10n.shared
    @StateObject private var keyboard = ScreenshotShortcutContext()

    @State private var expansionDragZoom: CGFloat?
    @State private var dragInFlight = false
    // A reference box, not @State fields: a pan writes it on every drag event,
    // and a @State write would rebuild this view each time — replacing the
    // hosted canvas wholesale, which read as the image flashing.
    @State private var pan = CanvasPanState()
    @State private var drag = ScreenshotSupport.EditorDrag()
    @State private var dragCanvasArea: CGSize?
    @State private var appeared = false
    @State private var backdropPopoverShown = false
    @State private var watermarkPopoverShown = false
    @State private var hoveredTool: ScreenshotSupport.Tool?
    /// The hover-name bubble state: which button, where it sits in root space.
    @State private var hoverHint: InlineHoverHint?
    @State private var hintBubbleSize: CGSize = .zero
    @State private var inlineRootSize: CGSize = .zero
    @State private var railColumnHeight = CGFloat.infinity
    @State private var footerHeight = ScreenshotSupport.editorWrappedFooterHeight
    @State private var toolOptionsShown = false
    @State private var colorCopyFlash = false
    /// 正在编辑的标注 id 与包含输入法组字的实时文本，用来让输入框宽度
    /// 跟候选字一起增长，而不是只按已提交的绑定文本算宽度。
    @State private var liveEditingTextID: UUID?
    @State private var liveEditingText = ""
    @State private var shareAnchor = ShelfSharePickerAnchor.Anchor()
    @AppStorage(DefaultsKey.screenshotToolOrder) private var toolOrderRaw =
        ScreenshotSupport.Tool.defaultOrderStorage
    @AppStorage(DefaultsKey.screenshotToolShortcuts) private var bindingsRaw = ""
    @AppStorage(DefaultsKey.screenshotToolShortcutsEnabled) private var toolShortcutsEnabled = true
    @AppStorage(DefaultsKey.shelfEnabled) private var shelfEnabled = false
    @AppStorage(AppFeature.shelf.availabilityKey) private var shelfAvailable = false

    private var strings: ScreenshotFeatureStrings {
        FeatureStrings.screenshot(l10n.language)
    }

    private var recentCapturesTitle: String {
        FeatureStrings.recentCaptures(l10n.language).title
    }

    var body: some View {
        if inlineRegionSize != nil {
            inlineBody
        } else {
            windowedBody
        }
    }

    /// The classic editor window: real rows and columns, not overlays, so
    /// zoomed canvas content can never slide under the controls.
    private var windowedBody: some View {
        ZStack {
            artboard
            VStack(spacing: 0) {
                topBand
                    .padding(.top, 10)
                    .padding(.horizontal, 12)
                HStack(spacing: 0) {
                    ScrollView(.vertical) {
                        toolRail
                    }
                    .scrollIndicators(.never)
                    .fixedSize(horizontal: true, vertical: false)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { railColumnHeight = $0 }
                    .padding(.leading, 10)
                    canvasArea
                }
                .padding(.top, 6)
                bottomRow
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
            }
        }
        .ignoresSafeArea()
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: model.tool)
        .animation(.easeOut(duration: 0.16), value: model.annotationShadowsEnabled)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: model.backdropStyle)
        .onChange(of: model.tool) { old, new in
            if old == .expandCanvas, new != .expandCanvas { expansionDragZoom = nil }
        }
        .onChange(of: model.expansionDraft) { _, draft in
            if draft == nil, !model.expansionRejected { expansionDragZoom = nil }
        }
        .onAppear { keyboard.start() }
        .onDisappear { keyboard.stop() }
    }

    /// In-place editing: the canvas sits exactly on the frozen region and the
    /// tool strip floats in a slot of its own just outside it. The strip
    /// reuses the rail's tools and the footer's options, so both presentations
    /// edit the same annotations with the same keys. When neither side of the
    /// region has room for the strip, it lands INSIDE, hugging the roomier
    /// edge over the canvas.
    private var inlineBody: some View {
        // 就地选区拖边时画布跟着实时变大变小；结果卡是固定大小的舞台。
        let region = inlineDetached ? (inlineRegionSize ?? .zero) : controller.inlineCanvasSize
        return Group {
            if controller.stripInside {
                ZStack(alignment: .topLeading) {
                    inlineCanvas(width: region.width, height: region.height)
                        .padding(.leading, controller.canvasLeadingInset)
                    inlineInsideToolbarSlot
                }
            } else {
                VStack(spacing: 0) {
                    if controller.toolbarAbove { inlineToolbarSlot }
                    inlineCanvas(width: region.width, height: region.height)
                        .padding(.leading, controller.canvasLeadingInset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !controller.toolbarAbove { inlineToolbarSlot }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // 窗口尺寸随选区改后，之前拖到别处的工具条可能已经出界，回到默认槽位。
        .onChange(of: controller.inlineCanvasSize) { _, _ in
            if !stripDragging { stripOffset = .zero }
        }
        .coordinateSpace(.named(InlineCoordinateSpace.root))
        .ignoresSafeArea()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { inlineRootSize = $0 }
        .overlay(alignment: .topLeading) { inlineHoverHintBubble }
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: model.tool)
        .animation(.easeOut(duration: 0.16), value: model.annotationShadowsEnabled)
        .onChange(of: model.tool) { old, new in
            if old == .expandCanvas, new != .expandCanvas { expansionDragZoom = nil }
        }
        .onChange(of: model.expansionDraft) { _, draft in
            if draft == nil, !model.expansionRejected { expansionDragZoom = nil }
        }
        .onAppear { keyboard.start() }
        .onDisappear { keyboard.stop() }
    }

    /// 就地画布：画布区精确覆盖选区，四周一圈 1pt 蓝线（内侧对齐），与框选
    /// 时的描边同色同宽同阴影——松开鼠标后肉眼看不到任何变化。
    private func inlineCanvas(width: CGFloat, height: CGFloat) -> some View {
        canvasArea
            .frame(width: width, height: height)
            .overlay(
                RoundedRectangle(cornerRadius: ScreenshotSupport.CaptureRegionChrome.cornerRadius,
                                 style: .continuous)
                    .strokeBorder(chromeBlue,
                                  lineWidth: ScreenshotSupport.CaptureRegionChrome.borderWidth)
                    .shadow(color: chromeGlow,
                            radius: ScreenshotSupport.CaptureRegionChrome.glowRadius)
                    .allowsHitTesting(false)
            )
            // Zoom rides flat in the second-level row, outside the capture:
            // a chip pinned to the corner covered the pixels being inspected.
            .overlay {
                if !inlineDetached {
                    RegionMoveBorder(controller: controller)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .inlineProbe { controller.inlineLayoutProbe.canvas = $0 }
    }

    /// Zoom laid flat in the tool's second level: steps, slider, readout and
    /// actual size share the row with the tool's own chips. A popover read as
    /// a sheet rising off the toolbar, and the capture has no corner to spare.
    private var inlineZoomGroup: some View {
        HStack(spacing: 3) {
            canvasZoomStep("minus", points: -5)
            Slider(value: zoomSliderBinding, in: zoomSliderPercentRange)
                .controlSize(.mini)
                .frame(width: 78)
            canvasZoomStep("plus", points: 5)
            Text(zoomPercentLabel)
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 34, alignment: .trailing)
                .lineLimit(1)
                .fixedSize()
            Rectangle()
                .fill(InlineToolbarStyle.hairline)
                .frame(width: 1, height: 14)
            inlineZoomResetButton
        }
    }

    /// The card's zoom slider reads and writes the same percentage as the
    /// label, continuously; the 5-point steps belong to the − / + buttons.
    private var zoomSliderPercentRange: ClosedRange<Double> {
        let scale = Double(model.scale) * 100
        return (Double(ScreenshotEditorModel.zoomRange.lowerBound) * scale)
            ... (Double(ScreenshotEditorModel.zoomRange.upperBound) * scale)
    }

    private var zoomSliderBinding: Binding<Double> {
        let range = zoomSliderPercentRange
        return Binding {
            let zoom = Double(model.zoomOverride ?? model.currentDisplayZoom)
            return min(max(zoom * Double(model.scale) * 100, range.lowerBound),
                       range.upperBound)
        } set: { percent in
            model.setZoom(CGFloat(percent) / 100 / model.scale)
        }
    }

    private func canvasZoomStep(_ symbol: String, points: CGFloat) -> some View {
        Button {
            model.stepZoom(byPoints: points)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 24, height: 20)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Color.primary.opacity(0.85))
    }

    /// The strip's slot keeps one height whatever the strip needs, so the
    /// canvas lands exactly on the region in either direction.
    private var inlineToolbarSlot: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            inlineToolbar
            Spacer(minLength: 0)
        }
        .padding(.horizontal, InlineToolbarStyle.windowInset)
        .padding(.top, controller.toolbarAbove ? 0 : InlineToolbarStyle.canvasGap)
        .padding(.bottom, controller.toolbarAbove ? InlineToolbarStyle.canvasGap : 0)
        .frame(height: ScreenshotEditorController.inlineStripHeight,
               alignment: controller.toolbarAbove ? .bottom : .top)
    }

    /// Inside mode: neither screen edge has room, so the strip hugs the
    /// region's roomier edge from within, floating over the canvas. The drag
    /// handle moves it out of the way.
    private var inlineInsideToolbarSlot: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            inlineToolbar
            Spacer(minLength: 0)
        }
        .padding(.horizontal, InlineToolbarStyle.windowInset)
        .padding(.top, controller.toolbarAbove ? InlineToolbarStyle.canvasGap : 0)
        .padding(.bottom, controller.toolbarAbove ? 0 : InlineToolbarStyle.canvasGap)
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: controller.toolbarAbove ? .top : .bottom)
    }

    /// Two levels, the way modern capture tools annotate: the tools with
    /// cancel and confirm on the first pill, and beside its edge a row of
    /// small chips for undo, the chosen tool's options and the save, pin and
    /// share actions. The first pill is the one next to the region whichever
    /// side the strip is on. Light whatever the system appearance, so it
    /// reads the same on a dark desktop.
    private var inlineToolbar: some View {
        VStack(alignment: controller.toolbarAbove ? .trailing : .leading,
               spacing: InlineToolbarStyle.levelSpacing) {
            if controller.toolbarAbove {
                inlineChipRow
                    .padding(.trailing, InlineToolbarStyle.stagger)
                inlinePrimaryPill
            } else {
                inlinePrimaryPill
                inlineChipRow
                    .padding(.leading, InlineToolbarStyle.stagger)
            }
        }
        .environment(\.colorScheme, .light)
        .offset(stripOffset)
    }

    // MARK: Strip dragging

    /// The drag handle's offset: the whole strip (pill and chips) re-places
    /// freely inside the window; resets per editing session.
    @State private var stripOffset: CGSize = .zero
    @State private var stripDragSession: StripDragSession?
    @State private var stripDragging = false

    /// One drag's bounds: the strip never leaves the window.
    private struct StripDragSession {
        let baseOffset: CGSize
        let dxRange: ClosedRange<CGFloat>
        let dyRange: ClosedRange<CGFloat>
    }

    /// The grip at the pill's tail: hold and drag to re-place the strip.
    private var inlineDragHandle: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(InlineToolbarStyle.ink.opacity(0.55))
            .frame(width: InlineToolbarStyle.gripWidth, height: InlineToolbarStyle.toolHeight)
            .contentShape(Rectangle())
            .onHover { hovering in
                (hovering ? NSCursor.openHand : NSCursor.arrow).set()
            }
            .gesture(stripDragGesture)
            .screenshotSafeHelp(strings.stripDragHint)
            .accessibilityLabel(strings.stripDragHint)
            .inlineHoverName(strings.stripDragHint, hint: $hoverHint, enabled: !stripDragging)
            .inlineProbe { controller.inlineLayoutProbe.dragHandle = $0 }
    }

    private var stripDragGesture: some Gesture {
        // 在根坐标系里测位移：把手视图自己正被 offset 移动，用它自己的
        // 坐标系测量会形成"移动→读数回退→再移动"的反馈回路，整条工具条
        // 抖个不停。根空间不随工具条动，位移才读得准。
        DragGesture(minimumDistance: 2, coordinateSpace: .named(InlineCoordinateSpace.root))
            .onChanged { value in
                if !stripDragging {
                    stripDragging = true
                    stripDragSession = makeStripDragSession()
                }
                guard let session = stripDragSession else { return }
                let dx = min(max(session.baseOffset.width + value.translation.width,
                                 session.dxRange.lowerBound), session.dxRange.upperBound)
                let dy = min(max(session.baseOffset.height + value.translation.height,
                                 session.dyRange.lowerBound), session.dyRange.upperBound)
                stripOffset = CGSize(width: dx, height: dy)
            }
            .onEnded { _ in
                stripDragging = false
                stripDragSession = nil
                NSCursor.arrow.set()
            }
    }

    /// The strip's free rect (pill ∪ chips) minus the current offset, turned
    /// into the offset ranges that keep it inside the window. Degenerate
    /// ranges (window narrower than the strip) collapse to the midpoint.
    private func makeStripDragSession() -> StripDragSession? {
        let frames = [controller.inlineLayoutProbe.primaryPill,
                      controller.inlineLayoutProbe.chipRow].compactMap { $0 }
        guard !frames.isEmpty, inlineRootSize.width > 1, inlineRootSize.height > 1 else { return nil }
        var union = frames[0]
        for frame in frames.dropFirst() { union = union.union(frame) }
        union.origin.x -= stripOffset.width
        union.origin.y -= stripOffset.height
        let inset = InlineToolbarStyle.windowInset
        func range(_ lo: CGFloat, _ hi: CGFloat) -> ClosedRange<CGFloat> {
            let mid = (lo + hi) / 2
            return Swift.min(lo, mid)...Swift.max(hi, mid)
        }
        return StripDragSession(
            baseOffset: stripOffset,
            dxRange: range(inset - union.minX, inlineRootSize.width - inset - union.maxX),
            dyRange: range(inset - union.minY, inlineRootSize.height - inset - union.maxY))
    }

    /// Width the first pill may take: the strip's width less its inset.
    private var inlinePillMaxWidth: CGFloat {
        controller.inlineWindowWidth - InlineToolbarStyle.windowInset * 2
    }

    /// The first pill: as many tools as truly fit, in the user's order with a
    /// hairline where the category changes, then the rest behind a chevron,
    /// and cancel and confirm.
    private var inlinePrimaryPill: some View {
        let tools = orderedTools
        let visible = InlineToolbarStyle.visibleTools(tools, maxWidth: inlinePillMaxWidth)
        let overflow = Array(tools.dropFirst(visible.count))
        return HStack(spacing: InlineToolbarStyle.toolSpacing) {
            ForEach(Array(visible.enumerated()), id: \.offset) { index, tool in
                if index > 0, InlineToolbarStyle.toolGroup(visible[index - 1])
                    != InlineToolbarStyle.toolGroup(tool) {
                    inlineHairline(height: 18)
                }
                inlineToolButton(tool)
            }
            if !overflow.isEmpty {
                inlineHairline(height: 16)
                inlineOverflowMenu(overflow)
            }
            inlineHairline(height: 18)
            inlineWatermarkButton
            inlineRecordingButton
            inlineScrollingButton
            inlineCancelButton
            inlineConfirmButton
            inlineHairline(height: 16)
            inlineDragHandle
                .inlineProbe { controller.inlineLayoutProbe.confirmButton = $0 }
        }
        .padding(.horizontal, InlineToolbarStyle.pillPaddingH)
        .padding(.vertical, InlineToolbarStyle.pillPaddingV)
        .inlinePillSurface(radius: InlineToolbarStyle.pillRadius)
        .inlineProbe { controller.inlineLayoutProbe.primaryPill = $0 }
    }

    private func inlineHairline(height: CGFloat) -> some View {
        Rectangle()
            .fill(InlineToolbarStyle.hairline)
            .frame(width: 1, height: height)
            .padding(.horizontal, (InlineToolbarStyle.separatorWidth - 1) / 2)
    }

    /// A tool of the first pill: an ink line icon, on the accent wash while
    /// chosen. Its shortcut rides in the help tag, keeping the pill clean.
    private func inlineToolButton(_ tool: ScreenshotSupport.Tool) -> some View {
        let isActive = model.tool == tool
        let title = tool.screenshotTitle(strings)
        let shortcutLabel = ScreenshotSupport.Tool.shortcutLabel(
            for: tool, orderRaw: toolOrderRaw, bindingsRaw: bindingsRaw, enabled: toolShortcutsEnabled,
            capsLockOn: keyboard.capsLockOn)
        return Button {
            selectTool(tool)
        } label: {
            Image(systemName: tool.screenshotSymbolName)
                .font(.system(size: 15, weight: isActive ? .semibold : .medium))
                .frame(width: InlineToolbarStyle.toolWidth, height: InlineToolbarStyle.toolHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(InlineIconButtonStyle(active: isActive))
        .screenshotSafeHelp(shortcutLabel.map { "\(title)　\($0)" } ?? title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .inlineHoverName(title, hint: $hoverHint, enabled: !stripDragging)
    }

    /// The tools past what the first pill holds. It stays lit while the chosen
    /// tool is one of them.
    private func inlineOverflowMenu(_ tools: [ScreenshotSupport.Tool]) -> some View {
        let holdsActive = tools.contains(model.tool)
        return Menu {
            ForEach(tools, id: \.self) { tool in
                Toggle(isOn: Binding(get: { model.tool == tool },
                                     set: { _ in selectTool(tool) })) {
                    Label(tool.screenshotTitle(strings), systemImage: tool.screenshotSymbolName)
                }
            }
        } label: {
            Image(systemName: "chevron.forward.2")
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: InlineToolbarStyle.moreWidth, height: InlineToolbarStyle.toolHeight)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(InlineIconButtonStyle(active: holdsActive))
        .menuIndicator(.hidden)
        .screenshotSafeHelp(strings.moreTools)
        .accessibilityLabel(strings.moreTools)
        .inlineHoverName(strings.moreTools, hint: $hoverHint, enabled: !stripDragging)
    }

    /// A document-level action, not a tool: it changes the exported picture
    /// rather than the next mark, so it sits in the actions zone and the
    /// second level stays limited to the current mark's options.
    private var inlineWatermarkButton: some View {
        Button {
            commitEditingTextIfNeeded()
            watermarkPopoverShown.toggle()
        } label: {
            Image(systemName: "signature")
                .font(.system(size: 15, weight: .medium))
                .frame(width: InlineToolbarStyle.toolWidth, height: InlineToolbarStyle.toolHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(InlineIconButtonStyle(active: model.showsWatermark))
        .screenshotSafeHelp(strings.watermarkLabel)
        .accessibilityLabel(strings.watermarkLabel)
        .accessibilityAddTraits(model.showsWatermark ? .isSelected : [])
        .inlineHoverName(strings.watermarkLabel, hint: $hoverHint, enabled: !stripDragging)
        .popover(isPresented: $watermarkPopoverShown, arrowEdge: .bottom) {
            ScreenshotWatermarkPopover(model: model)
        }
    }

    /// Re-runs the pinned region as a scrolling capture: the editor leaves
    /// the screen first, so no frame photographs its own strip.
    /// Records the same region instead: the strip and mask retire, the
    /// recorder's countdown takes over, and the pill follows that recording.
    private var inlineRecordingButton: some View {
        Button {
            commitEditingTextIfNeeded()
            controller.startRecordingCapture()
        } label: {
            Image(systemName: "record.circle")
                .font(.system(size: 15, weight: .medium))
                .frame(width: InlineToolbarStyle.toolWidth, height: InlineToolbarStyle.toolHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(InlineIconButtonStyle())
        .screenshotSafeHelp(FeatureStrings.recorder(l10n.language).pageTitle)
        .accessibilityLabel(FeatureStrings.recorder(l10n.language).pageTitle)
        .inlineHoverName(FeatureStrings.recorder(l10n.language).pageTitle,
                         hint: $hoverHint, enabled: !stripDragging)
        .inlineProbe { controller.inlineLayoutProbe.recordingButton = $0 }
    }

    private var inlineScrollingButton: some View {
        Button {
            commitEditingTextIfNeeded()
            controller.startScrollingCapture()
        } label: {
            Image(systemName: "rectangle.stack")
                .font(.system(size: 15, weight: .medium))
                .frame(width: InlineToolbarStyle.toolWidth, height: InlineToolbarStyle.toolHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(InlineIconButtonStyle())
        .screenshotSafeHelp(strings.scrollingCaptureButton)
        .accessibilityLabel(strings.scrollingCaptureButton)
        .inlineHoverName(strings.scrollingCaptureButton, hint: $hoverHint, enabled: !stripDragging)
        .inlineProbe { controller.inlineLayoutProbe.scrollingButton = $0 }
    }

    /// Cancel discards the capture, exactly what Escape does here.
    private var inlineCancelButton: some View {
        Button {
            commitEditingTextIfNeeded()
            controller.discardAndClose()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: InlineToolbarStyle.actionSize, height: InlineToolbarStyle.actionSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(InlineIconButtonStyle(destructive: true))
        .screenshotSafeHelp(strings.discardConfirm + "  (⎋)")
        .accessibilityLabel(strings.discardConfirm)
        .inlineHoverName(strings.discardConfirm, hint: $hoverHint, enabled: !stripDragging)
        .inlineProbe { controller.inlineLayoutProbe.cancelButton = $0 }
    }

    /// Confirm copies the capture and closes: the one filled button of the
    /// strip, so the way out is plain at a glance.
    private var inlineConfirmButton: some View {
        Button {
            commitEditingTextIfNeeded()
            controller.copyToClipboard()
        } label: {
            Image(systemName: "checkmark")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: InlineToolbarStyle.actionSize, height: InlineToolbarStyle.actionSize)
                .background(Circle().fill(InlineToolbarStyle.accent))
                .contentShape(Circle())
        }
        .buttonStyle(InlinePressStyle())
        .screenshotSafeHelp(strings.copyButton + "  (⏎)")
        .accessibilityLabel(strings.copyButton)
        .inlineHoverName(strings.copyButton, hint: $hoverHint, enabled: !stripDragging)
    }

    // MARK: Hover names

    /// The bubble sits on the far side of the hovered button from the canvas
    /// and is not hit-testable; gone when the pointer leaves. The look is a
    /// HUD chip: a near-black vertical gradient with a hairline light rim, so
    /// it reads as a floating object rather than a flat label.
    private var inlineHoverHintBubble: some View {
        Group {
            if let hint = hoverHint {
                Text(hint.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(LinearGradient(colors: [Color(white: 0.18), Color(white: 0.09)],
                                                 startPoint: .top, endPoint: .bottom))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                            .shadow(color: .black.opacity(0.30), radius: 10, y: 3))
                    .fixedSize()
                    .transition(.opacity
                        .combined(with: .scale(scale: 0.94,
                                               anchor: controller.toolbarAbove ? .top : .bottom)))
            }
        }
        .allowsHitTesting(false)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { hintBubbleSize = $0 }
        .offset(x: hoverHintOffset.x, y: hoverHintOffset.y)
    }

    /// Centered on the hovered button, clamped inside the window.
    private var hoverHintOffset: CGPoint {
        guard let hint = hoverHint else { return .zero }
        let inset = InlineToolbarStyle.windowInset
        let maxX = max(inset, inlineRootSize.width - inset - hintBubbleSize.width)
        let x = min(max(hint.frame.midX - hintBubbleSize.width / 2, inset), maxX)
        let y = controller.toolbarAbove
            ? hint.frame.minY - hintBubbleSize.height - 6
            : hint.frame.maxY + 6
        return CGPoint(x: x, y: y)
    }

    /// What the second level holds, in order.
    private enum InlineChipKind {
        case history, zoom, arrowStyle, sticker, blurStyle, blurTextOnly, blurLevel,
             spotlightDim, colors, strokes, textSize, layers, shadow, crop, canvasFill, actions
    }

    /// One list builds the chips and tells the self-test how many to expect.
    /// The backdrop stays out: an in-place capture is the bare picture, on the
    /// canvas and in the export alike, so there would be nothing to set.
    private var inlineChipKinds: [InlineChipKind] {
        var kinds: [InlineChipKind] = [.history]
        if model.tool == .crop, model.cropDraft != nil {
            kinds.append(.crop)
        } else if model.tool == .expandCanvas {
            kinds.append(.canvasFill)
        } else {
            if showsArrowStyleControls { kinds.append(.arrowStyle) }
            if showsStickerControls { kinds.append(.sticker) }
            if showsBlurControls {
                kinds.append(.blurStyle)
                kinds.append(.blurTextOnly)
                if model.blurStyle.usesStrength { kinds.append(.blurLevel) }
            }
            if showsSpotlightControls { kinds.append(.spotlightDim) }
            if showsColorControls {
                kinds.append(.colors)
                kinds.append(showsTextSizeControls ? .textSize : .strokes)
            }
            if showsLayerControls { kinds.append(.layers) }
            if inlineShowsShadow { kinds.append(.shadow) }
        }
        // Zoom is a viewport action, not a property of the active tool: it
        // rides the select tool's otherwise sparse row instead of crowding
        // every drawing tool's options.
        if model.tool == .select { kinds.append(.zoom) }
        kinds.append(.actions)
        return kinds
    }

    /// Shadows fall from marks a tool draws, not from a blur or the canvas
    /// tools, so the switch shows only where it changes something.
    private var inlineShowsShadow: Bool {
        if model.tool != .select { return Self.shadowedTools.contains(model.tool) }
        guard let selectedID = model.selectedID,
              let selected = model.annotations.first(where: { $0.id == selectedID })
        else { return false }
        return Self.shadowedTools.contains(selected.tool)
    }

    private static let shadowedTools: Set<ScreenshotSupport.Tool> = [
        .arrow, .line, .freehand, .rect, .ellipse, .text, .sticker, .counter,
    ]

    /// The chips wrap to another line rather than run past the window.
    private var inlineChipRow: some View {
        let kinds = inlineChipKinds
        return InlineChipFlow(spacing: InlineToolbarStyle.chipSpacing,
                              lineSpacing: InlineToolbarStyle.chipRowSpacing) {
            ForEach(Array(kinds.enumerated()), id: \.offset) { index, kind in
                InlineChip(active: inlineChipIsActive(kind)) {
                    inlineChipContent(kind)
                }
                .inlineProbe { controller.inlineLayoutProbe.chipFrames[index] = $0 }
            }
        }
        .inlineProbe { controller.inlineLayoutProbe.chipRow = $0 }
        .onChange(of: kinds.count) { _, count in
            controller.inlineLayoutProbe.chipCount = count
        }
        .onAppear { controller.inlineLayoutProbe.chipCount = kinds.count }
    }

    private func inlineChipIsActive(_ kind: InlineChipKind) -> Bool {
        switch kind {
        case .blurTextOnly: model.blurTextOnly
        case .shadow: model.annotationShadowsEnabled
        default: false
        }
    }

    @ViewBuilder
    private func inlineChipContent(_ kind: InlineChipKind) -> some View {
        switch kind {
        case .history:
            HStack(spacing: 2) {
                inlineHistoryButton(backward: true)
                inlineHistoryButton(backward: false)
            }
        case .zoom:
            inlineZoomGroup
        case .arrowStyle:
            arrowStyleMenu(horizontalPadding: 0)
        case .sticker:
            stickerMenu(horizontalPadding: 0)
        case .blurStyle:
            blurStyleMenu(horizontalPadding: 0)
        case .blurTextOnly:
            blurTextOnlyButton(showsWell: false)
        case .blurLevel:
            blurLevelControl
        case .spotlightDim:
            spotlightDimControl
        case .colors:
            HStack(spacing: 0) {
                ForEach(ScreenshotSupport.ColorID.allCases, id: \.self) { colorDot($0, compact: true) }
                customColorDot(compact: true)
                eyedropperButton(compact: true)
            }
        case .strokes:
            HStack(spacing: 0) {
                ForEach(ScreenshotSupport.StrokeID.allCases, id: \.self) { strokeGlyph($0, compact: true) }
            }
        case .textSize:
            textSizeControl
        case .layers:
            HStack(spacing: 2) {
                layerButton(.backward, symbol: "square.2.layers.3d.bottom.filled",
                            label: strings.sendBackward)
                layerButton(.forward, symbol: "square.2.layers.3d.top.filled",
                            label: strings.bringForward)
            }
        case .shadow:
            annotationShadowButton(showsWell: false)
        case .crop:
            HStack(spacing: 8) {
                Button(strings.cancel) { model.tool = .select }
                Button(strings.cropApply) { model.applyCrop() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .screenshotSafeHelp("⏎")
            }
        case .canvasFill:
            expansionControlsContent
        case .actions:
            inlineActionsMenu
        }
    }

    private func inlineHistoryButton(backward: Bool) -> some View {
        let enabled = backward ? model.canUndo : model.canRedo
        return Button {
            commitEditingTextIfNeeded()
            if backward { model.undo() } else { model.redo() }
        } label: {
            Image(systemName: backward ? "arrow.uturn.backward" : "arrow.uturn.forward")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: InlineToolbarStyle.chipHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(InlineIconButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .screenshotSafeHelp(backward ? "⌘Z" : "⇧⌘Z")
        .accessibilityLabel(backward ? "⌘Z" : "⇧⌘Z")
    }

    /// Actual size (one image pixel per point), matching ⌘1, beside the zoom
    /// group so the row's right edge offers both endpoints.
    private var inlineZoomResetButton: some View {
        Button {
            model.zoomOverride = 1 / model.scale
        } label: {
            Image(systemName: "1.magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: InlineToolbarStyle.chipHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(InlineIconButtonStyle())
        .screenshotSafeHelp("100% · ⌘1")
        .accessibilityLabel("100%")
    }

    /// Save, pin and share: the actions that need no room on the first pill.
    private var inlineActionsMenu: some View {
        Menu {
            Button(strings.saveButton) {
                commitEditingTextIfNeeded()
                controller.save()
            }
            Button(strings.saveAsButton) {
                commitEditingTextIfNeeded()
                controller.saveAs()
            }
            Divider()
            Button(strings.pinButton) {
                commitEditingTextIfNeeded()
                controller.pin()
            }
            Button(strings.shareButton) {
                commitEditingTextIfNeeded()
                guard let url = controller.shareFile() else {
                    NSSound.beep()
                    return
                }
                shareAnchor.present([url]) { chosen in
                    if chosen { model.markExported() }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13.5, weight: .medium))
                .frame(width: 26, height: InlineToolbarStyle.chipHeight)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(InlineIconButtonStyle())
        .menuIndicator(.hidden)
        .screenshotSafeHelp(strings.saveButton + " / " + strings.pinButton
                            + " / " + strings.shareButton)
        .accessibilityLabel(strings.saveButton + " / " + strings.pinButton
                            + " / " + strings.shareButton)
    }

    /// The window's crown: the brand centered like the menu bar panel, the
    /// actions on the right, the trash for a capture not worth keeping.
    private var topBand: some View {
        ZStack {
            BrandMark(width: 40, tint: Color.primary.opacity(0.9))
            HStack {
                Spacer()
                actionCluster
            }
        }
        .frame(height: 38)
    }

    // MARK: - Artboard

    /// The stage behind the capture, shared by the editor chrome.
    private static let artboardFill = Color(nsColor: NSColor(name: nil) { appearance in
        // Follows the system look: the designed dark stage in dark mode, a
        // light gray one that keeps the capture card distinct in light mode.
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 0.118, alpha: 1)
            : NSColor(white: 0.93, alpha: 1)
    })

    private var artboard: some View {
        Rectangle()
            .fill(Self.artboardFill)
            .overlay {
                LinearGradient(colors: [Color.white.opacity(0.035), .clear],
                               startPoint: .top, endPoint: .bottom)
            }
            .allowsHitTesting(false)
            .ignoresSafeArea()
    }

    // MARK: - Canvas

    private var contentPixelSize: CGSize {
        let pad = model.backdropPaddingPixels
        return CGSize(width: model.imageSize.width + pad * 2,
                      height: model.imageSize.height + pad * 2)
    }

    private var canvasArea: some View {
        GeometryReader { proxy in
            // A click can change the selection, and with it the footer's
            // controls and row count. Until the drag ends the canvas and its
            // scroll view keep the region they started in, so neither the
            // fit nor a scroll offset clamped to a new height moves the
            // canvas under a still cursor and turns the click into a drag.
            let available = dragCanvasArea ?? proxy.size
            let zoom = zoomFactor(available: available)
            let canvasSize = CGSize(width: contentPixelSize.width * zoom,
                                    height: contentPixelSize.height * zoom)
            let insets = canvasInsets(available: available, canvas: canvasSize)
            // The document is the canvas plus its margins, so a small capture
            // lands centered and a long one scrolls inside the card.
            let document = CGSize(width: canvasSize.width + insets.leading + insets.trailing,
                                  height: canvasSize.height + insets.top + insets.bottom)
            CanvasScrollHost(
                documentSize: document,
                showsScrollers: inlineDetached,
                content: AnyView(
                    canvas(zoom: zoom, canvasSize: canvasSize, available: available)
                        .frame(width: canvasSize.width, height: canvasSize.height)
                        .padding(insets)
                ),
                onMagnify: { phase, magnification in
                    switch phase {
                    case .began:
                        magnifyBase = model.zoomOverride ?? model.currentDisplayZoom
                    case .changed:
                        if let base = magnifyBase {
                            model.setZoom(base * (1 + magnification))
                        }
                    default:
                        magnifyBase = nil
                    }
                },
                controller: controller.canvasScroll)
                .frame(width: available.width, height: available.height)
        }
        .clipped()
    }

    @State private var magnifyBase: CGFloat?

    // Margin around the capture inside its scroll region.
    private static let canvasMargin: CGFloat = 14

    /// The inline canvas sits exactly on the region, so it keeps no margin.
    private var canvasEdgeMargin: CGFloat {
        inlineRegionSize != nil ? 0 : Self.canvasMargin
    }

    private func zoomFactor(available: CGSize) -> CGFloat {
        if let expansionDragZoom { return expansionDragZoom }
        let zoom: CGFloat
        if let override = model.zoomOverride {
            zoom = override
        } else {
            let margin: CGFloat = model.tool == .expandCanvas ? 64 : canvasEdgeMargin
            let width = max(available.width - margin * 2, 80)
            let height = max(available.height - margin * 2, 80)
            let fit = min(width / max(contentPixelSize.width, 1),
                          height / max(contentPixelSize.height, 1))
            // Small captures grow to a practical editing size. This affects
            // only the canvas; exported pixels stay untouched.
            zoom = min(fit, 1)
        }
        // Pinch and scroll zoom start from what is actually on screen.
        model.currentDisplayZoom = zoom
        return zoom
    }

    private func canvasInsets(available: CGSize, canvas: CGSize) -> EdgeInsets {
        EdgeInsets(top: max((available.height - canvas.height) / 2, canvasEdgeMargin),
                   leading: max((available.width - canvas.width) / 2, canvasEdgeMargin),
                   bottom: max((available.height - canvas.height) / 2, Self.canvasMargin),
                   trailing: max((available.width - canvas.width) / 2, Self.canvasMargin))
    }

    private func canvas(zoom: CGFloat, canvasSize: CGSize, available: CGSize) -> some View {
        // In place the canvas is the region itself: square, like the mask
        // hole and the selection rectangle, so all three align pixel for
        // pixel. The full editor's corner preference belongs to the card on
        // a backdrop; a bare capture never inherits it.
        let inline = inlineRegionSize != nil
        let outerRadius: CGFloat = inline
            ? ScreenshotSupport.CaptureRegionChrome.cornerRadius
            : model.showsBackdrop ? 6 : 4
        return ZStack {
            if model.showsBackdrop {
                backdropFillView
                    .scaleEffect(1 + CGFloat(model.backdropStyle.blur) * 0.08)
                    .blur(radius: ScreenshotSupport.backdropBlurRadius(
                        for: contentPixelSize,
                        factor: CGFloat(model.backdropStyle.blur)) * zoom)
            }
            Canvas { context, size in
                context.withCGContext { cg in
                    drawContent(cg, size: size, zoom: zoom)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: outerRadius, style: .continuous))
        .overlay {
            // The in-place canvas draws only the shared blue line; the
            // windowed card keeps its hairline on the artboard.
            if inlineRegionSize == nil {
                RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
            }
        }
        // In place the glow rides on the border overlay alone (a second one
        // here would stack); the windowed card keeps its deeper stage shadow.
        .shadow(color: inline ? .clear : .black.opacity(0.30),
                radius: inline ? 0 : 24,
                y: inline ? 0 : 10)
        .shadow(color: .black.opacity(inline ? 0 : 0.18),
                radius: inline ? 0 : 3,
                y: inline ? 0 : 1)
        // The full editor's card fades and settles into place. In place there
        // is no entrance at all: the canvas lands on the very pixels the
        // selection hole was showing, so releasing the mouse changes nothing
        // the eye can see — an animated crossfade over the live desktop is
        // what read as a flash.
        .scaleEffect(inline || appeared ? 1 : 0.965)
        .opacity(inline || appeared ? 1 : 0)
        .onAppear {
            guard !inline else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                appeared = true
            }
        }
        .overlay(alignment: .topLeading) {
            if model.tool == .expandCanvas {
                // Both layers place themselves from the canvas's top left;
                // the overlay's own stack would center them on each other.
                ZStack(alignment: .topLeading) {
                    // The grips straddle the capture's edge. Without a backdrop the
                    // canvas ends there, so this takes presses and hover for the
                    // grips' outer half; the canvas gesture below handles them.
                    let reach = ScreenshotCanvasSupport.expansionGripReach
                    Color.clear
                        .frame(width: canvasSize.width + reach * 2, height: canvasSize.height + reach * 2)
                        .contentShape(Rectangle())
                        .offset(x: -reach, y: -reach)
                    let draft = model.expansionDraft ?? CGRect(origin: .zero, size: model.imageSize)
                    // The capture's own corners: the canvas clip alone, or the
                    // rounded card drawn on a backdrop.
                    ScreenshotCanvasExpansionPreview(originalSize: model.imageSize,
                                                     draft: draft, fill: model.expansionFill,
                                                     zoom: zoom, scale: model.scale,
                                                     cardCornerRadius: model.showsBackdrop
                                                         ? model.cardCornerPixels * zoom
                                                         : outerRadius)
                        .offset(x: (draft.minX + model.backdropPaddingPixels) * zoom,
                                y: (draft.minY + model.backdropPaddingPixels) * zoom)
                }
            }
        }
        .gesture(canvasGesture(zoom: zoom, available: available, canvasSize: canvasSize))
        .overlay(AnnotationLayerMenuOverlay(model: model,
                                            zoom: zoom,
                                            pad: model.backdropPaddingPixels))
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                if model.isPickingColor {
                    model.colorHoverPoint = imagePoint(from: location, zoom: zoom)
                    NSCursor.crosshair.set()
                } else {
                    updateHoverCursor(at: imagePoint(from: location, zoom: zoom),
                                      zoom: zoom,
                                      pannable: isPannable(canvas: canvasSize, available: available))
                }
            case .ended:
                if model.isPickingColor {
                    model.colorHoverPoint = nil
                } else {
                    NSCursor.arrow.set()
                }
            }
        }
        .overlay(alignment: .topLeading) {
            textEditorOverlay(zoom: zoom)
        }
        .overlay(alignment: .topLeading) {
            cropLoupeOverlay(zoom: zoom, canvasSize: canvasSize)
        }
        .overlay(alignment: .topLeading) {
            colorLoupeOverlay(zoom: zoom, canvasSize: canvasSize)
        }
    }

    /// The live backdrop layer, matching exactly what the exporter paints.
    @ViewBuilder
    private var backdropFillView: some View {
        switch model.backdropFill {
        case .none:
            EmptyView()
        case .colors(let components):
            if components.count == 1, let single = components.first {
                Color(.sRGB, red: single.red, green: single.green, blue: single.blue, opacity: 1)
            } else {
                LinearGradient(colors: components.map {
                    Color(.sRGB, red: $0.red, green: $0.green, blue: $0.blue, opacity: 1)
                }, startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        case .image(let image):
            // The overlay clips aspect-fill overflow to the backdrop bounds.
            Rectangle()
                .fill(.clear)
                .overlay {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                }
                .clipped()
        }
    }

    private func drawContent(_ cg: CGContext, size: CGSize, zoom: CGFloat) {
        let pad = model.backdropPaddingPixels * zoom
        let imageRect = CGRect(x: pad, y: pad,
                               width: model.imageSize.width * zoom,
                               height: model.imageSize.height * zoom)

        var cardPath: CGPath?
        if model.showsBackdrop {
            // The capture sits on the fill like a card: soft shadow and the
            // user's corner rounding, exactly what the exporter composes.
            let corner = model.cardCornerPixels * zoom
            let path = CGPath(roundedRect: imageRect,
                              cornerWidth: corner, cornerHeight: corner, transform: nil)
            cardPath = path
            let outlineCorner = model.cardOutlineCornerPixels * zoom
            let outline = CGPath(roundedRect: imageRect,
                                 cornerWidth: outlineCorner, cornerHeight: outlineCorner, transform: nil)
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: -5), blur: 18,
                         color: CGColor(gray: 0, alpha: 0.38))
            cg.addRect(CGRect(origin: .zero, size: size))
            cg.addPath(outline)
            cg.clip(using: .evenOdd)
            cg.addPath(outline)
            cg.setFillColor(CGColor(gray: 1, alpha: 1))
            cg.fillPath()
            cg.restoreGState()
        }

        func enterImageSpace() {
            cg.scaleBy(x: zoom, y: zoom)
            cg.translateBy(x: model.backdropPaddingPixels, y: model.backdropPaddingPixels)
            if model.showsBackdrop {
                // The exporter composes annotations before the backdrop, so they
                // never spill onto the margin; the live canvas must agree.
                cg.clip(to: CGRect(origin: .zero, size: model.imageSize))
            }
        }

        // The checkerboard shows where the picture is transparent. With a
        // backdrop on, the export shows the backdrop there, and so does this.
        // While the frame is being dragged the canvas paints nothing at all, so
        // the mask's still shows through the hole: an opaque checker there
        // would turn the screen into a grid for the length of the drag.
        let hidesPixels = model.hidesPixels
        let showsChecker = !model.showsBackdrop && !hidesPixels
        if showsChecker {
            cg.setFillColor(ScreenshotCanvasExpansionPreview.checker)
            cg.fill(imageRect)
        }

        // Blur areas replace the pixels under them. With any on the canvas,
        // the capture and its annotations draw in a layer of their own, as
        // the exporter flattens them, so that never reaches the card's
        // shadow, the backdrop or the checkerboard. A spotlight dims only
        // what is painted below it, so over the checkerboard it needs the
        // layer too, or transparent parts the export keeps would darken here.
        // Without either, the layer is skipped, since it costs a canvas-sized
        // buffer on every redraw.
        let isolatesContent = model.annotations.contains {
            $0.tool == .pixelate || (showsChecker && $0.tool == .spotlight)
        }
        if isolatesContent { cg.beginTransparencyLayer(auxiliaryInfo: nil) }
        if hidesPixels {
            // Nothing of the capture is painted; the annotations below still
            // are, so marks stay on the frame as it slides.
        } else if let cardPath {
            cg.saveGState()
            cg.addPath(cardPath)
            cg.clip()
            drawImageUpright(cg, in: imageRect, canvasHeight: size.height)
            cg.restoreGState()
        } else {
            drawImageUpright(cg, in: imageRect, canvasHeight: size.height)
        }
        cg.saveGState()
        enterImageSpace()
        ScreenshotRenderer.drawAnnotations(model.annotations,
                                           in: cg,
                                           blurSources: model.blurSources,
                                           imageSize: model.imageSize,
                                           scale: model.scale,
                                           annotationShadowsEnabled: model.annotationShadowsEnabled,
                                           skippingText: model.editingTextID,
                                           spotlightDimStrength: model.spotlightDimStrength)
        cg.restoreGState()
        if isolatesContent { cg.endTransparencyLayer() }

        cg.saveGState()
        enterImageSpace()
        ScreenshotRenderer.drawWatermark(model.watermarkStyle,
                                         image: model.watermarkImage,
                                         in: cg,
                                         imageSize: model.imageSize,
                                         scale: model.scale,
                                         shadowsEnabled: model.annotationShadowsEnabled,
                                         cornerRadius: model.showsBackdrop
                                             ? model.cardCornerPixels : 0)
        drawTextSelection(cg)
        drawSelectionChrome(cg)
        drawCropChrome(cg, canvasSize: size, zoom: zoom)
        cg.restoreGState()
    }

    /// Highlight for recognized words selected on the canvas.
    private func drawTextSelection(_ cg: CGContext) {
        guard !model.selectedWordIndexes.isEmpty else { return }
        cg.setFillColor(CGColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 0.32))
        for index in model.selectedWordIndexes where model.textWords.indices.contains(index) {
            let rect = model.textWords[index].rect.insetBy(dx: -1.5 * model.scale,
                                                           dy: -1.5 * model.scale)
            let path = CGPath(roundedRect: rect,
                              cornerWidth: 2 * model.scale, cornerHeight: 2 * model.scale,
                              transform: nil)
            cg.addPath(path)
            cg.fillPath()
        }
    }

    private func drawImageUpright(_ cg: CGContext, in rect: CGRect, canvasHeight: CGFloat) {
        cg.saveGState()
        cg.translateBy(x: 0, y: canvasHeight)
        cg.scaleBy(x: 1, y: -1)
        let flipped = CGRect(x: rect.minX,
                             y: canvasHeight - rect.maxY,
                             width: rect.width,
                             height: rect.height)
        cg.draw(model.baseImage, in: flipped)
        cg.restoreGState()
    }

    // MARK: - Gestures

    private func canvasGesture(zoom: CGFloat, available: CGSize, canvasSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if model.isPickingColor {
                    model.colorHoverPoint = imagePoint(from: value.location, zoom: zoom)
                    return
                }
                // Space turns the drag into a pan of the viewport: the canvas
                // slides under the pointer instead of a mark following it.
                if pan.inFlight {
                    // Screen points, not the gesture's own translation: the
                    // canvas moves under the pointer while panning, so a
                    // canvas-space delta feeds back into the scroll and made
                    // the image flash. Screen points stay put.
                    let current = NSEvent.mouseLocation
                    let delta = CGSize(width: pan.lastScreenPoint.x - current.x,
                                       height: current.y - pan.lastScreenPoint.y)
                    pan.lastScreenPoint = current
                    controller.canvasScroll.scroll(by: delta)
                    return
                }
                if pan.movingFrame {
                    let current = NSEvent.mouseLocation
                    controller.moveInlineRegion(
                        by: CGSize(width: current.x - pan.frameStartScreen.x,
                                   height: current.y - pan.frameStartScreen.y))
                    return
                }
                if !dragInFlight, Self.spaceIsHeld {
                    pan.inFlight = true
                    pan.lastScreenPoint = NSEvent.mouseLocation
                    NSCursor.closedHand.set()
                    return
                }
                // The select tool doubles as the hand once zoom pushes the
                // canvas past its viewport: a drag panning there must not be
                // vetoed by text under the pointer. It waits a few points so
                // a plain click still clears the selection.
                let startPoint = imagePoint(from: value.startLocation, zoom: zoom)
                if !dragInFlight,
                   startsPan(at: startPoint, canvasSize: canvasSize, available: available) {
                    if hypot(value.translation.width, value.translation.height) >= 3 {
                        commitEditingTextIfNeeded()
                        // 就地编辑且画布未被放大时，空白处拖动的是整个选区框：
                        // 选框边缘让给了拖边改大小，整框移动改由画布空白承担。
                        // 放大后这里的拖动仍归视口平移。
                        if inlineRegionSize != nil, !inlineDetached,
                           !isPannable(canvas: canvasSize, available: available),
                           controller.beginInlineRegionMove() {
                            pan.movingFrame = true
                            pan.frameStartScreen = NSEvent.mouseLocation
                            NSCursor.closedHand.set()
                            return
                        }
                        pan.inFlight = true
                        pan.lastScreenPoint = NSEvent.mouseLocation
                        NSCursor.closedHand.set()
                    }
                    return
                }
                let point = imagePoint(from: value.location, zoom: zoom)
                if !dragInFlight {
                    if model.tool == .expandCanvas { expansionDragZoom = zoom }
                    dragInFlight = true
                    drag.begin(at: value.startLocation)
                    dragCanvasArea = available
                    commitEditingTextIfNeeded()
                    model.beginDrag(at: imagePoint(from: value.startLocation, zoom: zoom))
                    if value.location != value.startLocation {
                        model.continueDrag(to: point)
                    }
                } else {
                    model.continueDrag(to: point)
                }
                drag.update(to: value.location)
            }
            .onEnded { value in
                if model.isPickingColor {
                    model.applyPickedColor(at: imagePoint(from: value.location, zoom: zoom))
                    return
                }
                if pan.inFlight {
                    pan.inFlight = false
                    NSCursor.arrow.set()
                    return
                }
                if pan.movingFrame {
                    pan.movingFrame = false
                    controller.endInlineRegionMove()
                    updateHoverCursor(at: imagePoint(from: value.location, zoom: zoom),
                                      zoom: zoom,
                                      pannable: isPannable(canvas: canvasSize, available: available))
                    return
                }
                let startPoint = imagePoint(from: value.startLocation, zoom: zoom)
                if !dragInFlight,
                   startsPan(at: startPoint, canvasSize: canvasSize, available: available) {
                    // A click on empty canvas still clears the selection.
                    commitEditingTextIfNeeded()
                    model.beginDrag(at: startPoint)
                    model.endDrag(at: imagePoint(from: value.location, zoom: zoom), isTap: true)
                    return
                }
                defer { expansionDragZoom = nil }
                dragInFlight = false
                dragCanvasArea = nil
                let point = imagePoint(from: value.location, zoom: zoom)
                drag.update(to: value.location)
                if model.tool == .expandCanvas { model.continueDrag(to: point) }
                let isTap = drag.isTap(for: model.tool)
                if isTap, model.tool == .text || model.tool == .sticker || model.tool == .counter,
                   !CGRect(origin: .zero, size: model.imageSize).contains(point) {
                    return
                }
                model.endDrag(at: point, isTap: isTap)
            }
    }

    /// Space, read from the keyboard's live state: it is not a modifier, so
    /// a gesture cannot see it in `modifierFlags`.
    private static var spaceIsHeld: Bool {
        CGEventSource.keyState(.hidSystemState, key: 49)
    }

    private func imagePoint(from viewPoint: CGPoint, zoom: CGFloat) -> CGPoint {
        let pad = model.backdropPaddingPixels
        return CGPoint(x: viewPoint.x / zoom - pad, y: viewPoint.y / zoom - pad)
    }

    /// Once zoom makes the canvas larger than its viewport, the select tool's
    /// drag belongs to the viewport. At fit there is nothing to pan, so text
    /// selection keeps the drag instead.
    private func startsPan(at start: CGPoint, canvasSize: CGSize, available: CGSize) -> Bool {
        guard model.tool == .select else { return false }
        if isPannable(canvas: canvasSize, available: available) {
            // ⌥ keeps range selection of recognized text reachable while the
            // zoomed canvas gives the plain drag to panning.
            if NSEvent.modifierFlags.contains(.option), model.wordIndex(at: start) != nil {
                return false
            }
            return !model.hasMark(at: start)
        }
        return !model.hasSelectionTarget(at: start)
    }

    private func isPannable(canvas: CGSize, available: CGSize) -> Bool {
        canvas.width > available.width + 0.5 || canvas.height > available.height + 0.5
    }

    private func updateHoverCursor(at point: CGPoint, zoom: CGFloat, pannable: Bool) {
        // 选框边缘是拖边改大小的抓取带：光标必须和按下后的动作一致，所以用
        // 屏幕坐标问同一套边命中，工具自己的十字/手形不得盖过它。
        if !inlineDetached, inlineRegionSize != nil {
            let edges = controller.inlineResizeEdges(at: NSEvent.mouseLocation)
            if !edges.isEmpty {
                InlineResizeCursor.cursor(for: edges).set()
                return
            }
        }
        // The same rule a press follows: a spotlight region offers only its
        // handles and edge while its tool is active, and expanding the canvas
        // never moves a mark.
        if model.tool != .select, model.tool != .expandCanvas,
           model.selectedAnnotationOwns(point, includingInterior: model.tool != .spotlight) {
            NSCursor.openHand.set()
        } else if model.tool != .select {
            NSCursor.crosshair.set()
        } else if model.hasMark(at: point) {
            NSCursor.arrow.set()
        } else if pannable, NSEvent.modifierFlags.contains(.option),
                  model.wordIndex(at: point) != nil {
            NSCursor.iBeam.set()
        } else if pannable {
            // A drag moves the zoomed viewport even over text.
            NSCursor.openHand.set()
        } else if model.wordIndex(at: point) != nil {
            // Recognized text under the cursor reads as text.
            NSCursor.iBeam.set()
        } else {
            // Empty canvas drags the viewport with the select tool.
            NSCursor.openHand.set()
        }
    }

    // MARK: - Crop loupe

    private static let cropLoupeSize: CGFloat = 72

    @ViewBuilder
    private func cropLoupeOverlay(zoom: CGFloat, canvasSize: CGSize) -> some View {
        if let point = model.cropLoupePoint {
            // A crop edge sits between pixels, not on one, so this loupe wants an
            // even sample side to put that edge in the middle of the frame — the
            // opposite of what the capture loupe's color read needs.
            let sourceRect = ScreenshotSupport.cropLoupeSampleRect(
                around: point,
                imageSize: model.imageSize,
                sideLength: 14,
                centredOnPixel: false)
            if let sample = model.baseImage.cropping(to: sourceRect) {
                let size = Self.cropLoupeSize
                let crossX = min(max((point.x - sourceRect.minX) / sourceRect.width * size, 0.5),
                                 size - 0.5)
                let crossY = min(max((point.y - sourceRect.minY) / sourceRect.height * size, 0.5),
                                 size - 0.5)
                ZStack(alignment: .topLeading) {
                    Image(decorative: sample, scale: 1)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: size, height: size)
                    Rectangle()
                        .fill(Color.black.opacity(0.72))
                        .frame(width: 1, height: size)
                        .offset(x: crossX - 0.5)
                    Rectangle()
                        .fill(Color.black.opacity(0.72))
                        .frame(width: size, height: 1)
                        .offset(y: crossY - 0.5)
                    Circle()
                        .strokeBorder(Color.white, lineWidth: 1)
                        .background(Circle().fill(Color.black.opacity(0.3)))
                        .frame(width: 7, height: 7)
                        .offset(x: crossX - 3.5, y: crossY - 3.5)
                }
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5)
                )
                .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
                .position(cropLoupePosition(for: point, zoom: zoom, canvasSize: canvasSize))
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
    }

    private func cropLoupePosition(for point: CGPoint,
                                   zoom: CGFloat,
                                   canvasSize: CGSize) -> CGPoint {
        let size = Self.cropLoupeSize
        let half = size / 2
        let gap: CGFloat = 14
        let pad = model.backdropPaddingPixels
        let anchor = CGPoint(x: (point.x + pad) * zoom,
                             y: (point.y + pad) * zoom)
        var x = anchor.x + half + gap
        var y = anchor.y - half - gap
        if x + half > canvasSize.width { x = anchor.x - half - gap }
        if y - half < 0 { y = anchor.y + half + gap }
        if canvasSize.width >= size {
            x = min(max(x, half), canvasSize.width - half)
        } else {
            x = canvasSize.width / 2
        }
        if canvasSize.height >= size {
            y = min(max(y, half), canvasSize.height - half)
        } else {
            y = canvasSize.height / 2
        }
        return CGPoint(x: x, y: y)
    }

    // MARK: - Eyedropper loupe

    private static let colorLoupeCardSize = CGSize(width: 132, height: 138)
    private static let colorLoupeSurface = Color(white: 0.12).opacity(0.94)

    /// The capture's pixel under the pointer, magnified with its value, so a
    /// color is chosen by seeing it rather than by guessing at the image.
    @ViewBuilder
    private func colorLoupeOverlay(zoom: CGFloat, canvasSize: CGSize) -> some View {
        if model.isPickingColor,
           let point = model.colorHoverPoint,
           let picked = model.sampledColor(at: point) {
            let sourceRect = ScreenshotSupport.cropLoupeSampleRect(
                around: point,
                imageSize: model.imageSize,
                sideLength: 14,
                centredOnPixel: true)
            if let sample = model.baseImage.cropping(to: sourceRect) {
                let size = Self.cropLoupeSize
                let frame = CGRect(x: 0, y: 0, width: size, height: size)
                let target = ScreenshotSupport.captureLoupeTargetPixelRect(
                    around: point, source: sourceRect, frame: frame)
                VStack(spacing: 5) {
                    ZStack(alignment: .topLeading) {
                        Image(decorative: sample, scale: 1)
                            .resizable()
                            .interpolation(.none)
                            .frame(width: size, height: size)
                        Rectangle()
                            .strokeBorder(Color.white, lineWidth: 1.5)
                            .frame(width: max(target.width, 3), height: max(target.height, 3))
                            .offset(x: target.minX, y: target.minY)
                    }
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5)
                    )
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(Color(.sRGB, red: picked.red, green: picked.green,
                                        blue: picked.blue, opacity: 1))
                            .frame(width: 12, height: 12)
                            .overlay(
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5)
                            )
                        Text(colorCopyFlash ? strings.colorCopied : picked.hexString)
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    Text(picked.rgbText)
                        .font(.system(size: 9, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                    Text(strings.colorCopyHint)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                .frame(width: Self.colorLoupeCardSize.width,
                       height: Self.colorLoupeCardSize.height)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Self.colorLoupeSurface)
                )
                .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
                .position(colorLoupePosition(for: point, zoom: zoom, canvasSize: canvasSize))
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                .task(id: model.colorCopiedAt) {
                    guard model.colorCopiedAt != nil else { return }
                    colorCopyFlash = true
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    colorCopyFlash = false
                }
            }
        }
    }

    private func colorLoupePosition(for point: CGPoint,
                                    zoom: CGFloat,
                                    canvasSize: CGSize) -> CGPoint {
        let card = Self.colorLoupeCardSize
        let halfWidth = card.width / 2
        let halfHeight = card.height / 2
        let gap: CGFloat = 16
        let pad = model.backdropPaddingPixels
        let anchor = CGPoint(x: (point.x + pad) * zoom,
                             y: (point.y + pad) * zoom)
        var x = anchor.x + halfWidth + gap
        var y = anchor.y - halfHeight - gap
        if x + halfWidth > canvasSize.width { x = anchor.x - halfWidth - gap }
        if y - halfHeight < 0 { y = anchor.y + halfHeight + gap }
        x = min(max(x, halfWidth), max(halfWidth, canvasSize.width - halfWidth))
        y = min(max(y, halfHeight), max(halfHeight, canvasSize.height - halfHeight))
        return CGPoint(x: x, y: y)
    }

    // MARK: - Selection and crop chrome

    private func drawSelectionChrome(_ cg: CGContext) {
        guard let selectedID = model.selectedID,
              let selected = model.annotations.first(where: { $0.id == selectedID })
        else { return }
        // 正在输入的文本框已由就地编辑器画实线框，再叠一层虚线选框会成双框。
        if selected.tool == .text, model.editingTextID == selected.id { return }
        let scale = model.scale
        cg.setStrokeColor(CGColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 0.9))
        cg.setLineWidth(1.5 * scale)
        cg.setLineDash(phase: 0, lengths: [4 * scale, 3 * scale])
        if selected.points.count >= 2, selected.tool != .freehand {
            for point in selected.points.prefix(2) {
                cg.setFillColor(CGColor(gray: 1, alpha: 1))
                let handle = CGRect(x: point.x - 4 * scale, y: point.y - 4 * scale,
                                    width: 8 * scale, height: 8 * scale)
                cg.fillEllipse(in: handle)
                cg.strokeEllipse(in: handle)
            }
            return
        }
        let box = selected.tool == .counter
            ? counterBox(selected)
            : selected.rect.insetBy(dx: -3 * scale, dy: -3 * scale)
        cg.stroke(box)
        cg.setLineDash(phase: 0, lengths: [])
        if selected.tool.resizesWithHandles {
            for handle in ScreenshotSupport.Handle.allCases {
                let position = handle.position(in: selected.rect)
                let dot = CGRect(x: position.x - 3.5 * scale, y: position.y - 3.5 * scale,
                                 width: 7 * scale, height: 7 * scale)
                cg.setFillColor(CGColor(gray: 1, alpha: 1))
                cg.fillEllipse(in: dot)
                cg.strokeEllipse(in: dot)
            }
        }
    }

    private func counterBox(_ annotation: ScreenshotSupport.Annotation) -> CGRect {
        let diameter = ScreenshotSupport.counterDiameter(for: annotation.renderReferenceSize ?? model.imageSize, scale: 1)
        return CGRect(x: annotation.rect.midX - diameter / 2,
                      y: annotation.rect.midY - diameter / 2,
                      width: diameter,
                      height: diameter).insetBy(dx: -3, dy: -3)
    }

    private func drawCropChrome(_ cg: CGContext, canvasSize: CGSize, zoom: CGFloat) {
        guard model.tool == .crop, let draft = model.cropDraft else { return }
        let scale = model.scale
        let pad = model.backdropPaddingPixels
        cg.setFillColor(CGColor(gray: 0, alpha: 0.45))
        cg.beginPath()
        cg.addRect(CGRect(x: -pad, y: -pad,
                          width: canvasSize.width / zoom, height: canvasSize.height / zoom))
        cg.addRect(draft)
        cg.fillPath(using: .evenOdd)
        cg.setStrokeColor(CGColor(gray: 1, alpha: 0.95))
        cg.setLineWidth(1.5 * scale)
        cg.stroke(draft)
        for handle in ScreenshotSupport.Handle.allCases {
            let position = handle.position(in: draft)
            let radius = 4 * scale
            // A crop grip belongs to the edge itself. Do not push full-image
            // grips inward just to keep the entire circle visible.
            let dot = CGRect(x: position.x - radius, y: position.y - radius,
                             width: 8 * scale, height: 8 * scale)
            cg.setFillColor(CGColor(gray: 1, alpha: 1))
            cg.fillEllipse(in: dot)
        }
    }

    // MARK: - Inline text editing

    @ViewBuilder
    private func textEditorOverlay(zoom: CGFloat) -> some View {
        if let editingID = model.editingTextID,
           let annotation = model.annotations.first(where: { $0.id == editingID }) {
            let fontSize = max(11, ScreenshotRenderer.fontSize(for: annotation.textSize,
                                                               scale: model.scale) * zoom)
            let pad = model.backdropPaddingPixels
            // The capture's edge, not the window, is the right margin: lines
            // wrap there and the field hugs its text vertically downward, so
            // nothing paints outside the region and an empty field is not a
            // band across it.
            let wrap = ScreenshotSupport.textWrapWidth(originX: annotation.rect.minX,
                                                       imageWidth: model.imageSize.width,
                                                       scale: model.scale)
            let liveText = liveEditingTextID == editingID ? liveEditingText : model.editingText
            let layout = ScreenshotRenderer.textLayout(liveText,
                                                       textSize: annotation.textSize,
                                                       scale: model.scale,
                                                       wrapWidth: wrap)
            let innerWidth = min(max(layout.width * zoom, 118), wrap * zoom)
            InlineTextEditor(text: $model.editingText,
                             placeholder: strings.textPlaceholder,
                             font: .systemFont(ofSize: fontSize, weight: .semibold),
                             textColor: ScreenshotRenderer.nsColor(for: annotation),
                             onCommit: { model.commitText(editingID) },
                             onLiveTextChange: { text in
                                 liveEditingTextID = editingID
                                 liveEditingText = text
                             })
                .frame(width: innerWidth, height: layout.height * zoom)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1)
                )
                .offset(x: (annotation.rect.minX + pad) * zoom - 6,
                        y: (annotation.rect.minY + pad) * zoom - 3)
        }
    }

    private func commitEditingTextIfNeeded() {
        if let editingID = model.editingTextID {
            model.commitText(editingID)
        }
    }

    // MARK: - Tool rail

    private var orderedTools: [ScreenshotSupport.Tool] {
        ScreenshotSupport.Tool.ordered(from: toolOrderRaw)
    }

    private var toolRail: some View {
        let tools = orderedTools
        let layout = ScreenshotSupport.ToolRailLayout(
            toolCount: tools.count,
            height: ScreenshotSupport.toolRailHeight(column: railColumnHeight, footer: footerHeight))
        return VStack(spacing: layout.spacing) {
            ForEach(tools.prefix(layout.visibleTools), id: \.self) { tool in
                railButton(tool, height: layout.rowHeight)
            }
            if layout.visibleTools < tools.count {
                railOverflowMenu(Array(tools.dropFirst(layout.visibleTools)), height: layout.rowHeight)
            }
            Divider()
                .frame(width: 22)
                .padding(.vertical, 2)
            Button {
                toolOptionsShown.toggle()
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 33, height: layout.rowHeight)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(toolOptionsShown
                                    ? Color.accentColor.opacity(0.22) : .clear)
                    )
                    .foregroundStyle(toolOptionsShown ? Color.accentColor : Color.secondary)
                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.borderless)
            .screenshotSafeHelp(strings.toolShortcutsTitle)
            .accessibilityLabel(strings.toolShortcutsTitle)
            .popover(isPresented: $toolOptionsShown, arrowEdge: .leading) {
                ScreenshotToolOrderControls(orderRaw: $toolOrderRaw,
                                            shortcutsEnabled: $toolShortcutsEnabled)
                    .padding(14)
                    .frame(width: 340)
            }
        }
        .padding(5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 16, y: 5)
    }

    private func selectTool(_ tool: ScreenshotSupport.Tool) {
        commitEditingTextIfNeeded()
        model.tool = tool
    }

    private func railButton(_ tool: ScreenshotSupport.Tool, height: CGFloat) -> some View {
        let isActive = model.tool == tool
        let isHovered = hoveredTool == tool
        let shortcutLabel = ScreenshotSupport.Tool.shortcutLabel(
            for: tool, orderRaw: toolOrderRaw, bindingsRaw: bindingsRaw, enabled: toolShortcutsEnabled,
            capsLockOn: keyboard.capsLockOn)
        return Button {
            selectTool(tool)
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: tool.screenshotSymbolName)
                    .font(.system(size: 13.5, weight: .medium))
                    .symbolEffect(.bounce, value: isActive)
                    .frame(width: 33, height: height)
                if let shortcutLabel {
                    Text(shortcutLabel)
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .fixedSize()
                        .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                        .padding(2)
                        .opacity(isHovered || isActive ? 0.9 : 0.55)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isActive
                            ? Color.accentColor.opacity(0.22)
                            : isHovered ? Color.primary.opacity(0.08) : .clear)
            )
            .foregroundStyle(isActive ? Color.accentColor : Color.primary.opacity(0.85))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .scaleEffect(isHovered && !isActive ? 1.06 : 1)
        }
        .buttonStyle(.borderless)
        .onHover { inside in
            withAnimation(.spring(response: 0.2, dampingFraction: 0.8)) {
                hoveredTool = inside ? tool : (hoveredTool == tool ? nil : hoveredTool)
            }
        }
        .screenshotSafeHelp(tool.screenshotTitle(strings)
            + (shortcutLabel.map { "  (\($0))" } ?? ""))
        .accessibilityLabel(tool.screenshotTitle(strings)
            + (shortcutLabel.map { "  (\($0))" } ?? ""))
    }

    /// The tools past the rail's last row, behind the chevron a toolbar shows
    /// for items that do not fit. It stays lit while one of them is active.
    private func railOverflowMenu(_ tools: [ScreenshotSupport.Tool], height: CGFloat) -> some View {
        let holdsActive = tools.contains(model.tool)
        return Menu {
            ForEach(tools, id: \.self) { tool in
                Toggle(isOn: Binding(get: { model.tool == tool }, set: { _ in selectTool(tool) })) {
                    Label(tool.screenshotTitle(strings), systemImage: tool.screenshotSymbolName)
                }
            }
        } label: {
            Image(systemName: "chevron.forward.2")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 33, height: height)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(holdsActive ? Color.accentColor.opacity(0.22) : .clear)
                )
                .foregroundStyle(holdsActive ? Color.accentColor : Color.secondary)
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        // A borderless menu draws its label as a small pop-up button; a
        // plain one keeps the whole row as the target, like the other tools.
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .screenshotSafeHelp(strings.moreTools)
        .accessibilityLabel(strings.moreTools)
    }

    // MARK: - QR code (shown only when the capture holds one)

    /// Opens the shared result panel that spells out the code's content, with
    /// copy and open actions.
    private var qrControl: some View {
        Button {
            controller.showQRResult()
        } label: {
            Image(systemName: "qrcode")
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.borderless)
        .tint(.accentColor)
        .screenshotSafeHelp(l10n.s.qrResultTitle)
        .accessibilityLabel(l10n.s.qrResultTitle)
    }

    // MARK: - Action cluster (top right)

    private var actionCluster: some View {
        HStack(spacing: 4) {
            Button {
                RecentCaptureService.shared.showHistoryWindow()
            } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .screenshotSafeHelp(recentCapturesTitle)
            .accessibilityLabel(recentCapturesTitle)

            Divider().frame(height: 16).padding(.horizontal, 3)

            Button {
                controller.discardAndClose()
            } label: {
                Image(systemName: "trash")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .screenshotSafeHelp(strings.discardConfirm)
            .accessibilityLabel(strings.discardConfirm)

            Divider().frame(height: 16).padding(.horizontal, 3)

            Button {
                commitEditingTextIfNeeded()
                model.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .disabled(!model.canUndo)
            Button {
                commitEditingTextIfNeeded()
                model.redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .disabled(!model.canRedo)

            if model.qrReading != nil {
                Divider().frame(height: 16).padding(.horizontal, 3)
                qrControl
                    .transition(.scale.combined(with: .opacity))
            }

            Divider().frame(height: 16).padding(.horizontal, 3)

            Button {
                commitEditingTextIfNeeded()
                controller.pin()
            } label: {
                Image(systemName: "pin")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .screenshotSafeHelp(strings.pinButton + "  (⌘P)")
            .accessibilityLabel(strings.pinButton)

            Divider().frame(height: 16).padding(.horizontal, 3)

            Button {
                commitEditingTextIfNeeded()
                guard let url = controller.shareFile() else {
                    NSSound.beep()
                    return
                }
                shareAnchor.present([url]) { chosen in
                    if chosen { model.markExported() }
                }
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .background(ShelfSharePickerAnchor(anchor: shareAnchor))
            .screenshotSafeHelp(strings.shareButton)
            .accessibilityLabel(strings.shareButton)

            Divider().frame(height: 16).padding(.horizontal, 3)

            Menu {
                Button(strings.saveButton) {
                    commitEditingTextIfNeeded()
                    controller.save()
                }
                Button(strings.saveAsButton) {
                    commitEditingTextIfNeeded()
                    controller.saveAs()
                }
                if shelfEnabled, shelfAvailable {
                    Button(strings.addToShelfButton) {
                        commitEditingTextIfNeeded()
                        controller.addToShelf()
                    }
                }
            } label: {
                Text(strings.saveButton)
            } primaryAction: {
                commitEditingTextIfNeeded()
                controller.save()
            }
            .fixedSize()
            .screenshotSafeHelp("⌘S")

            Button(strings.copyButton) {
                commitEditingTextIfNeeded()
                controller.copyToClipboard()
            }
            .buttonStyle(.borderedProminent)
            .screenshotSafeHelp("⏎")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.16), radius: 14, y: 4)
    }

    // MARK: - Bottom row

    private var showsColorControls: Bool {
        switch model.tool {
        case .arrow, .line, .rect, .ellipse, .freehand, .highlight, .text, .counter, .redact:
            return true
        case .select:
            guard let selectedID = model.selectedID,
                  let selected = model.annotations.first(where: { $0.id == selectedID })
            else { return false }
            return selected.tool != .sticker
                && selected.tool != .image
                && selected.tool != .pixelate
                && selected.tool != .spotlight
        case .sticker, .pixelate, .crop, .spotlight, .image, .expandCanvas:
            return false
        }
    }

    /// A picked region keeps the dim control, so its strength changes
    /// without going back to the tool.
    private var showsSpotlightControls: Bool {
        if model.tool == .spotlight { return true }
        guard model.tool == .select,
              let selectedID = model.selectedID,
              let selected = model.annotations.first(where: { $0.id == selectedID })
        else { return false }
        return selected.tool == .spotlight
    }

    private var showsBlurControls: Bool {
        if model.tool == .pixelate { return true }
        guard model.tool == .select,
              let selectedID = model.selectedID,
              let selected = model.annotations.first(where: { $0.id == selectedID })
        else { return false }
        return selected.tool == .pixelate
    }

    /// Text takes a point size where shapes take a thickness.
    private var showsTextSizeControls: Bool {
        if model.tool == .text { return true }
        guard model.tool == .select,
              let selectedID = model.selectedID,
              let selected = model.annotations.first(where: { $0.id == selectedID })
        else { return false }
        return selected.tool == .text
    }

    private var showsArrowStyleControls: Bool {
        if model.tool == .arrow { return true }
        guard model.tool == .select,
              let selectedID = model.selectedID,
              let selected = model.annotations.first(where: { $0.id == selectedID })
        else { return false }
        return selected.tool == .arrow
    }

    /// Depth only means something when there is another shape to pass. The
    /// buttons stay while there is, dimmed until a shape is picked, so picking
    /// or dropping a shape never adds or removes them, and an empty editor
    /// keeps no gap for them. A shape still being drawn counts once it lands.
    private var showsLayerControls: Bool {
        model.annotations.lazy.filter { $0.id != model.draftID }.count > 1
    }

    /// Each direction dims on its own once the shape reaches that end, so the
    /// buttons never offer a move that would do nothing.
    private func canMoveSelected(_ move: ScreenshotSupport.LayerMove) -> Bool {
        guard let selectedID = model.selectedID else { return false }
        return ScreenshotSupport.canReorder(model.annotations, moving: selectedID, move)
    }

    private func layerButton(_ move: ScreenshotSupport.LayerMove,
                             symbol: String,
                             label: String) -> some View {
        Button {
            commitEditingTextIfNeeded()
            model.moveSelected(move)
        } label: {
            Image(systemName: symbol)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.borderless)
        .disabled(!canMoveSelected(move))
        .screenshotSafeHelp(label)
        .accessibilityLabel(label)
    }

    private var showsStickerControls: Bool {
        if model.tool == .sticker { return true }
        guard model.tool == .select,
              let selectedID = model.selectedID,
              let selected = model.annotations.first(where: { $0.id == selectedID })
        else { return false }
        return selected.tool == .sticker
    }

    private var bottomRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 10) {
                infoChip
                Spacer(minLength: 6)
                contextualBar
                Spacer(minLength: 6)
                zoomChip
            }
            // Small captures open at the minimum window width. Keep the
            // controls inside it rather than letting this row widen the root.
            VStack(spacing: 6) {
                contextualBar
                HStack {
                    infoChip
                    Spacer()
                    zoomChip
                }
            }
        }
    }

    @ViewBuilder
    private var contextualBar: some View {
        if model.tool == .expandCanvas {
            expansionControls
        } else if model.tool == .crop, model.cropDraft != nil {
            cropBar
        } else {
            styleBar
        }
    }

    @State private var expansionFillChoice = 0
    @State private var expansionCustomColor = Color.white

    private var expansionControls: some View {
        expansionControlsContent
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule(style: .continuous))
            .shadow(color: .black.opacity(0.16), radius: 12, y: 3)
    }

    /// The controls alone; the in-place chip lays them out without the capsule.
    private var expansionControlsContent: some View {
        HStack(spacing: 10) {
            Picker(strings.colorLabel, selection: $expansionFillChoice) {
                Text(strings.canvasFillWhite).tag(0)
                Text(strings.canvasFillTransparent).tag(1)
                Text(strings.canvasFillCustom).tag(2)
            }
            // The choices name themselves; the label stays for VoiceOver.
            .labelsHidden()
            .fixedSize()
            .onChange(of: expansionFillChoice) { _, _ in updateExpansionFill() }
            if expansionFillChoice == 2 {
                // The fill picker beside it already names the custom color.
                ColorPicker(strings.canvasFillCustom, selection: $expansionCustomColor, supportsOpacity: false)
                    .labelsHidden()
                    .onChange(of: expansionCustomColor) { _, _ in updateExpansionFill() }
            }
            let size = model.expansionDraft?.size ?? model.imageSize
            Text("\(Int(size.width)) × \(Int(size.height)) px")
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func updateExpansionFill() {
        switch expansionFillChoice {
        case 1: model.expansionFill = .transparent
        case 2:
            let color = NSColor(expansionCustomColor).usingColorSpace(.sRGB) ?? .white
            model.expansionFill = .color(red: Double(color.redComponent),
                                        green: Double(color.greenComponent), blue: Double(color.blueComponent))
        default: model.expansionFill = .white
        }
    }

    private var styleBar: some View {
        HStack(spacing: 10) {
            if showsArrowStyleControls {
                arrowStyleMenu()
                Divider().frame(height: 16)
            }
            if showsStickerControls {
                stickerMenu()
                Divider().frame(height: 16)
            }
            if showsBlurControls {
                blurStyleMenu()
                blurTextOnlyButton()
                if model.blurStyle.usesStrength {
                    blurLevelControl
                }
                Divider().frame(height: 16)
            }
            if showsSpotlightControls {
                spotlightDimControl
                Divider().frame(height: 16)
            }
            if showsColorControls {
                HStack(spacing: 4) {
                    ForEach(ScreenshotSupport.ColorID.allCases, id: \.self) { colorID in
                        colorDot(colorID)
                    }
                    customColorDot()
                    eyedropperButton()
                }
                Divider().frame(height: 16)
                if showsTextSizeControls {
                    textSizeControl
                } else {
                    HStack(spacing: 3) {
                        ForEach(ScreenshotSupport.StrokeID.allCases, id: \.self) { stroke in
                            strokeGlyph(stroke)
                        }
                    }
                }
                Divider().frame(height: 16)
            }
            if showsLayerControls {
                layerButton(.backward, symbol: "square.2.layers.3d.bottom.filled",
                            label: strings.sendBackward)
                layerButton(.forward, symbol: "square.2.layers.3d.top.filled",
                            label: strings.bringForward)
                Divider().frame(height: 16)
            }
            annotationShadowButton()
            Divider().frame(height: 16)
            backdropButton
            Divider().frame(height: 16)
            watermarkButton()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.16), radius: 12, y: 3)
    }

    /// The same kind of menu as the sticker picker: an inline picker gives
    /// each style a native row with a checkmark, and the sample images come
    /// from the editor's own renderer, so the menu shows exactly what draws.
    private func arrowStyleMenu(horizontalPadding: CGFloat = 7) -> some View {
        Menu {
            Picker(strings.arrowStyleLabel, selection: $model.arrowStyle) {
                ForEach(ScreenshotSupport.ArrowStyleID.allCases, id: \.self) { style in
                    Label {
                        Text(strings.arrowStyleTitle(style))
                    } icon: {
                        Image(nsImage: ScreenshotArrowStyleSamples.image(for: style))
                    }
                    .tag(style)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 5) {
                Image(nsImage: ScreenshotArrowStyleSamples.image(for: model.arrowStyle))
                    .renderingMode(.template)
                Text(strings.arrowStyleTitle(model.arrowStyle))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, horizontalPadding)
            .frame(height: 24)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .screenshotSafeHelp(strings.arrowStyleLabel)
        .accessibilityLabel(strings.arrowStyleLabel)
    }

    /// 菜单点一下贴纸就直接放进画布：落在当前视口中心，连点按阶梯避开已有贴纸；
    /// 每次点都是新增并选中，工具保持贴纸，接着就能直接拖动微调。
    private func insertStickerFromMenu(_ sticker: ScreenshotSupport.StickerID) {
        commitEditingTextIfNeeded()
        if model.tool != .sticker { model.tool = .sticker }
        model.insertSticker(sticker, atVisibleCenter: visibleCanvasCenterInImagePixels())
    }

    /// 当前视口中心对应的图像像素点（左上原点）。放大/滚动后图片几何中心可能已在
    /// 视口外，菜单插入的贴纸要落在看得见的地方。
    private func visibleCanvasCenterInImagePixels() -> CGPoint {
        let fallback = CGPoint(x: model.imageSize.width / 2, y: model.imageSize.height / 2)
        let zoom = model.currentDisplayZoom
        guard zoom > 0, let scroll = controller.canvasScroll.scrollView else { return fallback }
        let clip = scroll.contentView.bounds
        guard clip.width > 1, clip.height > 1 else { return fallback }
        let pad = model.backdropPaddingPixels
        let content = CGSize(width: model.imageSize.width + pad * 2,
                             height: model.imageSize.height + pad * 2)
        let canvas = CGSize(width: content.width * zoom, height: content.height * zoom)
        let edgeMargin: CGFloat = inlineRegionSize != nil ? 0 : Self.canvasMargin
        let leading = max((clip.width - canvas.width) / 2, edgeMargin)
        let top = max((clip.height - canvas.height) / 2, edgeMargin)
        let point = CGPoint(x: (clip.midX - leading) / zoom - pad,
                            y: (clip.midY - top) / zoom - pad)
        return CGPoint(x: min(max(point.x, 0), model.imageSize.width),
                       y: min(max(point.y, 0), model.imageSize.height))
    }

    private func stickerMenu(horizontalPadding: CGFloat = 7) -> some View {
        Menu {
            ForEach(ScreenshotSupport.StickerID.allCases, id: \.self) { sticker in
                Button {
                    insertStickerFromMenu(sticker)
                } label: {
                    // The current sticker already shows on the toolbar button;
                    // a checkmark here repeats it and pushes the rows right.
                    Text(sticker.glyph)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(model.sticker.glyph)
                    .font(.system(size: 16))
                Text(strings.toolSticker)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, horizontalPadding)
            .frame(height: 24)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .screenshotSafeHelp(strings.toolSticker)
        .accessibilityLabel(strings.toolSticker)
    }

    private var cropBar: some View {
        HStack(spacing: 8) {
            Button(strings.cancel) {
                model.tool = .select
            }
            Button(strings.cropApply) {
                model.applyCrop()
            }
            .buttonStyle(.borderedProminent)
            .screenshotSafeHelp("⏎")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule(style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 12, y: 3)
    }

    private func colorDot(_ colorID: ScreenshotSupport.ColorID, compact: Bool = false) -> some View {
        let selected = model.color == colorID
        return Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.7)) {
                model.customColor = nil
                model.color = colorID
            }
        } label: {
            ZStack {
                Circle()
                    .fill(Color(nsColor: ScreenshotRenderer.nsColor(colorID)))
                    .frame(width: compact ? 15 : 17, height: compact ? 15 : 17)
                    .overlay(
                        Circle().strokeBorder(InlineToolbarStyle.hairline, lineWidth: 0.5)
                    )
                if selected {
                    // On the in-place strip the ring takes the accent, like a chosen tool.
                    Circle()
                        .strokeBorder(compact ? InlineToolbarStyle.accent : Color.primary.opacity(0.9),
                                      lineWidth: 1.5)
                        .frame(width: compact ? 20 : 23, height: compact ? 20 : 23)
                }
            }
            .frame(width: compact ? 20 : 24, height: 24)
            .scaleEffect(selected && !compact ? 1.05 : 1)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(strings.colorLabel)
    }

    /// The pixel color last taken with the eyedropper, offered as an extra
    /// swatch after the presets so it stays one click away.
    @ViewBuilder
    private func customColorDot(compact: Bool = false) -> some View {
        if let rgb = model.lastCustomColor {
            let selected = model.customColor != nil
            Button {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.7)) {
                    model.customColor = rgb
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1))
                        .frame(width: compact ? 15 : 17, height: compact ? 15 : 17)
                        .overlay(
                            Circle().strokeBorder(InlineToolbarStyle.hairline, lineWidth: 0.5)
                        )
                    if selected {
                        Circle()
                            .strokeBorder(compact ? InlineToolbarStyle.accent
                                                  : Color.primary.opacity(0.9),
                                          lineWidth: 1.5)
                            .frame(width: compact ? 20 : 23, height: compact ? 20 : 23)
                    }
                }
                .frame(width: compact ? 20 : 24, height: 24)
                .scaleEffect(selected && !compact ? 1.05 : 1)
            }
            .buttonStyle(.borderless)
            .screenshotSafeHelp(strings.customColor)
            .accessibilityLabel(strings.customColor)
        }
    }

    /// Opens the eyedropper, which reads the capture rather than the screen.
    private func eyedropperButton(compact: Bool = false) -> some View {
        let active = model.isPickingColor
        return Button {
            if active {
                model.cancelColorPicking()
            } else {
                model.beginColorPicking()
            }
        } label: {
            Image(systemName: "eyedropper")
                .font(.system(size: compact ? 11.5 : 12, weight: .semibold))
                .foregroundStyle(active ? InlineToolbarStyle.accent : Color.primary.opacity(0.6))
                .frame(width: compact ? 20 : 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(active ? InlineToolbarStyle.accentWell : .clear)
                )
        }
        .buttonStyle(.borderless)
        .screenshotSafeHelp("\(strings.pickColor) · C HEX · ⇧C RGB · Esc")
        .accessibilityLabel(strings.pickColor)
    }

    /// Line-weight glyphs with three increasing stroke widths.
    private func strokeGlyph(_ stroke: ScreenshotSupport.StrokeID, compact: Bool = false) -> some View {
        let selected = model.stroke == stroke
        let height: CGFloat = switch stroke {
        case .small: 1.8
        case .medium: 3.4
        case .large: 5.4
        }
        return Button {
            model.stroke = stroke
        } label: {
            Capsule()
                .fill(selected ? Color.accentColor : Color.primary.opacity(0.6))
                .frame(width: compact ? 13 : 15, height: height)
                .frame(width: compact ? 22 : 25, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(selected ? Color.accentColor.opacity(0.18) : .clear)
                )
        }
        .buttonStyle(.borderless)
        .screenshotSafeHelp(strings.strokeLabel)
        .accessibilityLabel(strings.strokeLabel)
    }

    /// Smaller and larger nudge by one point; the menu jumps straight to a
    /// preset. A value reached by nudging joins the menu so its checkmark
    /// never goes missing.
    private var textSizeControl: some View {
        HStack(spacing: 1) {
            textSizeStepButton(up: false)
            Menu {
                Picker(strings.fontSizeLabel, selection: $model.textSize) {
                    ForEach(textSizeMenuSizes, id: \.self) { size in
                        Text("\(size) pt").tag(size)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text("\(model.textSize) pt")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .frame(height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            textSizeStepButton(up: true)
        }
        .screenshotSafeHelp(strings.fontSizeLabel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.fontSizeLabel)
    }

    /// Pixelate, blur or erase, picked the way an arrow style is.
    private func blurStyleMenu(horizontalPadding: CGFloat = 7) -> some View {
        Menu {
            Picker(strings.blurStyleLabel, selection: $model.blurStyle) {
                ForEach(ScreenshotSupport.BlurStyleID.allCases, id: \.self) { style in
                    Label(strings.blurStyleTitle(style), systemImage: style.screenshotSymbolName)
                        .tag(style)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: model.blurStyle.screenshotSymbolName)
                    .font(.system(size: 12, weight: .medium))
                Text(strings.blurStyleTitle(model.blurStyle))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, horizontalPadding)
            .frame(height: 24)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .screenshotSafeHelp(strings.blurStyleLabel)
        .accessibilityLabel(strings.blurStyleLabel)
    }

    /// Covers only the text recognized inside the area and leaves the rest of
    /// the picture as it was. The name shows beside the icon because tooltips
    /// are off on macOS 27.
    private func blurTextOnlyButton(showsWell: Bool = true) -> some View {
        Button {
            model.blurTextOnly.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 12, weight: .medium))
                Text(strings.blurTextOnly)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .padding(.horizontal, showsWell ? 7 : 0)
            .frame(height: 24)
            .background(
                // Inside an in-place chip the chip itself shows the state.
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(showsWell && model.blurTextOnly ? Color.accentColor.opacity(0.20) : .clear)
            )
            .foregroundStyle(model.blurTextOnly ? Color.accentColor : Color.primary.opacity(0.65))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.borderless)
        .fixedSize()
        .screenshotSafeHelp(strings.blurTextOnly)
        .accessibilityLabel(strings.blurTextOnly)
        .accessibilityAddTraits(model.blurTextOnly ? .isSelected : [])
    }

    /// Five steps from a light blur to a heavy one; the middle is the
    /// strength the tool always had.
    private var blurLevelControl: some View {
        let levels = ScreenshotSupport.BlurStrength.levels
        return HStack(spacing: 5) {
            Image(systemName: "aqi.low")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(model.blurLevel) },
                                  set: { model.blurLevel = Int($0.rounded()) }),
                   in: Double(levels.lowerBound)...Double(levels.upperBound),
                   step: 1)
                .controlSize(.mini)
                .frame(width: 84)
            Image(systemName: "aqi.high")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(height: 24)
        .screenshotSafeHelp(strings.blurStrengthLabel)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.blurStrengthLabel)
        .accessibilityValue("\(model.blurLevel)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.blurLevel = min(levels.upperBound, model.blurLevel + 1)
            case .decrement: model.blurLevel = max(levels.lowerBound, model.blurLevel - 1)
            @unknown default: break
            }
        }
    }

    /// From leaving the outside untouched to turning it black, shaped like
    /// the blur strength control beside it. A stepped slider would draw 21
    /// tick marks, so it stays continuous and its value settles on 5% steps.
    private var spotlightDimControl: some View {
        let step: CGFloat = 0.05
        return HStack(spacing: 5) {
            // Daylight to night reads at 11 pt; sun.max and sun.min do not.
            Image(systemName: "sun.max.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Slider(value: spotlightDimValue, in: 0...1)
                .controlSize(.mini)
                .frame(width: 84)
            Image(systemName: "moon.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(height: 24)
        .screenshotSafeHelp(strings.spotlightDimStrengthLabel)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.spotlightDimStrengthLabel)
        .accessibilityValue(Double(model.spotlightDimStrength)
            .formatted(.percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: spotlightDimValue.wrappedValue = model.spotlightDimStrength + step
            case .decrement: spotlightDimValue.wrappedValue = model.spotlightDimStrength - step
            @unknown default: break
            }
        }
    }

    private var spotlightDimValue: Binding<CGFloat> {
        Binding(get: { model.spotlightDimStrength },
                set: { model.spotlightDimStrength = ScreenshotSupport.steppedSpotlightDim($0) })
    }

    private var textSizeMenuSizes: [Int] {
        let presets = ScreenshotSupport.textSizes
        guard !presets.contains(model.textSize) else { return presets }
        return (presets + [model.textSize]).sorted()
    }

    private func textSizeStepButton(up: Bool) -> some View {
        let next = ScreenshotSupport.nudgedTextSize(from: model.textSize, up: up)
        return Button {
            if let next { model.textSize = next }
        } label: {
            Image(systemName: up ? "plus" : "minus")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.borderless)
        .disabled(next == nil)
        .accessibilityLabel(strings.fontSizeLabel + (up ? " +" : " −"))
    }

    private func annotationShadowButton(showsWell: Bool = true) -> some View {
        Button {
            model.annotationShadowsEnabled.toggle()
        } label: {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 25, height: 24)
                .background(
                    // Inside an in-place chip the chip itself shows the state.
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(showsWell && model.annotationShadowsEnabled
                                ? Color.accentColor.opacity(0.20) : .clear)
                )
                .foregroundStyle(model.annotationShadowsEnabled
                                    ? Color.accentColor : Color.primary.opacity(0.65))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.borderless)
        .screenshotSafeHelp(strings.shadowLabel)
        .accessibilityLabel(strings.shadowLabel)
        .accessibilityAddTraits(model.annotationShadowsEnabled ? .isSelected : [])
    }

    private var backdropButton: some View {
        // A plain view with an explicit tap gesture: every point of the
        // control opens the popover, swatch included, with a hover wash so
        // it reads as one button.
        HStack(spacing: 6) {
            Group {
                switch model.backdropStyle.sanitized().kind {
                case .none:
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(0.85))
                case .image:
                    Image(systemName: "photo.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(0.85))
                case .preset, .solid, .gradient:
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .fill(fillPreview(for: model.backdropStyle))
                        .frame(width: 21, height: 14)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                .strokeBorder(.white.opacity(0.7), lineWidth: 1)
                        )
                }
            }
            Text(strings.backdropLabel)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 7)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(backdropButtonHovered ? Color.primary.opacity(0.10) : .clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { inside in backdropButtonHovered = inside }
        .onTapGesture { backdropPopoverShown.toggle() }
        .screenshotSafeHelp(strings.backdropLabel)
        .accessibilityLabel(strings.backdropLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { backdropPopoverShown.toggle() }
        .popover(isPresented: $backdropPopoverShown, arrowEdge: .top) {
            ScreenshotBackdropPopover(model: model)
        }
    }

    @State private var backdropButtonHovered = false

    private func watermarkButton() -> some View {
        // Built like the backdrop button: one tappable surface with a hover
        // wash, tinted while a mark is actually on the capture.
        let active = model.showsWatermark
        return HStack(spacing: 6) {
            Image(systemName: "signature")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? Color.accentColor : Color.primary.opacity(0.85))
            Text(strings.watermarkLabel)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
        }
        .padding(.horizontal, 7)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(watermarkButtonHovered ? Color.primary.opacity(0.10) : .clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { inside in watermarkButtonHovered = inside }
        .onTapGesture { watermarkPopoverShown.toggle() }
        .screenshotSafeHelp(strings.watermarkLabel)
        .accessibilityLabel(strings.watermarkLabel)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { watermarkPopoverShown.toggle() }
        .popover(isPresented: $watermarkPopoverShown, arrowEdge: .top) {
            ScreenshotWatermarkPopover(model: model)
        }
    }

    @State private var watermarkButtonHovered = false

    private func fillPreview(for style: ScreenshotSupport.BackdropStyle) -> LinearGradient {
        let colors = BackdropPickerAssets.previewColors(for: style)
        return LinearGradient(colors: colors,
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: - Corner chips

    private var infoChip: some View {
        HStack(spacing: 8) {
            dragOutHandle
            Text(dimensionsLabel)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule(style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
    }

    private var zoomChip: some View {
        HStack(spacing: 3) {
            zoomButton(active: model.zoomOverride == nil, help: "⌘0") {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 11, weight: .medium))
            } action: {
                model.zoomOverride = nil
            }
            Text(zoomPercentLabel)
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 38)
                .lineLimit(1)
                .fixedSize()
            zoomButton(active: isActualZoom, help: "⌘1") {
                Text("1:1")
                    .font(.system(size: 11, weight: .medium))
            } action: {
                model.zoomOverride = 1 / model.scale
            }
        }
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .screenshotSafeHelp("⌃ scroll · ⌘+ ⌘-")
    }

    private func zoomButton<Label: View>(active: Bool,
                                         help: String,
                                         @ViewBuilder label: () -> Label,
                                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label()
                .frame(width: 30, height: 20)
                .background(active ? Color.accentColor : .clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .foregroundStyle(active ? Color.white : Color.primary.opacity(0.85))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.borderless)
        .screenshotSafeHelp(help)
    }

    private var isActualZoom: Bool {
        guard let override = model.zoomOverride else { return false }
        return abs(override - 1 / model.scale) < 0.001
    }

    private var zoomPercentLabel: String {
        let zoom = model.zoomOverride ?? model.currentDisplayZoom
        return "\(Int((zoom * model.scale * 100).rounded()))%"
    }

    private var dimensionsLabel: String {
        let width = Int(model.imageSize.width)
        let height = Int(model.imageSize.height)
        let retina = model.scale > 1 ? "  @\(Int(model.scale))x" : ""
        return "\(width) × \(height) px\(retina)"
    }

    /// A draggable control that exports the flattened image. Lives in infoChip
    /// (bottom row), not the top toolbar — that region overlaps the
    /// window's real system title bar, where no subview-level override
    /// can reliably stop AppKit from treating a click as "move the
    /// window."
    private var dragOutHandle: some View {
        Label(strings.dragOutHandleLabel, systemImage: "arrow.up.doc")
            .labelStyle(.iconOnly)
            .font(.system(size: 11, weight: .medium))
            .frame(width: 26, height: 18)
            .contentShape(Rectangle())
            .onDrag {
                commitEditingTextIfNeeded()
                guard let export = model.exportImage(),
                      let provider = ScreenshotService.dragItemProvider(
                          image: export.image,
                          scale: export.scale,
                          strings: strings,
                          preferredFormat: controller.sourceFormat
                      )
                else { return NSItemProvider() }
                model.markExported()
                return provider
            }
            .screenshotSafeHelp(strings.dragOutHandleLabel)
            .accessibilityLabel(strings.dragOutHandleLabel)
    }
}

extension ScreenshotSupport.Tool {
    var screenshotSymbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .freehand: return "scribble.variable"
        case .highlight: return "highlighter"
        // textformat is a localizable symbol and turns into “格式” in Chinese;
        // a drawn T stays a pictogram in every language.
        case .text: return "t.square"
        case .sticker: return "face.smiling"
        case .counter: return "1.circle"
        case .pixelate: return "aqi.medium"
        case .redact: return "rectangle.fill"
        case .crop: return "crop"
        case .spotlight: return "viewfinder"
        case .image: return "photo"
        case .expandCanvas: return "arrow.up.left.and.arrow.down.right"
        }
    }

    func screenshotTitle(_ strings: ScreenshotFeatureStrings) -> String {
        switch self {
        case .select: return strings.toolSelect
        case .arrow: return strings.toolArrow
        case .line: return strings.toolLine
        case .rect: return strings.toolRect
        case .ellipse: return strings.toolEllipse
        case .freehand: return strings.toolFreehand
        case .highlight: return strings.toolHighlight
        case .text: return strings.toolText
        case .sticker: return strings.toolSticker
        case .counter: return strings.toolCounter
        case .pixelate: return strings.toolBlur
        case .redact: return strings.toolRedact
        case .crop: return strings.toolCrop
        case .spotlight: return strings.toolSpotlight
        case .image: return strings.pastedImage
        case .expandCanvas: return strings.toolExpandCanvas
        }
    }
}

extension ScreenshotSupport.BlurStyleID {
    var screenshotSymbolName: String {
        switch self {
        case .pixelate: return "aqi.medium"
        case .blur: return "drop.halffull"
        case .erase: return "eraser"
        }
    }
}

/// Small samples of each arrow style, drawn by the editor's own renderer so
/// the menu and the toolbar show exactly what a stroke will look like. They
/// are templates, so menus tint them like their text.
private enum ScreenshotArrowStyleSamples {
    private static let images: [ScreenshotSupport.ArrowStyleID: NSImage] = Dictionary(
        uniqueKeysWithValues: ScreenshotSupport.ArrowStyleID.allCases.map { ($0, render($0)) })

    static func image(for style: ScreenshotSupport.ArrowStyleID) -> NSImage {
        images[style] ?? render(style)
    }

    private static func render(_ style: ScreenshotSupport.ArrowStyleID) -> NSImage {
        let size = NSSize(width: 36, height: 16)
        let image = NSImage(size: size)
        image.isTemplate = true
        // Rasterized at 2x so the sample stays crisp on Retina displays.
        let scale: CGFloat = 2
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                                            pixelsWide: Int(pixels.width),
                                            pixelsHigh: Int(pixels.height),
                                            bitsPerSample: 8,
                                            samplesPerPixel: 4,
                                            hasAlpha: true,
                                            isPlanar: false,
                                            colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0,
                                            bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext
        else { return image }
        bitmap.size = size
        // The renderer works in top-down image pixels.
        context.translateBy(x: 0, y: pixels.height)
        context.scaleBy(x: 1, y: -1)
        // A thin sample; the fixed seed keeps the scribbly one stable.
        let sample = ScreenshotSupport.Annotation(
            tool: .arrow,
            points: [CGPoint(x: 3 * scale, y: pixels.height / 2),
                     CGPoint(x: pixels.width - 3 * scale, y: pixels.height / 2)],
            color: .black,
            stroke: .small,
            arrowStyle: style,
            scribbleSeed: 0x5343524942424C59)
        ScreenshotRenderer.drawAnnotations([sample],
                                           in: context,
                                           blurSources: .none,
                                           imageSize: pixels,
                                           scale: scale,
                                           annotationShadowsEnabled: false)
        image.addRepresentation(bitmap)
        return image
    }
}

extension View {
    /// SwiftUI's system tooltip bridge crashes on the current macOS 27 beta
    /// while routing hover events. Keep accessibility labels everywhere and
    /// use native hover help on earlier systems. The in-place strip shows
    /// its own hover-name bubble instead (`inlineHoverName`).
    @ViewBuilder
    func screenshotSafeHelp(_ text: String) -> some View {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 {
            self
        } else {
            help(text)
        }
    }
}

/// The region chrome the selection draws; the editor's canvas repeats it so
/// releasing the mouse changes nothing the eye can see.
private let chromeBlue = Color(red: 0.18, green: 0.55, blue: 1)
private let chromeGlow = Color(red: 0.18, green: 0.55, blue: 1).opacity(0.55)

private extension View {
    /// Reports the view's frame in the in-place editor's root space.
    func inlineProbe(_ report: @escaping (CGRect) -> Void) -> some View {
        onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named(InlineCoordinateSpace.root))
        } action: { report($0) }
    }

    /// Reports a button's hover name to the shared bubble state. The system
    /// tooltip crashes on macOS 27 (see `screenshotSafeHelp`), so the in-place
    /// strip draws its own. `enabled` false (strip dragging) stops stealing.
    func inlineHoverName(_ title: String, hint: Binding<InlineHoverHint?>,
                         enabled: Bool = true) -> some View {
        modifier(InlineHoverName(title: title, hint: hint, enabled: enabled))
    }
}

/// The hovered button: its title and frame in root space.
struct InlineHoverHint: Equatable {
    let title: String
    var frame: CGRect
}

/// One button's hover reporting. The frame lives here, in the modifier's own
/// state, so each button keeps its geometry without a shared registry; a
/// leave→enter pair of events in either order can never clear the wrong
/// button's hint, because leaving clears only its own title. The hint's
/// frame follows this button's live frame, so a bubble stays attached while
/// the strip is being dragged under a still pointer.
///
/// The hint appears after a beat (native tooltips behave the same): sweeping
/// the strip never flashes bubbles under the pointer, and the one that lands
/// fades in with a little rise instead of popping.
private struct InlineHoverName: ViewModifier {
    let title: String
    @Binding var hint: InlineHoverHint?
    let enabled: Bool
    @State private var frame: CGRect = .zero
    @State private var showTask: Task<Void, Never>?
    /// The beat a system tooltip waits before showing.
    private static let showDelay: Duration = .milliseconds(400)

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named(InlineCoordinateSpace.root))
            } action: {
                frame = $0
                if hint?.title == title { hint?.frame = $0 }
            }
            .onHover { hovering in
                guard enabled else { return }
                showTask?.cancel()
                showTask = nil
                if hovering {
                    guard hint?.title != title else { return }
                    showTask = Task {
                        try? await Task.sleep(for: Self.showDelay)
                        guard !Task.isCancelled else { return }
                        withAnimation(.spring(response: 0.2, dampingFraction: 0.85)) {
                            hint = InlineHoverHint(title: title, frame: frame)
                        }
                    }
                } else if hint?.title == title {
                    withAnimation(.easeOut(duration: 0.1)) { hint = nil }
                }
            }
            .onDisappear { showTask?.cancel() }
    }
}

/// One space-drag pan in progress. Deliberately not a `@State` value: mutating
/// it must not invalidate the editor's body on every drag event.
private final class CanvasPanState {
    var inFlight = false
    /// Last pointer position in screen points, where a pan's delta is read.
    var lastScreenPoint = CGPoint.zero
    /// 就地编辑时空白处拖动整框（`inFlight` 专指视口平移）。
    var movingFrame = false
    var frameStartScreen = CGPoint.zero
}

/// 就地选框边缘的调整光标。四边与四角都直接对应拖动后会调整的边：macOS 15+
/// 用系统自带的框边调整光标，旧系统退回左右/上下箭头与自绘的双向对角箭头。
enum InlineResizeCursor {
    static func cursor(for edges: ScreenshotSupport.InlineResizeEdges) -> NSCursor {
        guard !edges.isEmpty else { return .arrow }
        let left = edges.contains(.left), right = edges.contains(.right)
        let top = edges.contains(.top), bottom = edges.contains(.bottom)
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch (left, right, top, bottom) {
            case (true, _, _, true): position = .bottomLeft
            case (true, _, true, _): position = .topLeft
            case (_, true, _, true): position = .bottomRight
            case (_, true, true, _): position = .topRight
            case (true, _, _, _): position = .left
            case (_, true, _, _): position = .right
            case (_, _, true, _): position = .top
            case (_, _, _, true): position = .bottom
            default: return .arrow
            }
            return .frameResize(position: position, directions: .all)
        }
        switch (left || right, top || bottom) {
        case (true, false): return .resizeLeftRight
        case (false, true): return .resizeUpDown
        case (true, true):
            return diagonalCursor(descending: (left && top) || (right && bottom))
        default: return .arrow
        }
    }

    private static func diagonalCursor(descending: Bool) -> NSCursor {
        let size = NSSize(width: 24, height: 24)
        let image = NSImage(size: size)
        image.lockFocus()
        let a = CGPoint(x: 5, y: descending ? 19 : 5)
        let b = CGPoint(x: 19, y: descending ? 5 : 19)
        func diagonalPath(width: CGFloat) -> NSBezierPath {
            let path = NSBezierPath()
            path.lineWidth = width
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: a)
            path.line(to: b)
            for (tip, other) in [(a, b), (b, a)] {
                let dx = other.x - tip.x, dy = other.y - tip.y
                let length = max(hypot(dx, dy), 0.001)
                let ux = dx / length, uy = dy / length
                let angle: CGFloat = 0.55
                for sign in [CGFloat(1), -1] {
                    let c = cos(angle * sign), s = sin(angle * sign)
                    path.move(to: tip)
                    path.line(to: CGPoint(x: tip.x + (ux * c - uy * s) * 4.5,
                                          y: tip.y + (ux * s + uy * c) * 4.5))
                }
            }
            return path
        }
        NSColor.white.withAlphaComponent(0.95).setStroke()
        diagonalPath(width: 3.2).stroke()
        NSColor.black.setStroke()
        diagonalPath(width: 1.5).stroke()
        image.unlockFocus()
        return NSCursor(image: image, hotSpot: NSPoint(x: 12, y: 12))
    }
}

/// The capture's own rim: dragging an edge or corner resizes the region, the
/// canvas and mask hole following live. Tracked in AppKit and screen
/// coordinates because the window moves/resizes under the pointer — a gesture
/// measured in window space would feed its own motion back into the delta.
private struct RegionMoveBorder: NSViewRepresentable {
    let controller: ScreenshotEditorController

    func makeNSView(context: Context) -> RegionMoveBorderView {
        let view = RegionMoveBorderView()
        view.controller = controller
        return view
    }

    func updateNSView(_ view: RegionMoveBorderView, context: Context) {
        view.controller = controller
    }
}

/// Only the rim takes clicks; everything inside falls through to the canvas
/// underneath, so drawing and panning keep every pixel away from the edge.
private final class RegionMoveBorderView: NSView {
    weak var controller: ScreenshotEditorController?
    /// Hit width of the rim in points.
    static let rimWidth: CGFloat = ScreenshotSupport.inlineRimWidth

    override var isOpaque: Bool { false }
    /// 与 SwiftUI 根坐标一致（左上原点），光标区域按上/下边对应上下调整。
    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        guard hit === self else { return hit }
        return rimContains(convert(point, from: superview)) ? self : nil
    }

    override func resetCursorRects() {
        let w = min(Self.rimWidth, min(bounds.width, bounds.height) / 2)
        guard w > 0 else { return }
        let width = bounds.width
        let height = bounds.height
        addCursorRect(CGRect(x: w, y: 0, width: max(width - 2 * w, 0), height: w),
                      cursor: InlineResizeCursor.cursor(for: [.top]))
        addCursorRect(CGRect(x: w, y: height - w, width: max(width - 2 * w, 0), height: w),
                      cursor: InlineResizeCursor.cursor(for: [.bottom]))
        addCursorRect(CGRect(x: 0, y: w, width: w, height: max(height - 2 * w, 0)),
                      cursor: InlineResizeCursor.cursor(for: [.left]))
        addCursorRect(CGRect(x: width - w, y: w, width: w, height: max(height - 2 * w, 0)),
                      cursor: InlineResizeCursor.cursor(for: [.right]))
        addCursorRect(CGRect(x: 0, y: 0, width: w, height: w),
                      cursor: InlineResizeCursor.cursor(for: [.left, .top]))
        addCursorRect(CGRect(x: width - w, y: 0, width: w, height: w),
                      cursor: InlineResizeCursor.cursor(for: [.right, .top]))
        addCursorRect(CGRect(x: 0, y: height - w, width: w, height: w),
                      cursor: InlineResizeCursor.cursor(for: [.left, .bottom]))
        addCursorRect(CGRect(x: width - w, y: height - w, width: w, height: w),
                      cursor: InlineResizeCursor.cursor(for: [.right, .bottom]))
    }

    override func layout() {
        super.layout()
        window?.invalidateCursorRects(for: self)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        window?.invalidateCursorRects(for: self)
    }

    private func rimContains(_ point: CGPoint) -> Bool {
        guard bounds.contains(point) else { return false }
        let width = Self.rimWidth
        return point.x <= width || point.y <= width
            || point.x >= bounds.width - width || point.y >= bounds.height - width
    }

    override func mouseDown(with event: NSEvent) {
        guard let controller else { return }
        let start = NSEvent.mouseLocation
        let edges = controller.inlineResizeEdges(at: start)
        guard !edges.isEmpty,
              controller.beginInlineRegionResize(edges: edges, at: start) else { return }
        InlineResizeCursor.cursor(for: edges).set()
    }
}
