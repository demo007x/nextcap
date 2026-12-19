// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The capture surface: one borderless panel per screen, above everything,
/// where the user drags a region, clicks a window or confirms a full screen.
///
/// With freeze on (the default) every display is photographed first and the
/// panels show that still image while the area is chosen. With freeze off the
/// panels are transparent and pixels are captured at confirmation time.
///
/// More than one feature picks an area this way, so the surface says what the
/// area is for and only one session is ever on screen.
final class ScreenshotSelectionController {

    struct Capture {
        let image: CGImage
        /// Pixels per point of the source display, for 1x export math.
        let scale: CGFloat
        /// The captured area in Cocoa global coordinates.
        let anchorRect: CGRect
        /// The whole frozen display the region was cut from, exactly as the
        /// selection dim showed it (before the dim). The in-place editor's
        /// mask paints it so the hand-off from the selection panels swaps no
        /// pixels: the screen around the region stays the frozen still.
        var backdropImage: CGImage?
        var sourceFormat: MediaImageFormat = .png
        /// Made by a debug hook or the self-test rather than taken: it is never
        /// written into the recent captures.
        var synthetic = false
        /// Stitched from a scrolling run: the image is the scrolled page, not
        /// the original region, so the editor shows it in a card beside the
        /// region instead of pinning it onto the region's pixels.
        var isScrolling = false
        /// 松手还不算截屏：就地编辑面立起来，但不出图——最近捕获、图库、剪贴板
        /// 都要等到按下工具栏里的复制 / 保存 / 贴图 / 分享那一刻。
        var awaitingConfirm = false
    }

    /// What the caller wants out of the same gesture. The screenshot tool
    /// wants pixels; the recorder wants to know WHERE, and takes its own
    /// pixels afterwards, for as long as the person keeps recording.
    enum Mode {
        case image
        case geometry
        case color
    }

    enum Outcome {
        case captured(Capture)
        /// The frozen still the selection dim was showing; the recorder's
        /// guide keeps painting it so the masked area swaps no pixels.
        case region(RecorderSupport.Region, backdrop: CGImage?)
        /// The frozen still the session's dim keeps showing, so the guide that
        /// takes over the mask swaps no pixels; nil when freezing is off.
        case scrollingRegion(RecorderSupport.Region, backdrop: CGImage?)
        case color(NSColor)
        case cancelled
        case failed
    }

    private var panels: [ScreenshotOverlayPanel] = []

    var protectedWindowIDs: Set<CGWindowID> {
        Set(panels.compactMap { $0.windowNumber > 0 ? CGWindowID($0.windowNumber) : nil })
    }

    /// The overlays are part of the capture, so they stay excluded even when
    /// the session is not registered anywhere yet.
    private var captureExcludedWindowIDs: Set<CGWindowID> {
        otherProtectedWindowIDs().union(protectedWindowIDs)
    }
    private var keyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var completion: ((Outcome) -> Void)?
    private var freeze: Bool
    private var includePointer: Bool
    private var hideNextCapWindows: Bool
    private let otherProtectedWindowIDs: () -> Set<CGWindowID>
    private let baseMode: Mode
    private let supportsScrollingCapture: Bool
    private let screenCaptureOptions: ScreenCaptureSelectionOptions?
    private var capturePolicy: ScreenshotSupport.UnifiedCapturePolicy
    /// Bumped whenever the source is re-photographed, so a capture that a
    /// later tool change already replaced never reaches the panels.
    private var sourceGeneration = 0
    private var sourceRefreshPending = false
    /// Old pixels and window choices remain visible during refresh, but cannot
    /// be used by either pointer actions or keyboard confirmations.
    fileprivate var acceptsCaptureInput: Bool {
        !finished && !sourceRefreshPending
    }
    fileprivate let requiresDraggedRegion: Bool
    private var finished = false
    /// Read by the overlays so a late event finds a session that is over.
    fileprivate var isOver: Bool { finished }
    fileprivate var spaceIsDown = false
    fileprivate private(set) var selectionInProgress = false
    fileprivate func setSelectionInProgress(_ active: Bool) {
        let previous = selectionInProgress
        selectionInProgress = active
        panels.forEach {
            $0.overlayView.refreshGuideVisibility()
        }
        if active != previous {
            screenCaptureOptions?.onSelectionProgressChange?(active)
        }
    }
    fileprivate var scrollingCaptureEnabled = false {
        didSet {
            panels.forEach {
                $0.overlayView.refreshCaptureGuide()
                $0.overlayView.needsDisplay = true
            }
        }
    }
    fileprivate var offersScrollingCapture: Bool {
        supportsScrollingCapture && (activeTool == .screenshot || activeTool == .scrolling)
    }
    fileprivate var acceptsWindowClick: Bool {
        acceptsCaptureInput && activeMode != .color && !requiresDraggedRegion
            && (!scrollingCaptureEnabled || activeTool == .scrolling)
    }
    fileprivate var isPickingColor: Bool { activeMode == .color }
    /// The panel `repeatLastRegion()` would act on, or nil when there is
    /// nothing to repeat: the guide hint and the action read the same
    /// property so the bar cannot promise a key that does nothing.
    private var repeatTargetPanel: ScreenshotOverlayPanel? {
        guard let last = Self.lastRegion else { return nil }
        return panels.first { $0.displayID == last.displayID }
    }
    fileprivate var offersRepeatLastRegion: Bool {
        ScreenshotSupport.offersRepeatLastRegion(
            isPickingColor: isPickingColor,
            storedRegionDisplayIsAvailable: repeatTargetPanel != nil)
    }
    fileprivate var loupeEnabled = false {
        didSet {
            panels.forEach {
                $0.overlayView.refreshCaptureGuide()
                $0.overlayView.refreshPointerState()
            }
        }
    }
    fileprivate var loupeZoom: CGFloat {
        didSet {
            UserDefaults.standard.set(Double(loupeZoom),
                                      forKey: DefaultsKey.screenshotLoupeLastZoom)
            panels.forEach { $0.overlayView.needsDisplay = true }
        }
    }
    fileprivate var currentPointerLocation: CGPoint?

    /// The last confirmed region, per display, so R repeats it instantly.
    private static var lastRegion: (displayID: CGDirectDisplayID, viewRect: CGRect)?

    /// True while a session owns the screen. Two surfaces at once would stack
    /// dim over dim and split the keyboard between them, so whichever feature
    /// asks second is turned away.
    private(set) static var isSessionOnScreen = false
    private static weak var activeSession: ScreenshotSelectionController?

    /// Step mode needs the physical wheel event immediately. Fast mode keeps
    /// the normal smooth-scroll packet train, which is what gives it its
    /// deliberately accelerated sweep through the zoom range.
    static func steppedLoupeNeedsRawWheel(optionPressed: Bool) -> Bool {
        guard activeSession?.loupeEnabled == true else { return false }
        return ScreenshotSupport.captureLoupeUsesSteppedZoom(
            steppedByDefault: UserDefaults.standard.bool(
                forKey: DefaultsKey.screenshotLoupeSteppedZoomByDefault),
            optionPressed: optionPressed)
    }

    static func isActiveLoupeWindow(_ windowNumber: Int) -> Bool {
        guard let session = activeSession, session.loupeEnabled else { return false }
        return session.panels.contains { $0.windowNumber == windowNumber }
    }

    private let strings = FeatureStrings.screenshot(L10n.shared.language)
    /// Named at the head of the hint bar so the surface never leaves the
    /// person guessing what the area they are about to pick is for.
    private let purpose: String?
    /// Menu「Repeat last region」captures the stored rectangle in one step:
    /// the surface never waits for a drag or a Return, it crops the frozen
    /// display and hands straight over to the in-place editor.
    private let repeatsLastRegion: Bool

    init(freeze: Bool,
         includePointer: Bool,
         hideNextCapWindows: Bool = true,
         protectedWindowIDs: @escaping () -> Set<CGWindowID> = { [] },
         purpose: String? = nil,
         mode: Mode = .image,
         supportsScrollingCapture: Bool = false,
         requiresDraggedRegion: Bool = false,
         repeatLastRegion: Bool = false,
         screenCaptureOptions: ScreenCaptureSelectionOptions? = nil) {
        self.freeze = freeze
        self.includePointer = includePointer
        self.hideNextCapWindows = hideNextCapWindows
        self.otherProtectedWindowIDs = protectedWindowIDs
        self.purpose = purpose
        self.repeatsLastRegion = repeatLastRegion
        self.baseMode = mode
        self.supportsScrollingCapture = supportsScrollingCapture
        self.requiresDraggedRegion = requiresDraggedRegion
        self.screenCaptureOptions = screenCaptureOptions
        self.scrollingCaptureEnabled = screenCaptureOptions?.selectedTool == .scrolling
        let defaults = UserDefaults.standard
        self.loupeZoom = ScreenshotSupport.captureLoupeInitialZoom(
            rememberLast: defaults.bool(forKey: DefaultsKey.screenshotLoupeRememberZoom),
            defaultZoom: CGFloat(defaults.double(forKey: DefaultsKey.screenshotLoupeDefaultZoom)),
            lastZoom: CGFloat(defaults.double(forKey: DefaultsKey.screenshotLoupeLastZoom)))
        self.capturePolicy = ScreenshotSupport.UnifiedCapturePolicy(
            freeze: freeze,
            includePointer: includePointer,
            hideNextCapWindows: hideNextCapWindows,
            keepsContentWindowsOut: hideNextCapWindows
                || screenCaptureOptions?.selectedTool == .recording,
            usesGeometry: mode == .geometry)
        defaults.set(Double(loupeZoom), forKey: DefaultsKey.screenshotLoupeLastZoom)
    }

    private var activeTool: ScreenCaptureTool? { screenCaptureOptions?.selectedTool }

    private var activeMode: Mode {
        switch activeTool {
        case .recording, .scrolling: return .geometry
        case .color: return .color
        case .screenshot, .text: return .image
        case .none: return baseMode
        }
    }

    /// 静帧截图（截图工具、全屏截图）：松手只把编辑面立起来，出图与登记都等
    /// 工具条上按下复制 / 保存 / 贴图 / 分享的那一刻。录制与滚动截图有自己的
    /// 会话，选中的工具就是意图，松手即开始——它们不该先弹一层截图工具条。
    private var awaitsConfirm: Bool {
        activeMode == .image && !scrollingCaptureEnabled && activeTool != .text
    }

    func begin(completion: @escaping (Outcome) -> Void) {
        Self.isSessionOnScreen = true
        Self.activeSession = self
        self.completion = completion
        screenCaptureOptions?.onSelectionChange = { [weak self] in
            self?.screenCaptureToolDidChange()
        }
        if freeze {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let images = await ScreenshotCaptureEngine.captureAllDisplays(
                    includePointer: self.includePointer,
                    hideNextCapWindows: self.hideNextCapWindows,
                    protectedWindowIDs: self.captureExcludedWindowIDs)
                guard !images.isEmpty else {
                    self.finish(.failed)
                    return
                }
                self.present(frozenImages: images)
            }
        } else {
            present(frozenImages: [:])
        }
    }

    private func present(frozenImages: [CGDirectDisplayID: CGImage]) {
        guard !finished else { return }
        let pickable = ScreenshotCaptureEngine.pickableWindows(
            hideNextCapWindows: hideNextCapWindows,
            protectedWindowIDs: captureExcludedWindowIDs)
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0

        for screen in NSScreen.screens {
            let displayID = screen.displayID
            if freeze, frozenImages[displayID] == nil { continue }
            let windows = Self.pickableWindows(pickable,
                                               on: screen.frame,
                                               mainScreenHeight: mainHeight)

            let panel = ScreenshotOverlayPanel(screen: screen,
                                               frozenImage: frozenImages[displayID],
                                               windows: windows,
                                               controller: self,
                                               strings: strings,
                                               purpose: purpose,
                                               screenCaptureOptions: screenCaptureOptions)
            // Populate the retained backing store before a full-screen
            // opaque panel can expose its black background for one frame.
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.display()
            panels.append(panel)
        }
        guard !panels.isEmpty else {
            finish(.failed)
            return
        }
        // 菜单「重复上次选区」一步出图：冻结帧到手就按存下的矩形裁切，直接交给
        // 就地编辑器（胶囊工具条）。面板此时尚未上屏，所以框选手势和可调状态都不
        // 出现；交接仍由 finish 的 completion 在本次调用内同步完成，不闪屏。
        if repeatsLastRegion, let last = Self.lastRegion,
           let panel = panels.first(where: { $0.displayID == last.displayID }) {
            confirmRegion(last.viewRect, on: panel)
            return
        }
        // Each guide was built inside its panel's initializer, before that
        // panel joined `panels`, so it saw a snapshot of the session state.
        panels.forEach { $0.overlayView.refreshCaptureGuide() }
        installKeyMonitor()
        // Give key ownership to only one destination. Opening and immediately
        // resigning a full-screen key panel can flash the surrounding chrome.
        screenCaptureOptions?.onPresentationReady?()
        guard !finished else { return }
        panels.forEach { $0.orderFrontRegardless() }
        if screenCaptureOptions?.controlsInNotch != true { keyPanelUnderMouse()?.makeKey() }
        if isPickingColor
            || UserDefaults.standard.bool(forKey: DefaultsKey.screenshotLoupeStartsOn) {
            // Opt-in: the session opens with the magnifier already up,
            // instead of waiting for the Z toggle.
            toggleLoupe()
        }
        BackgroundCursor.setAllowed(true)
        NSCursor.crosshair.set()
    }

    private func screenCaptureToolDidChange() {
        if let activeTool {
            let defaults = UserDefaults.standard
            let nextPolicy = ScreenshotSupport.unifiedCapturePolicy(
                for: activeTool,
                screenshotFreeze: defaults.bool(forKey: DefaultsKey.screenshotFreeze),
                screenshotIncludePointer: defaults.bool(forKey: DefaultsKey.screenshotIncludePointer),
                screenshotHideNextCapWindows: defaults.bool(
                    forKey: DefaultsKey.screenshotHideNextCapWindows))
            if !nextPolicy.sharesSource(with: capturePolicy) {
                adoptCapturePolicy(nextPolicy)
            }
        }
        scrollingCaptureEnabled = activeTool == .scrolling
        loupeEnabled = isPickingColor
        if isPickingColor, !freeze { loadLiveLoupeImages() }
        panels.forEach { $0.overlayView.captureToolDidChange() }
        if selectionInProgress { setSelectionInProgress(false) }
    }

    /// The chooser stays on screen while the tool changes, so a tool that
    /// needs other pixels gets them behind the panels instead of taking the
    /// surface down and putting an identical one back up.
    private func adoptCapturePolicy(_ policy: ScreenshotSupport.UnifiedCapturePolicy) {
        capturePolicy = policy
        freeze = policy.freeze
        includePointer = policy.includePointer
        hideNextCapWindows = policy.hideNextCapWindows
        sourceRefreshPending = true
        sourceGeneration += 1
        let generation = sourceGeneration
        guard policy.freeze else {
            applySource(frozenImages: [:])
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let images = await ScreenshotCaptureEngine.captureAllDisplays(
                includePointer: policy.includePointer,
                hideNextCapWindows: policy.hideNextCapWindows,
                protectedWindowIDs: self.captureExcludedWindowIDs)
            guard !self.finished, self.sourceGeneration == generation else { return }
            self.applySource(frozenImages: images)
        }
    }

    /// All visible displays must belong to the current tool before selection
    /// resumes. A missing frame cannot safely fall back to the previous tool.
    private func applySource(frozenImages: [CGDirectDisplayID: CGImage]) {
        guard !freeze || panels.allSatisfy({ frozenImages[$0.displayID] != nil }) else {
            finish(.failed)
            return
        }
        let pickable = ScreenshotCaptureEngine.pickableWindows(
            hideNextCapWindows: hideNextCapWindows,
            protectedWindowIDs: captureExcludedWindowIDs)
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        for panel in panels {
            let image = freeze ? frozenImages[panel.displayID] : nil
            panel.update(frozenImage: image,
                         windows: Self.pickableWindows(pickable,
                                                       on: panel.screenFrame,
                                                       mainScreenHeight: mainHeight))
        }
        sourceRefreshPending = false
        panels.forEach {
            $0.overlayView.refreshPointerState()
        }
    }

    private static func pickableWindows(_ entries: [(id: CGWindowID, bounds: CGRect)],
                                        on screenFrame: CGRect,
                                        mainScreenHeight: CGFloat)
        -> [ScreenshotSupport.PickableWindow] {
        entries.map { entry -> ScreenshotSupport.PickableWindow in
            let cocoa = ScreenshotSupport.cocoaRect(fromWindowServer: entry.bounds,
                                                    mainScreenHeight: mainScreenHeight)
            let viewRect = ScreenshotSupport.flippedViewRect(fromCocoa: cocoa,
                                                             screenFrame: screenFrame)
            return ScreenshotSupport.PickableWindow(windowID: entry.id, frame: viewRect)
        }.filter { $0.frame.intersects(CGRect(origin: .zero, size: screenFrame.size)) }
    }

    /// Live selection stays transparent, but the loupe still needs source
    /// pixels. Capture them once after the overlays exist; ScreenCaptureKit
    /// excludes this app's own panels, so the screen itself remains live.
    private func loadLiveLoupeImages() {
        let generation = sourceGeneration
        let hideWindows = hideNextCapWindows
        let excludedIDs = captureExcludedWindowIDs
        Task { @MainActor [weak self] in
            let images = await ScreenshotCaptureEngine.captureAllDisplays(
                includePointer: false,
                hideNextCapWindows: hideWindows,
                protectedWindowIDs: excludedIDs)
            guard let self, !self.finished, self.sourceGeneration == generation else { return }
            for panel in self.panels {
                panel.overlayView.updateLoupeImage(images[panel.displayID])
            }
        }
    }

    // MARK: - Keyboard

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            let inNotch = self.screenCaptureOptions?.controlsInNotch == true
                && event.window === NotchService.shared.presentationWindow
            guard event.window is ScreenshotOverlayPanel || inNotch else { return event }
            if inNotch {
                guard event.window?.attachedSheet == nil, !(event.window?.firstResponder is NSText),
                      !ShortcutCapture.isCapturing else { return event }
                let movesSelection = event.keyCode == UInt16(kVK_Space)
                    && (self.spaceIsDown || self.panelUnderMouse()?.overlayView.isDragging == true)
                if self.screenCaptureOptions?.hasFocusedControl == true,
                   event.keyCode != UInt16(kVK_Escape), !movesSelection { return event }
            }
            if event.type == .keyUp {
                guard event.keyCode == UInt16(kVK_Space), self.spaceIsDown else { return event }
                self.spaceIsDown = false
                return nil
            }
            switch Int(event.keyCode) {
            case kVK_Escape:
                self.finish(.cancelled)
            case kVK_Return, kVK_ANSI_KeypadEnter:
                self.confirmSelectionWithKeyboard()
            case kVK_Space:
                if let panel = self.panelUnderMouse(), panel.overlayView.isDragging {
                    // Holding Space moves the in-progress selection.
                    self.spaceIsDown = true
                } else { return event }
            case _ where Self.isRepeatRegionKey(event):
                self.repeatLastRegion()
            case _ where self.selectCaptureTool(for: event):
                break
            case _ where Self.isScrollingCaptureKey(event):
                self.toggleScrollingCapture()
            case _ where Self.isLoupeKey(event):
                self.toggleLoupe()
            case _ where Self.isCopyColorKey(event):
                guard self.loupeAcceptsKeyboardActions else { return event }
                self.copyLoupeColor()
            case _ where Self.isNudgeKey(event):
                guard self.loupeAcceptsKeyboardActions else { return event }
                self.nudgePointer(keyCode: Int(event.keyCode),
                                  fast: event.modifierFlags.contains(.shift))
            default:
                return event
            }
            return nil
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == UInt16(kVK_Escape) else { return }
            self?.finish(.cancelled)
        }
    }

    private func selectCaptureTool(for event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let tool = ScreenCaptureTool.matchingShortcut(event.charactersIgnoringModifiers),
              let screenCaptureOptions,
              // 关闭捕捉菜单时，会话内只接受这一个工具。
              screenCaptureOptions.showsCaptureMenu,
              screenCaptureOptions.availableTools.contains(tool)
        else { return false }
        screenCaptureOptions.select(tool)
        return true
    }

    /// The loupe toggle follows the typed character, with the physical slot
    /// as a fallback: the Z key sits elsewhere on some keyboard layouts and
    /// the localized hints promise the letter itself.
    private static func isLoupeKey(_ event: NSEvent) -> Bool {
        matchesShortcutKey(event, character: "z", physicalKeyCode: kVK_ANSI_Z)
    }

    private static func isScrollingCaptureKey(_ event: NSEvent) -> Bool {
        matchesShortcutKey(event, character: "s", physicalKeyCode: kVK_ANSI_S)
    }

    private static func isRepeatRegionKey(_ event: NSEvent) -> Bool {
        matchesShortcutKey(event, character: "r", physicalKeyCode: kVK_ANSI_R)
    }

    private func toggleScrollingCapture() {
        guard offersScrollingCapture else { return }
        guard let screenCaptureOptions else {
            scrollingCaptureEnabled.toggle()
            return
        }
        // 关闭捕捉菜单时，会话内不再切换工具。
        guard screenCaptureOptions.showsCaptureMenu else { return }
        if screenCaptureOptions.availableTools.contains(.scrolling) {
            screenCaptureOptions.select(scrollingCaptureEnabled ? .screenshot : .scrolling)
        } else {
            // A chooser can lack scrolling when its tools were narrowed; S
            // still toggles the original region-only capture.
            scrollingCaptureEnabled.toggle()
        }
        panels.forEach { $0.overlayView.refreshPointerState() }
    }

    fileprivate func toggleLoupe() {
        loupeEnabled.toggle()
        // Live mode has no frozen shot to sample. Pixels are fetched only
        // when the loupe actually turns on, and fresh each time, so it
        // magnifies what is on screen now instead of the session's opening
        // frame and idle sessions never pay for a capture.
        if loupeEnabled, !freeze {
            loadLiveLoupeImages()
        }
    }

    fileprivate func adjustLoupeZoom(by scrollDelta: CGFloat,
                                     stepped: Bool,
                                     isContinuous: Bool) {
        loupeZoom = stepped
            ? ScreenshotSupport.captureLoupeSteppedZoom(loupeZoom, adjustedBy: scrollDelta)
            : ScreenshotSupport.captureLoupeFastZoom(loupeZoom, adjustedBy: scrollDelta,
                                                     isContinuous: isContinuous)
    }

    /// C copies the color under the pointer in the configured picker format
    /// without ending the session, so a whole palette can be read off one
    /// frozen screen. Only meaningful while the loupe shows which pixel.
    private static func isCopyColorKey(_ event: NSEvent) -> Bool {
        matchesShortcutKey(event, character: "c", physicalKeyCode: kVK_ANSI_C)
    }

    /// Accept either the character promised by the shortcut hint or its
    /// physical ANSI key. The latter keeps shortcuts reachable on layouts
    /// whose printable character is non-Latin.
    private static func matchesShortcutKey(_ event: NSEvent,
                                           character: String,
                                           physicalKeyCode: Int) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        return event.charactersIgnoringModifiers?.lowercased() == character
            || Int(event.keyCode) == physicalKeyCode
    }

    private static func isNudgeKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        return [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow]
            .contains(Int(event.keyCode))
    }

    private var loupeAcceptsKeyboardActions: Bool {
        acceptsCaptureInput && loupeEnabled && !panels.contains(where: { $0.overlayView.isDragging })
    }

    private func copyLoupeColor() {
        guard loupeAcceptsKeyboardActions else { return }
        // The readout, ring and copy all sample the same loupe image. In live
        // selection that image is the snapshot loaded when the loupe opens;
        // toggling Z refreshes it without letting C copy a different frame
        // from the one currently drawn.
        panelUnderMouse()?.overlayView.copyLoupeColorUnderPointer()
    }

    /// Arrow keys nudge the pointer by exactly one device pixel (ten with
    /// Shift) while the loupe is up and no drag is in flight; nudging under
    /// a held button would resize the selection behind the person's back.
    /// The pointer may cross onto a neighbouring display; only when no
    /// display contains the target does it stop at the current edge.
    /// Warping generates no mouse event, so the overlays are refreshed by
    /// hand with the position just warped to.
    private func nudgePointer(keyCode: Int, fast: Bool) {
        guard loupeAcceptsKeyboardActions else { return }
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        switch keyCode {
        case kVK_LeftArrow: dx = -1
        case kVK_RightArrow: dx = 1
        case kVK_UpArrow: dy = 1
        case kVK_DownArrow: dy = -1
        default: return
        }
        let location = currentPointerLocation ?? NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(location, $0.frame, false) })
            ?? NSScreen.withMouse else { return }
        let delta = ScreenshotSupport.captureLoupeNudge(dx: dx,
                                                        dy: dy,
                                                        fast: fast,
                                                        scale: screen.backingScaleFactor)
        var target = CGPoint(x: location.x + delta.x, y: location.y + delta.y)
        if !NSScreen.screens.contains(where: { NSMouseInRect(target, $0.frame, false) }) {
            // The pointer spans [minX, maxX) x (minY, maxY], as NSMouseInRect counts it.
            let frame = screen.frame
            let pixel = 1 / max(screen.backingScaleFactor, 1)
            target = CGPoint(
                x: min(max(target.x, frame.minX), frame.maxX - pixel),
                y: min(max(target.y, frame.minY + pixel), frame.maxY))
        }
        currentPointerLocation = target
        let mainHeight = NSScreen.withMenuBar?.frame.height ?? 0
        CGWarpMouseCursorPosition(CGPoint(x: target.x, y: mainHeight - target.y))
        panels.forEach { $0.overlayView.refreshPointerState(mouseLocation: target) }
    }

    private func panelUnderMouse() -> ScreenshotOverlayPanel? {
        let location = currentPointerLocation ?? NSEvent.mouseLocation
        return panels.first { NSMouseInRect(location, $0.screenFrame, false) } ?? panels.first
    }

    private func keyPanelUnderMouse() -> ScreenshotOverlayPanel? {
        panelUnderMouse()
    }

    // MARK: - Confirmations (called by the views)

    private func confirmSelectionWithKeyboard() {
        if isPickingColor {
            guard acceptsCaptureInput, !panels.contains(where: { $0.overlayView.isDragging }),
                  let panel = panelUnderMouse() else { return }
            let location = currentPointerLocation ?? NSEvent.mouseLocation
            let point = CGPoint(x: location.x - panel.screenFrame.minX,
                                y: panel.screenFrame.maxY - location.y)
            confirmColor(at: point, on: panel)
        } else if acceptsWindowClick {
            captureFullDisplayUnderMouse()
        }
    }

    /// The surfaces stop answering the pointer the instant a picture starts
    /// being taken. They are either about to leave the screen or already gone,
    /// and the rest of the gesture must not begin a second capture.
    private func markCapturePending() {
        panels.forEach { $0.overlayView.isCapturePending = true }
    }

    /// Debug: complete the live session as a screenshot selection without a
    /// mouse gesture, so the hand-off can be filmed frame by frame.
    static func debugConfirmImageRegion(_ viewRect: CGRect) {
        guard let session = activeSession,
              let panel = session.panels.first,
              panel.frozenImage != nil else { return }
        session.markCapturePending()
        session.finishFrozenCrop(at: viewRect, on: panel)
    }

    /// Debug: complete the live session as a scrolling selection without a
    /// mouse gesture, so the hand-off can be filmed frame by frame.
    static func debugConfirmScrollingRegion(_ viewRect: CGRect) {
        guard let session = activeSession,
              let panel = session.panels.first else { return }
        session.markCapturePending()
        session.finish(.scrollingRegion(
            session.region(fromView: viewRect, on: panel, windowID: nil),
            backdrop: panel.frozenImage))
    }

    /// The picked area as the recorder needs it: whole even pixels of the
    /// source display, plus the same area in Cocoa points so a panel can be
    /// anchored to it. The point rectangle is derived from the SNAPPED pixels,
    /// so what gets recorded and what the person was shown never disagree.
    private func region(fromView viewRect: CGRect,
                        on panel: ScreenshotOverlayPanel,
                        windowID: CGWindowID?) -> RecorderSupport.Region {
        let displayPixels = CGRect(origin: .zero, size: panel.pixelSize)
        let raw = ScreenshotSupport.imagePixelRect(fromView: viewRect,
                                                   viewSize: panel.screenFrame.size,
                                                   imageSize: panel.pixelSize)
        let snapped = RecorderSupport.snappedPixelRect(raw, in: displayPixels)
        let scale = panel.pixelScale > 0 ? panel.pixelScale : 1
        let snappedView = CGRect(x: snapped.origin.x / scale,
                                 y: snapped.origin.y / scale,
                                 width: snapped.width / scale,
                                 height: snapped.height / scale)
        return RecorderSupport.Region(
            displayID: panel.displayID,
            windowID: windowID,
            pixelRect: snapped,
            anchorRect: ScreenshotSupport.cocoaRect(fromFlippedView: snappedView,
                                                    screenFrame: panel.screenFrame),
            scale: scale)
    }

    fileprivate func confirmRegion(_ viewRect: CGRect, on panel: ScreenshotOverlayPanel) {
        guard acceptsCaptureInput, activeMode != .color,
              viewRect.width >= 1, viewRect.height >= 1 else { return }
        markCapturePending()
        Self.lastRegion = (panel.displayID, viewRect)
        // 框定了但还没动作：编辑面立起来，截图 / 滚动截图 / 录制都在工具条上按。
        if awaitsConfirm, panel.frozenImage != nil {
            finishFrozenCrop(at: viewRect, on: panel)
            return
        }
        if scrollingCaptureEnabled {
            finish(.scrollingRegion(region(fromView: viewRect, on: panel, windowID: nil),
                                    backdrop: panel.frozenImage))
            return
        }
        if activeMode == .geometry {
            finish(.region(region(fromView: viewRect, on: panel, windowID: nil),
                           backdrop: panel.frozenImage))
            return
        }
        if panel.frozenImage != nil {
            finishFrozenCrop(at: viewRect, on: panel)
        } else {
            let pixelRect = ScreenshotSupport.imagePixelRect(
                fromView: viewRect,
                viewSize: panel.screenFrame.size,
                imageSize: panel.pixelSize)
            captureLive(displayID: panel.displayID,
                        pixelRect: pixelRect,
                        scale: panel.pixelScale,
                        anchorRect: anchorRect(forPixelRect: pixelRect, on: panel))
        }
    }

    /// Points rectangle matching the pixels actually captured: the snapped
    /// pixel rect divided back into points, in Cocoa global coordinates. The
    /// in-place editor pins its canvas to this rectangle, so the capture
    /// draws one-to-one. Anchoring to the raw view rectangle instead left the
    /// canvas a fraction of a pixel off the capture's pixel grid, and the
    /// whole region was resampled — it read soft the moment the mouse
    /// released (worst on 1x displays, where the snapping moves full pixels).
    private func anchorRect(forPixelRect pixelRect: CGRect,
                            on panel: ScreenshotOverlayPanel) -> CGRect {
        let scale = panel.pixelScale > 0 ? panel.pixelScale : 1
        let viewRect = CGRect(x: pixelRect.origin.x / scale,
                              y: pixelRect.origin.y / scale,
                              width: pixelRect.width / scale,
                              height: pixelRect.height / scale)
        return ScreenshotSupport.cocoaRect(fromFlippedView: viewRect,
                                           screenFrame: panel.screenFrame)
    }

    /// A dragged rectangle selects everything visible in that part of the still.
    private func finishFrozenCrop(at viewRect: CGRect, on panel: ScreenshotOverlayPanel) {
        let pixelRect = ScreenshotSupport.imagePixelRect(
            fromView: viewRect,
            viewSize: panel.screenFrame.size,
            imageSize: panel.frozenImageSize ?? panel.pixelSize)
        guard let frozen = panel.frozenImage,
              let cropped = frozen.cropping(to: pixelRect) else {
            finish(.failed)
            return
        }
        var capture = Capture(
            image: cropped,
            scale: panel.pixelScale,
            anchorRect: anchorRect(forPixelRect: pixelRect, on: panel),
            backdropImage: panel.frozenImage)
        capture.awaitingConfirm = awaitsConfirm
        finish(.captured(capture))
    }

    fileprivate func confirmWindow(_ windowID: CGWindowID,
                                   frame: CGRect,
                                   on panel: ScreenshotOverlayPanel) {
        guard acceptsCaptureInput, activeMode != .color else { return }
        markCapturePending()
        if scrollingCaptureEnabled {
            finish(.scrollingRegion(region(fromView: frame, on: panel, windowID: windowID),
                                    backdrop: panel.frozenImage))
            return
        }
        if activeMode == .geometry {
            finish(.region(region(fromView: frame, on: panel, windowID: windowID),
                           backdrop: panel.frozenImage))
            return
        }
        // 遮罩留到编辑器上屏后再撤：窗口捕获是按窗口过滤的合成，遮罩不在画面里；
        // 先撤遮罩会让整屏回到未压暗状态几十毫秒，交接看起来像"又画了一次框"。
        let wasFrozen = panel.frozenImage != nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            // A composite with an attached dialog may be captured at another
            // display's scale than this panel's; record the one it has.
            guard let result = await ScreenshotCaptureEngine.captureWindow(
                windowID, scale: panel.pixelScale, preferComposited: wasFrozen) else {
                self.finish(.failed)
                return
            }
            var capture = Capture(
                image: result.image,
                scale: result.scale,
                anchorRect: ScreenshotSupport.cocoaRect(
                    fromFlippedView: frame,
                    screenFrame: panel.screenFrame))
            // 遮罩外继续显示松手前的冻结帧：编辑器上屏时洞之外的像素一个都不换。
            capture.backdropImage = wasFrozen ? panel.frozenImage : nil
            self.finish(.captured(capture))
        }
    }

    private func captureFullDisplayUnderMouse() {
        guard acceptsCaptureInput, activeMode != .color else { return }
        guard let panel = panelUnderMouse() else { return }
        captureFullDisplay(on: panel)
    }

    fileprivate func captureFullDisplay(on panel: ScreenshotOverlayPanel) {
        markCapturePending()
        let whole = CGRect(origin: .zero, size: panel.screenFrame.size)
        // 整屏也是同一套：先把编辑面立起来，按下 ✓（或录制 / 滚动）才真的动作。
        if awaitsConfirm, panel.frozenImage != nil {
            finishFrozenCrop(at: whole, on: panel)
            return
        }
        if activeMode == .geometry {
            let selected = region(fromView: whole, on: panel, windowID: nil)
            finish(scrollingCaptureEnabled
                       ? .scrollingRegion(selected, backdrop: panel.frozenImage)
                       : .region(selected, backdrop: panel.frozenImage))
            return
        }
        if let frozen = panel.frozenImage {
            finish(.captured(Capture(image: frozen,
                                     scale: panel.pixelScale,
                                     anchorRect: panel.screenFrame)))
        } else {
            captureLive(displayID: panel.displayID,
                        pixelRect: nil,
                        scale: panel.pixelScale,
                        anchorRect: panel.screenFrame)
        }
    }

    private func repeatLastRegion() {
        guard offersRepeatLastRegion,
              let last = Self.lastRegion,
              let panel = repeatTargetPanel
        else { return }
        confirmRegion(last.viewRect, on: panel)
    }

    fileprivate func confirmColor(at viewPoint: CGPoint, on panel: ScreenshotOverlayPanel) {
        guard acceptsCaptureInput, activeMode == .color,
              let image = panel.frozenImage ?? panel.overlayView.loupeImage else { return }
        let point = ScreenshotSupport.imagePixelPoint(
            fromView: viewPoint,
            viewSize: panel.screenFrame.size,
            imageSize: CGSize(width: image.width, height: image.height))
        let x = min(max(Int(point.x.rounded(.down)), 0), image.width - 1)
        let y = min(max(Int(point.y.rounded(.down)), 0), image.height - 1)
        guard let color = QuickToolsSupport.sampledColor(in: image, x: x, y: y)
        else {
            finish(.failed)
            return
        }
        markCapturePending()
        finish(.color(color))
    }

    /// Live-mode confirmation: the panels leave the screen, the display is
    /// photographed, and only then does the session end. The brief hide is
    /// what the capture must not contain.
    private func captureLive(displayID: CGDirectDisplayID,
                             pixelRect: CGRect?,
                             scale: CGFloat,
                             anchorRect: CGRect) {
        // A region crop keeps its panels up through the capture: the dim and
        // the chrome paint outside the hole, the crop is the hole, and the
        // loupe hides for the pending state — so the pixels stay untouched
        // while the mask never leaves the screen, and releasing the mouse
        // reads as one continuous act. A full-display capture has no hole to
        // crop to, so its panels leave first, as they always did.
        if pixelRect == nil { retirePanels() }
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard var image = await ScreenshotCaptureEngine.captureDisplay(
                displayID,
                includePointer: self.includePointer,
                hideNextCapWindows: self.hideNextCapWindows,
                protectedWindowIDs: self.captureExcludedWindowIDs)
            else {
                self.finish(.failed)
                return
            }
            if let pixelRect {
                let clamped = ScreenshotSupport.clamp(
                    pixelRect,
                    to: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                guard let cropped = image.cropping(to: clamped) else {
                    self.finish(.failed)
                    return
                }
                image = cropped
            }
            var capture = Capture(image: image,
                                  scale: scale,
                                  anchorRect: anchorRect)
            capture.awaitingConfirm = self.awaitsConfirm
            self.finish(.captured(capture))
        }
    }

    func cancel() {
        finish(.cancelled)
    }

    /// A panel takes every press until its window is really gone, and AppKit
    /// fades it out after `orderOut`, so a quick click or the first scroll
    /// after a capture landed on the leaving panel. A session never shows its
    /// panels again, so they let go of the mouse first. Set alone, the flag
    /// reaches the window server only with the next commit, too late for a
    /// panel already fading, so the flush sends it before the panels leave.
    private func retirePanels() {
        panels.forEach { $0.ignoresMouseEvents = true }
        // The mask that took over sits under these panels and draws the same
        // dim: letting AppKit fade a leaving panel would stack the two dims
        // for the length of the fade — a whole-screen dark flash. Going
        // transparent first makes the removal instant.
        panels.forEach { $0.alphaValue = 0 }
        CATransaction.flush()
        panels.forEach { $0.orderOut(nil) }
    }

    deinit {
        // A session that goes away without ending would otherwise leave the
        // screen marked as taken and every capture feature dead until the app
        // is restarted. The wrong flag is always the one that lets a capture
        // start, never the one that blocks it.
        if !finished {
            Self.isSessionOnScreen = false
            if Self.activeSession === self { Self.activeSession = nil }
        }
    }

    private func finish(_ outcome: Outcome) {
        guard !finished else { return }
        finished = true
        Self.isSessionOnScreen = false
        if Self.activeSession === self { Self.activeSession = nil }
        screenCaptureOptions?.onSelectionChange = nil
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let globalKeyMonitor {
            NSEvent.removeMonitor(globalKeyMonitor)
            self.globalKeyMonitor = nil
        }
        // A gesture can still have events on the way, so the surfaces are made
        // inert before they leave the screen: whatever arrives after this
        // point finds nothing left to act on.
        markCapturePending()
        NSCursor.arrow.set()
        BackgroundCursor.setAllowed(false)
        let completion = completion
        self.completion = nil
        // The completion presents the next surface — the in-place editor and
        // its mask — and it must land first: the selection panels carry the
        // old dim, and retiring them before the new mask orders in leaves the
        // desktop, the menu bar and the Dock undimmed for the whole
        // presentation, which reads as a flash at the edges. Hand-off first,
        // panels out second: the dim never leaves the screen.
        completion?(outcome)
        retirePanels()
        panels.removeAll()
    }
}

// MARK: - Cursor

/// The window server ignores cursor changes from an app in the background,
/// and the capture panels keep the app there, so the crosshair the surface
/// asked for never appeared (measured on macOS 27). The connection property
/// lifts that only while a session is up. Resolved at runtime, so a macOS
/// that drops it degrades to the arrow pointer as before.
private enum BackgroundCursor {
    private typealias ConnectionID = UInt32
    private typealias SetPropertyFunction =
        @convention(c) (ConnectionID, ConnectionID, CFString, CFTypeRef) -> CGError

    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2) /* RTLD_DEFAULT */, name)
    }

    private static let connection: ConnectionID = {
        typealias Function = @convention(c) () -> ConnectionID
        guard let symbol = symbol("CGSMainConnectionID") else { return 0 }
        return unsafeBitCast(symbol, to: Function.self)()
    }()

    private static let setProperty: SetPropertyFunction? = {
        guard let symbol = symbol("CGSSetConnectionProperty") else { return nil }
        return unsafeBitCast(symbol, to: SetPropertyFunction.self)
    }()

    static func setAllowed(_ allowed: Bool) {
        guard connection != 0, let setProperty else { return }
        _ = setProperty(connection, connection, "SetsCursorInBackground" as CFString,
                        allowed ? kCFBooleanTrue : kCFBooleanFalse)
    }
}

// MARK: - Panel

/// Full-screen borderless panel for one display. Never activates the app;
/// becomes key only so Esc and friends arrive.
private final class ScreenshotOverlayPanel: OverlayPanel {
    let screenFrame: CGRect
    let displayID: CGDirectDisplayID
    let pixelScale: CGFloat
    private(set) var frozenImage: CGImage?
    private(set) var overlayViewStorage: ScreenshotOverlayView!
    private var backdropView: NSImageView!

    var overlayView: ScreenshotOverlayView { overlayViewStorage }

    var frozenImageSize: CGSize? {
        frozenImage.map { CGSize(width: $0.width, height: $0.height) }
    }

    /// Display size in pixels, for live-mode crop math.
    var pixelSize: CGSize {
        CGSize(width: screenFrame.width * pixelScale, height: screenFrame.height * pixelScale)
    }

    init(screen: NSScreen,
         frozenImage: CGImage?,
         windows: [ScreenshotSupport.PickableWindow],
         controller: ScreenshotSelectionController,
         strings: ScreenshotFeatureStrings,
         purpose: String?,
         screenCaptureOptions: ScreenCaptureSelectionOptions?) {
        screenFrame = screen.frame
        displayID = screen.displayID
        self.frozenImage = frozenImage
        pixelScale = screen.backingScaleFactor
        super.init(contentRect: screen.frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isReleasedWhenClosed = false
        isOpaque = frozenImage != nil
        backgroundColor = frozenImage == nil ? .clear : .black
        hasShadow = false
        // A frame change on this visible shielding window is scaled by the
        // window server around the window's centre. The dim, and the still
        // under it, then sit inside the display for a fraction of a second
        // instead of covering its width and height.
        animationBehavior = .none
        level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        // Live, the panel is clear, and with the controls in Dynamic Island it
        // draws nothing over the desktop until a drag starts. Left at its
        // default, a window hands a press on a fully transparent pixel to
        // whatever is under it, so the desktop took the drag instead of the
        // selection (#3005). Set explicitly, the panel takes every press.
        ignoresMouseEvents = false

        // The frozen still sits in its own view UNDER the chrome: a backing
        // layer configured before the view joins a window can lose its
        // contents, and the chrome's dim must paint over the image anyway.
        let container = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        let imageView = NSImageView(frame: container.bounds)
        imageView.image = frozenImage.map { NSImage(cgImage: $0, size: screen.frame.size) }
        imageView.imageScaling = .scaleAxesIndependently
        imageView.autoresizingMask = [.width, .height]
        container.addSubview(imageView)
        backdropView = imageView
        let view = ScreenshotOverlayView(frame: CGRect(origin: .zero, size: screen.frame.size),
                                         frozenImage: frozenImage,
                                         loupeImage: frozenImage,
                                         windows: windows,
                                         controller: controller,
                                         panel: self,
                                         strings: strings,
                                         purpose: purpose,
                                         screenCaptureOptions: screenCaptureOptions)
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        overlayViewStorage = view
        container.autoresizingMask = [.width, .height]
        contentView = container
    }

    /// Tool chrome lives in hosting views whose ideal size is a small bar.
    /// Accepting that size pulls this window in from every edge.
    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool) {
        super.setFrame(Self.frameCoveringScreen(screenFrame, insteadOf: frameRect), display: displayFlag)
    }

    private static func frameCoveringScreen(_ screen: NSRect, insteadOf requested: NSRect) -> NSRect {
        guard !screen.isEmpty else { return requested }
        let drifted = abs(requested.width - screen.width) > 1
            || abs(requested.height - screen.height) > 1
            || abs(requested.minX - screen.minX) > 1
            || abs(requested.minY - screen.minY) > 1
        return drifted ? screen : requested
    }

    /// New pixels for a tool that needs its own photograph, without the
    /// panel ever leaving the screen.
    func update(frozenImage: CGImage?, windows: [ScreenshotSupport.PickableWindow]) {
        self.frozenImage = frozenImage
        isOpaque = frozenImage != nil
        backgroundColor = frozenImage == nil ? .clear : .black
        backdropView.image = frozenImage.map { NSImage(cgImage: $0, size: screenFrame.size) }
        overlayView.update(frozenImage: frozenImage, windows: windows)
    }

    override var canBecomeKey: Bool { true }
}

// MARK: - View

/// Draws the frozen background, the dim, the selection, window highlights
/// and the magnifier; owns all mouse interaction. Flipped so
/// geometry matches image pixels (top-left origin) with no sign juggling.
private final class ScreenshotOverlayView: NSView {
    private var pointerHasMoved = false
    private var frozenImage: CGImage?
    fileprivate var loupeImage: CGImage?
    private var windows: [ScreenshotSupport.PickableWindow]
    /// Both are held weakly on purpose. The session hands its result over
    /// after the panels leave the screen, so the controller is already gone
    /// while the window server still delivers the tail of a gesture here.
    private weak var controller: ScreenshotSelectionController?
    private weak var panel: ScreenshotOverlayPanel?
    private let strings: ScreenshotFeatureStrings
    private let purpose: String?
    private let screenCaptureOptions: ScreenCaptureSelectionOptions?
    private let guideHost: PassThroughHostingView<CaptureGuideView>

    private var dragOrigin: CGPoint?
    private var lastDragPoint: CGPoint = .zero
    private var selection: CGRect = .zero
    private var hoverPoint: CGPoint = .zero
    private var pointerIsInside = false
    private var hoveredWindow: ScreenshotSupport.PickableWindow?
    /// 按下时锁定的目标窗口：从按下到截图接管一直挖洞，否则按下这一帧会落回整屏压暗，
    /// 窗口先亮后暗。拖动一开始就清掉，交给普通框选。
    private var pressedWindow: ScreenshotSupport.PickableWindow?
    private let highlightWindows = UserDefaults.standard.bool(forKey: DefaultsKey.screenshotHighlightWindows)
    /// The value just copied with C, shown briefly in the loupe's info bar
    /// because the regular HUD sits under these shielding-level panels.
    private var copiedValue: String?
    private var copiedValueReset: DispatchWorkItem?
    var isCapturePending = false {
        didSet {
            refreshGuideVisibility()
            needsDisplay = true
        }
    }

    var isDragging: Bool { dragOrigin != nil }

    /// A surface whose session is over answers nothing, so the rest of a
    /// gesture can neither reach a controller that is gone nor start a second
    /// capture behind the one already running.
    private var acceptsPointerInput: Bool {
        controller?.acceptsCaptureInput == true && ScreenshotSupport.selectionAcceptsPointerInput(
            sessionIsOver: controller?.isOver ?? true,
            capturePending: isCapturePending)
    }

    func update(frozenImage: CGImage?, windows: [ScreenshotSupport.PickableWindow]) {
        self.frozenImage = frozenImage
        self.loupeImage = frozenImage
        self.windows = windows
        refreshCaptureGuide()
        refreshPointerState()
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// With the controls in Dynamic Island, the island's panel holds key
    /// focus for its shortcuts and this surface never becomes key on its own.
    /// AppKit would then spend the first click making the window key and
    /// swallow it, so the first drag drew nothing. Claim it instead.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(frame: CGRect,
         frozenImage: CGImage?,
         loupeImage: CGImage?,
         windows: [ScreenshotSupport.PickableWindow],
         controller: ScreenshotSelectionController,
         panel: ScreenshotOverlayPanel,
         strings: ScreenshotFeatureStrings,
         purpose: String?,
         screenCaptureOptions: ScreenCaptureSelectionOptions?) {
        self.frozenImage = frozenImage
        self.loupeImage = loupeImage
        self.windows = windows
        self.controller = controller
        self.panel = panel
        self.strings = strings
        self.purpose = purpose
        self.screenCaptureOptions = screenCaptureOptions
        let host = PassThroughHostingView(fixedFrameRootView: CaptureGuideView(
            strings: strings,
            purpose: purpose,
            isFrozen: frozenImage != nil,
            offersScrollingCapture: controller.offersScrollingCapture,
            offersRepeatLastRegion: controller.offersRepeatLastRegion,
            requiresDraggedRegion: controller.requiresDraggedRegion,
            scrollingCaptureEnabled: controller.scrollingCaptureEnabled,
            loupeEnabled: controller.loupeEnabled,
            onToggleLoupe: { [weak controller] in controller?.toggleLoupe() },
            screenCaptureOptions: screenCaptureOptions))
        host.passesThrough = screenCaptureOptions == nil
        guideHost = host
        super.init(frame: frame)
        let tracking = NSTrackingArea(rect: .zero,
                                      options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited,
                                                .inVisibleRect],
                                      owner: self)
        addTrackingArea(tracking)
        addSubview(guideHost)
        refreshGuideVisibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    /// The panels never activate the app, and AppKit only reads cursor rects
    /// for the active app, so the pointer is set on every pointer event: the
    /// crosshair over the area to pick, the arrow over the clickable controls.
    private func refreshCursor(at point: CGPoint) {
        let overControl = !guideHost.isHidden && !guideHost.passesThrough
            && guideHost.frame.contains(point)
        if overControl {
            NSCursor.arrow.set()
            return
        }
        NSCursor.crosshair.set()
    }

    override func layout() {
        super.layout()
        let width = min(screenCaptureOptions == nil ? 680 : 620,
                        max(280, bounds.width - 32))
        let height: CGFloat = screenCaptureOptions != nil
            ? (screenCaptureOptions?.showsCaptureMenu == false ? 82 : 146)
            : 72
        guideHost.frame = CGRect(x: bounds.midX - width / 2,
                                 y: bounds.maxY - height - 32,
                                 width: width,
                                 height: height)
    }

    /// An explicit location covers pointer warps, whose new position may not
    /// be visible through NSEvent.mouseLocation yet when this runs.
    func refreshPointerState(mouseLocation: CGPoint? = nil) {
        guard let panel else { return }
        let global = mouseLocation ?? controller?.currentPointerLocation ?? NSEvent.mouseLocation
        let point = CGPoint(x: global.x - panel.screenFrame.minX,
                            y: panel.screenFrame.maxY - global.y)
        pointerIsInside = bounds.contains(point)
        if pointerIsInside {
            updatePointerHover(point)
        } else {
            hoveredWindow = nil
        }
        updatePointerHover(point)
        if pointerIsInside { refreshCursor(at: point) }
        needsDisplay = true
    }

    func updateLoupeImage(_ image: CGImage?) {
        loupeImage = image
        needsDisplay = true
    }

    func copyLoupeColorUnderPointer() {
        guard let loupeImage else { return }
        let point = isDragging ? lastDragPoint : hoverPoint
        let pixelPoint = ScreenshotSupport.imagePixelPoint(
            fromView: point,
            viewSize: bounds.size,
            imageSize: CGSize(width: loupeImage.width, height: loupeImage.height))
        let sample = loupePixelColor(in: loupeImage, at: pixelPoint)
        guard let color = sample.color,
              let value = ColorSamplerService.shared.copyQuietly(color)
        else { return }
        copiedValue = value
        copiedValueReset?.cancel()
        let reset = DispatchWorkItem { [weak self] in
            self?.copiedValue = nil
            self?.needsDisplay = true
        }
        copiedValueReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: reset)
        needsDisplay = true
    }

    func refreshCaptureGuide() {
        guideHost.rootView = CaptureGuideView(
            strings: strings,
            purpose: purpose,
            isFrozen: frozenImage != nil,
            offersScrollingCapture: controller?.offersScrollingCapture ?? false,
            offersRepeatLastRegion: controller?.offersRepeatLastRegion ?? false,
            requiresDraggedRegion: controller?.requiresDraggedRegion ?? false,
            scrollingCaptureEnabled: controller?.scrollingCaptureEnabled ?? false,
            loupeEnabled: controller?.loupeEnabled ?? false,
            onToggleLoupe: { [weak controller] in controller?.toggleLoupe() },
            screenCaptureOptions: screenCaptureOptions)
    }

    func captureToolDidChange() {
        dragOrigin = nil
        selection = .zero
        hoveredWindow = nil
        pressedWindow = nil
        refreshGuideVisibility()
        refreshCaptureGuide()
        needsLayout = true
        needsDisplay = true
        refreshPointerState()
    }

    // MARK: Mouse

    override func mouseMoved(with event: NSEvent) {
        pointerHasMoved = true
        controller?.currentPointerLocation = nil
        let point = convert(event.locationInWindow, from: nil)
        updatePointerHover(point)
        refreshCursor(at: point)
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        refreshPointerState()
        refreshGuideVisibility()
    }

    // System chrome can take pointer ownership without the pointer leaving
    // this display. Re-evaluate the real location so the chooser does not
    // disappear over the Dock, menu bar or its own interactive controls.
    override func mouseExited(with event: NSEvent) {
        refreshPointerState()
        refreshGuideVisibility()
    }

    override func scrollWheel(with event: NSEvent) {
        guard acceptsPointerInput, let controller, controller.loupeEnabled else {
            super.scrollWheel(with: event)
            return
        }
        let steppedByDefault = UserDefaults.standard.bool(
            forKey: DefaultsKey.screenshotLoupeSteppedZoomByDefault)
        let stepped = ScreenshotSupport.captureLoupeUsesSteppedZoom(
            steppedByDefault: steppedByDefault,
            optionPressed: event.modifierFlags.contains(.option))
        let wheelDelta: CGFloat
        if let cgEvent = event.cgEvent {
            wheelDelta = ScreenshotSupport.captureLoupeWheelDelta(
                scrollingDelta: event.scrollingDeltaY,
                lineDelta: cgEvent.getIntegerValueField(.scrollWheelEventDeltaAxis1),
                fixedPointDelta: cgEvent.getDoubleValueField(
                    .scrollWheelEventFixedPtDeltaAxis1))
        } else {
            wheelDelta = event.scrollingDeltaY
        }
        controller.adjustLoupeZoom(
            by: wheelDelta,
            stepped: stepped,
            isContinuous: event.hasPreciseScrollingDeltas)
    }

    override func mouseDown(with event: NSEvent) {
        guard acceptsPointerInput else { return }
        controller?.currentPointerLocation = nil
        let point = convert(event.locationInWindow, from: nil)
        pointerIsInside = true
        hoverPoint = point
        dragOrigin = point
        // 悬停的窗口在按下这一刻继续锁定并保持挖亮；不这样做，绘制会退回整屏压暗，
        // 窗口先变灰再进编辑器。
        pressedWindow = highlightWindows && controller?.acceptsWindowClick == true
            ? ScreenshotSupport.window(at: point, in: windows)
            : nil
        controller?.setSelectionInProgress(true)
        lastDragPoint = point
        selection = .zero
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard acceptsPointerInput, let controller, let origin = dragOrigin else { return }
        controller.currentPointerLocation = nil
        let point = convert(event.locationInWindow, from: nil)
        pointerIsInside = true
        hoverPoint = point
        // 按下后的手抖还在点击容差内：继续挖着窗口、不画那个 1pt 小框。清掉高亮会让
        // 洞先关上再出现，一次点击看起来像画了两次框。
        if pressedWindow != nil {
            guard !ScreenshotSupport.isClick(from: origin, to: point) else { return }
            pressedWindow = nil
        }
        if controller.isPickingColor {
            lastDragPoint = point
            needsDisplay = true
            return
        }
        if controller.spaceIsDown, selection.width > 0 {
            // Space pans the selection instead of resizing it.
            let delta = CGPoint(x: point.x - lastDragPoint.x, y: point.y - lastDragPoint.y)
            selection.origin.x += delta.x
            selection.origin.y += delta.y
            dragOrigin = CGPoint(x: origin.x + delta.x, y: origin.y + delta.y)
        } else {
            selection = ScreenshotSupport.selectionRect(
                from: origin,
                to: point,
                square: event.modifierFlags.contains(.shift),
                fromCenter: event.modifierFlags.contains(.option))
        }
        selection = ScreenshotSupport.clamp(selection, to: bounds)
        lastDragPoint = point
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard acceptsPointerInput, let controller, let panel else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard let origin = dragOrigin else { return }
        dragOrigin = nil
        controller.spaceIsDown = false

        if controller.isPickingColor {
            selection = .zero
            controller.confirmColor(at: point, on: panel)
            return
        }

        let clicked = ScreenshotSupport.isClick(from: origin, to: point)
        if clicked {
            if controller.acceptsWindowClick,
               let target = ScreenshotSupport.window(at: point, in: windows) {
                controller.confirmWindow(target.windowID, frame: target.frame, on: panel)
            }
            selection = .zero
            needsDisplay = true
            controller.setSelectionInProgress(false)
            return
        }
        guard selection.width >= 2, selection.height >= 2 else {
            selection = .zero
            controller.setSelectionInProgress(false)
            needsDisplay = true
            return
        }
        controller.confirmRegion(selection, on: panel)
    }

    func refreshGuideVisibility() {
        guard screenCaptureOptions?.controlsInNotch != true, let panel else {
            guideHost.isHidden = true
            return
        }
        if screenCaptureOptions?.omitsCaptureGuide == true {
            guideHost.isHidden = true
            return
        }
        let global = controller?.currentPointerLocation ?? NSEvent.mouseLocation
        guideHost.isHidden = !ScreenshotSupport.captureGuideIsVisible(
            pointerOnDisplay: NSMouseInRect(global, panel.screenFrame, false),
            selectionInProgress: controller?.selectionInProgress ?? true,
            capturePending: isCapturePending)
    }

    private func updatePointerHover(_ point: CGPoint) {
        pointerIsInside = true
        hoverPoint = point
        hoveredWindow = highlightWindows && controller?.acceptsWindowClick == true
            ? ScreenshotSupport.window(at: point, in: windows)
            : nil
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext,
              let controller,
              let panel
        else { return }
        let notchChooser = screenCaptureOptions?.controlsInNotch == true
        context.setFillColor(CGColor(gray: 0, alpha: ScreenshotSupport.selectionDimBlack))
        if selection.width > 0, selection.height > 0 {
            context.beginPath()
            context.addRect(bounds)
            // A pending capture keeps its hole rounded unless the pixels will
            // be re-photographed off the live screen (frozenImage == nil):
            // there the hole must be the exact square rectangle, or the
            // rounded-corner notches bake a sliver of dim into the export.
            // The frozen-crop path cuts from the clean frozen image, so its
            // hole stays rounded and the region's corners never flash at the
            // moment of release.
            let hole: CGPath
            if isCapturePending, frozenImage == nil {
                hole = CGPath(rect: selection, transform: nil)
            } else {
                hole = CGPath(roundedRect: selection,
                              cornerWidth: ScreenshotSupport.CaptureRegionChrome.cornerRadius,
                              cornerHeight: ScreenshotSupport.CaptureRegionChrome.cornerRadius,
                              transform: nil)
            }
            context.addPath(hole)
            context.fillPath(using: .evenOdd)
            drawSelectionChrome(context, pixelScale: panel.pixelScale)
        } else if !notchChooser || pointerHasMoved,
                  let target = ScreenshotSupport.punchedWindow(hovered: hoveredWindow,
                                                               pressed: pressedWindow,
                                                               isDragging: dragOrigin != nil) {
            // 目标窗口从遮罩里挖出来，看到的就是最终截图的亮度（跟原生 ⌘⇧4+空格 一致）。
            // 洞用与选区、就地编辑器遮罩同一个圆角，松手交接时四角亮度也不变。
            context.beginPath()
            context.addRect(bounds)
            context.addPath(CGPath(roundedRect: target.frame,
                                   cornerWidth: ScreenshotSupport.CaptureRegionChrome.cornerRadius,
                                   cornerHeight: ScreenshotSupport.CaptureRegionChrome.cornerRadius,
                                   transform: nil))
            context.fillPath(using: .evenOdd)
            drawWindowHighlight(context, rect: target.frame)
        } else {
            context.fill(bounds)
        }

        if controller.loupeEnabled, !controller.spaceIsDown,
           !isCapturePending, pointerIsInside, let loupeImage {
            let point = isDragging ? lastDragPoint : hoverPoint
            drawCaptureLoupe(context,
                             image: loupeImage,
                             near: point,
                             zoom: controller.loupeZoom)
        }
    }

    /// The one chrome both moments of a capture share: a hairline of the
    /// accent blue inside the region's edge and a soft shadow lifting it off
    /// the dim. Releasing the mouse changes nothing the eye can see — the
    /// in-place editor draws the same line over the same pixels. The old 3pt
    /// line, its blue glow and the white inner stroke read as a different,
    /// heavier object than the editor's border and added nothing the dim
    /// does not already provide.
    private func drawSelectionChrome(_ context: CGContext, pixelScale: CGFloat) {
        // Inset by half the line width, so the 2pt stroke lies inside the
        // region's edge exactly where the editor's border will sit.
        let chrome = ScreenshotSupport.CaptureRegionChrome.self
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

        let pixelWidth = Int((selection.width * pixelScale).rounded())
        let pixelHeight = Int((selection.height * pixelScale).rounded())
        // The size badge ends with the drag: the pending state keeps only the
        // chrome, so the moment of release looks the same as the editor's.
        guard !isCapturePending else { return }
        drawBadge("\(pixelWidth) × \(pixelHeight)",
                  near: CGPoint(x: selection.midX, y: selection.maxY + 10))
    }

    /// 与选区描边同一几何：线落在洞的边上，按下与松手看到的都是同一条线。
    private func drawWindowHighlight(_ context: CGContext, rect: CGRect) {
        let chrome = ScreenshotSupport.CaptureRegionChrome.self
        let half = chrome.borderWidth / 2
        let path = CGPath(roundedRect: rect.insetBy(dx: half, dy: half),
                          cornerWidth: chrome.cornerRadius,
                          cornerHeight: chrome.cornerRadius,
                          transform: nil)
        context.addPath(path)
        context.setStrokeColor(CGColor(srgbRed: chrome.blue.red,
                                       green: chrome.blue.green,
                                       blue: chrome.blue.blue, alpha: 0.95))
        context.setLineWidth(chrome.borderWidth)
        context.strokePath()
    }

    // MARK: Pixel loupe

    private func drawCaptureLoupe(_ context: CGContext,
                                  image: CGImage,
                                  near point: CGPoint,
                                  zoom: CGFloat) {
        let imageSize = CGSize(width: image.width, height: image.height)
        let pixelPoint = ScreenshotSupport.imagePixelPoint(
            fromView: point,
            viewSize: bounds.size,
            imageSize: imageSize)
        let sampleSide = ScreenshotSupport.captureLoupeSampleSide(zoom: zoom)
        let source = ScreenshotSupport.cropLoupeSampleRect(
            around: pixelPoint,
            imageSize: imageSize,
            sideLength: sampleSide)
        guard let sample = image.cropping(to: source) else { return }

        let side = ScreenshotSupport.captureLoupeFrameSide
        let infoHeight: CGFloat = 24
        let infoGap: CGFloat = 6
        let block = captureLoupeFrame(
            near: point,
            size: CGSize(width: side, height: side + infoGap + infoHeight))
        let frame = CGRect(x: block.minX, y: block.minY, width: side, height: side)
        let path = CGPath(roundedRect: frame,
                          cornerWidth: 9,
                          cornerHeight: 9,
                          transform: nil)
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.interpolationQuality = .none
        // CGImage draws bottom-up inside the flipped overlay, so mirror only
        // this destination to keep the magnified pixels upright.
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        let flippedFrame = CGRect(x: frame.minX,
                                  y: bounds.height - frame.maxY,
                                  width: frame.width,
                                  height: frame.height)
        context.draw(sample, in: flippedFrame)
        context.restoreGState()

        // A ring around the target pixel rather than lines through it: the
        // ring sits just outside the pixel so the sample keeps its own color
        // (issue #755), and the pixel grid underneath makes each
        // magnified cell read as the single screen pixel it is.
        let target = ScreenshotSupport.captureLoupeTargetPixelRect(
            around: pixelPoint,
            source: source,
            frame: frame)
        let ring = target.insetBy(dx: -1, dy: -1)
        let reticle = CGMutablePath()
        reticle.addRect(ring)
        // Arms still carry the eye in from the frame edges, which is what the
        // selection tools aim with, and stop before they reach the pixel.
        let arms = [
            (CGPoint(x: ring.midX, y: frame.minY), CGPoint(x: ring.midX, y: ring.minY)),
            (CGPoint(x: ring.midX, y: ring.maxY), CGPoint(x: ring.midX, y: frame.maxY)),
            (CGPoint(x: frame.minX, y: ring.midY), CGPoint(x: ring.minX, y: ring.midY)),
            (CGPoint(x: ring.maxX, y: ring.midY), CGPoint(x: frame.maxX, y: ring.midY)),
        ]
        for (start, end) in arms where end.x > start.x || end.y > start.y {
            reticle.move(to: start)
            reticle.addLine(to: end)
        }

        context.saveGState()
        context.addPath(path)
        context.clip()
        if ScreenshotSupport.captureLoupeGridVisible(
            frameSide: side, sampleSide: max(source.width, source.height)) {
            drawLoupeGrid(context, frame: frame, source: source)
        }
        context.addPath(reticle)
        context.setStrokeColor(CGColor(gray: 0, alpha: 0.76))
        context.setLineWidth(3)
        context.strokePath()
        context.addPath(reticle)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.92))
        context.setLineWidth(1)
        context.strokePath()
        context.restoreGState()

        context.saveGState()
        context.addPath(path)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.95))
        context.setLineWidth(1.5)
        context.strokePath()
        context.restoreGState()

        drawLoupeInfo(context,
                      in: CGRect(x: frame.minX,
                                 y: frame.maxY + infoGap,
                                 width: frame.width,
                                 height: infoHeight),
                      image: image,
                      pixelPoint: pixelPoint)
    }

    /// Pixel grid: a faint line between every pair of sampled
    /// pixels, so each cell reads as the single screen pixel it magnifies.
    private func drawLoupeGrid(_ context: CGContext, frame: CGRect, source: CGRect) {
        let columns = Int(source.width)
        let rows = Int(source.height)
        guard columns > 1, rows > 1 else { return }
        context.saveGState()
        context.setStrokeColor(CGColor(gray: 0, alpha: 0.28))
        context.setLineWidth(1)
        for column in 1..<columns {
            let x = frame.minX + CGFloat(column) * frame.width / CGFloat(columns)
            context.move(to: CGPoint(x: x, y: frame.minY))
            context.addLine(to: CGPoint(x: x, y: frame.maxY))
        }
        for row in 1..<rows {
            let y = frame.minY + CGFloat(row) * frame.height / CGFloat(rows)
            context.move(to: CGPoint(x: frame.minX, y: y))
            context.addLine(to: CGPoint(x: frame.maxX, y: y))
        }
        context.strokePath()
        context.restoreGState()
    }

    private func loupePixelColor(in image: CGImage,
                                 at pixelPoint: CGPoint) -> (color: NSColor?, point: CGPoint) {
        let x = min(max(Int(pixelPoint.x.rounded(.down)), 0), image.width - 1)
        let y = min(max(Int(pixelPoint.y.rounded(.down)), 0), image.height - 1)
        let point = CGPoint(x: x, y: y)
        return (QuickToolsSupport.sampledColor(in: image, x: x, y: y), point)
    }

    /// Readout bar under the magnifier: a swatch of the pixel under the
    /// pointer, its value in the same format C would copy, and its position
    /// in display pixels.
    private func drawLoupeInfo(_ context: CGContext,
                               in rect: CGRect,
                               image: CGImage,
                               pixelPoint: CGPoint) {
        let sample = loupePixelColor(in: image, at: pixelPoint)
        let x = Int(sample.point.x)
        let y = Int(sample.point.y)
        var swatch: NSColor?
        var value = ""
        if let color = sample.color,
           let srgb = color.usingColorSpace(.sRGB) {
            swatch = srgb
            value = ColorSamplerService.shared.formattedValue(color) ?? ""
        }
        let text: String
        if let copiedValue {
            text = "✓ \(copiedValue)"
        } else {
            text = value.isEmpty ? "\(x), \(y)" : "\(value)   \(x), \(y)"
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let textSize = text.size(withAttributes: attributes)
        let swatchSide: CGFloat = swatch == nil ? 0 : 12
        let swatchGap: CGFloat = swatch == nil ? 0 : 7
        let contentWidth = swatchSide + swatchGap + textSize.width
        let barWidth = min(max(contentWidth + 20, rect.width), bounds.width - 12)
        var bar = CGRect(x: rect.midX - barWidth / 2,
                         y: rect.minY,
                         width: barWidth,
                         height: rect.height)
        bar.origin.x = min(max(bar.origin.x, bounds.minX + 6),
                           bounds.maxX - bar.width - 6)
        let path = CGPath(roundedRect: bar, cornerWidth: 7, cornerHeight: 7,
                          transform: nil)
        context.saveGState()
        context.addPath(path)
        context.setFillColor(CGColor(gray: 0, alpha: 0.72))
        context.fillPath()
        context.restoreGState()

        var cursor = bar.minX + (bar.width - contentWidth) / 2
        if let swatch {
            let swatchRect = CGRect(x: cursor,
                                    y: bar.midY - swatchSide / 2,
                                    width: swatchSide,
                                    height: swatchSide)
            context.saveGState()
            context.setFillColor(swatch.cgColor)
            context.fill(swatchRect)
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.85))
            context.setLineWidth(1)
            context.stroke(swatchRect)
            context.restoreGState()
            cursor += swatchSide + swatchGap
        }
        text.draw(at: CGPoint(x: cursor, y: bar.midY - textSize.height / 2),
                  withAttributes: attributes)
    }

    private func captureLoupeFrame(near point: CGPoint, size: CGSize) -> CGRect {
        let gap: CGFloat = 16
        let inset: CGFloat = 8
        var origin = CGPoint(x: point.x + gap,
                             y: point.y - size.height - gap)
        if origin.x + size.width > bounds.maxX - inset {
            origin.x = point.x - size.width - gap
        }
        if origin.y < bounds.minY + inset {
            origin.y = point.y + gap
        }
        origin.x = min(max(origin.x, bounds.minX + inset),
                       bounds.maxX - size.width - inset)
        origin.y = min(max(origin.y, bounds.minY + inset),
                       bounds.maxY - size.height - inset)
        return CGRect(origin: origin, size: size)
    }

    // MARK: Text chrome

    private func drawBadge(_ text: String, near point: CGPoint) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attributes)
        var rect = CGRect(x: point.x - size.width / 2 - 7,
                          y: point.y - 3,
                          width: size.width + 14,
                          height: size.height + 6)
        rect.origin.x = max(6, min(rect.origin.x, bounds.maxX - rect.width - 6))
        rect.origin.y = max(6, min(rect.origin.y, bounds.maxY - rect.height - 6))
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        NSColor(white: 0, alpha: 0.72).setFill()
        path.fill()
        text.draw(at: CGPoint(x: rect.minX + 7, y: rect.minY + 3), withAttributes: attributes)
    }

}

private final class PassThroughHostingView<Content: View>: NSHostingView<Content> {
    var passesThrough = true
    /// The guide gets its frame from the overlay's layout. Its changing
    /// ideal size must not resize the shielding window.
    convenience init(fixedFrameRootView rootView: Content) {
        self.init(rootView: rootView)
        sizingOptions = []
        safeAreaRegions = []
        translatesAutoresizingMaskIntoConstraints = true
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        passesThrough ? nil : super.hitTest(point)
    }
}

/// The backing plate the capture chrome draws behind its text.
///
/// The shared `HUDBackdrop` cannot serve here: its material blends with what
/// sits behind the window, and this chrome lives inside the overlay window,
/// which is opaque while it shows the frozen still. Blending there would read
/// the live desktop instead of the still the person is aiming at. The plate is
/// the part that fixes contrast anyway, so keep the material these panels
/// already draw and add only the plate over it.
private struct CaptureChromeBackdrop<S: Shape>: View {
    let material: Material
    let shape: S

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Reduced transparency already gives an opaque material, so the plate
    /// steps aside; otherwise it carries the same calibration the shared
    /// backdrop documents.
    private var plateOpacity: Double {
        guard !reduceTransparency else { return 0 }
        return HUDBackdrop.plateOpacity(dark: colorScheme == .dark)
    }

    var body: some View {
        shape.fill(material)
            .overlay(shape.fill(colorScheme == .dark ? Color.black : Color.white)
                        .opacity(plateOpacity))
    }
}

private struct CaptureGuideView: View {
    let strings: ScreenshotFeatureStrings
    let purpose: String?
    let isFrozen: Bool
    let offersScrollingCapture: Bool
    let offersRepeatLastRegion: Bool
    let requiresDraggedRegion: Bool
    let scrollingCaptureEnabled: Bool
    let loupeEnabled: Bool
    let onToggleLoupe: () -> Void
    let screenCaptureOptions: ScreenCaptureSelectionOptions?

    var body: some View {
        if let screenCaptureOptions {
            if screenCaptureOptions.omitsCaptureGuide {
                EmptyView()
            } else {
                UnifiedCaptureGuideContent(strings: strings,
                                           isFrozen: isFrozen,
                                           options: screenCaptureOptions,
                                           offersScrollingCapture: offersScrollingCapture,
                                           scrollingCaptureEnabled: scrollingCaptureEnabled,
                                           loupeEnabled: loupeEnabled,
                                           onToggleLoupe: onToggleLoupe)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(true)
            }
        } else {
            standardGuide
        }
    }

    private var standardGuide: some View {
        HStack(spacing: 12) {
            Image(systemName: "viewfinder")
                .font(.system(size: 17, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 8)
            HStack(spacing: 7) {
                if !requiresDraggedRegion && !scrollingCaptureEnabled {
                    CaptureKeyHint(key: "↩", icon: "rectangle.inset.filled")
                }
                if offersScrollingCapture {
                    CaptureKeyHint(key: scrollingCaptureEnabled ? "S on" : "S",
                                   icon: "rectangle.stack")
                }
                CaptureKeyHint(key: loupeEnabled ? "Z on" : "Z",
                               icon: "plus.magnifyingglass")
                if loupeEnabled {
                    CaptureKeyHint(key: "C", icon: "doc.on.doc")
                }
                if offersRepeatLastRegion {
                    CaptureKeyHint(key: "R", icon: "rectangle.dashed")
                }
                CaptureKeyHint(key: "esc", icon: "xmark")
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CaptureChromeBackdrop(
            material: .regularMaterial,
            shape: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.22), radius: 18, y: 7)
        .allowsHitTesting(false)
    }

    private var title: String {
        guard let purpose, !purpose.isEmpty else { return strings.hintDrag }
        return purpose
    }

    private var subtitle: String {
        let base = requiresDraggedRegion || scrollingCaptureEnabled
            ? strings.scrollingCaptureSelectionHint
            : isFrozen ? strings.frozenSelectionHint
            : purpose?.isEmpty == false
            ? strings.hintDrag + "  ·  " + strings.hintClick
            : strings.hintClick
        guard offersScrollingCapture else { return base }
        let scrolling = scrollingCaptureEnabled
            ? strings.scrollingCaptureHintOn
            : strings.scrollingCaptureHintOff
        return base + "  ·  " + scrolling
    }

}

private struct UnifiedCaptureGuideContent: View {
    let strings: ScreenshotFeatureStrings
    let isFrozen: Bool
    @ObservedObject var options: ScreenCaptureSelectionOptions
    @ObservedObject private var l10n = L10n.shared
    let offersScrollingCapture: Bool
    let scrollingCaptureEnabled: Bool
    let loupeEnabled: Bool
    let onToggleLoupe: () -> Void
    @State private var hoveredTool: ScreenCaptureTool?
    @State private var loupeHovered = false

    var body: some View {
        VStack(spacing: 8) {
            if options.showsCaptureMenu {
                HStack(spacing: 8) {
                    captureModePalette
                    escapeHint
                }
            }
            HStack(spacing: 8) {
                contextualGuide
                if !options.showsCaptureMenu {
                    escapeHint
                }
            }
        }
    }

    private var contextualGuide: some View {
        HStack(spacing: 7) {
            Text(subtitle)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .help(options.selectedTool == .text ? l10n.s.ocrCaption : subtitle)
            if options.selectedTool != .color {
                loupeToggle
                if loupeEnabled {
                    CaptureKeyHint(key: "C", icon: "doc.on.doc")
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(CaptureChromeBackdrop(material: .ultraThinMaterial,
                                          shape: Capsule(style: .continuous)))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
    }

    /// 放大镜是选区内的视图开关，做成胶囊里的可点操作，鼠标用户不必记 Z；
    /// 开启态用强调色填充，和纯提示的 C 胶囊区分开。
    private var loupeToggle: some View {
        Button(action: onToggleLoupe) {
            HStack(spacing: 5) {
                Image(systemName: "plus.magnifyingglass")
                    .font(.system(size: 10, weight: .semibold))
                Text(loupeEnabled ? "Z on" : "Z")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(loupeEnabled ? Color.white : Color.secondary)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(loupeEnabled ? Color.accentColor
                        : Color.primary.opacity(loupeHovered ? 0.14 : 0.06),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { loupeHovered = hovering }
        }
        .help(strings.hintLoupe)
        .accessibilityLabel(strings.hintLoupe)
        .accessibilityAddTraits(loupeEnabled ? .isSelected : [])
    }

    private var escapeHint: some View {
        HStack(spacing: 5) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
            Text("esc")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: options.showsCaptureMenu ? 56 : 30)
        .background(CaptureChromeBackdrop(
            material: .regularMaterial,
            shape: RoundedRectangle(cornerRadius: 14, style: .continuous)))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
    }

    private var captureModePalette: some View {
        HStack(spacing: 2) {
            ForEach(options.availableTools, id: \.self) { tool in
                captureModeButton(tool)
            }
        }
        .padding(4)
        .background(CaptureChromeBackdrop(
            material: .regularMaterial,
            shape: RoundedRectangle(cornerRadius: 14, style: .continuous)))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
    }

    private func captureModeButton(_ tool: ScreenCaptureTool) -> some View {
        let selected = options.selectedTool == tool
        let hovered = hoveredTool == tool
        let title = tool.settingsTitle(l10n.s, language: l10n.language)
        return Button {
            // Animating this publishes the new tool through the hosting view
            // that fills the display. That view then asks the window to adopt
            // the bar's size, and the window server scales the request.
            options.select(tool)
        } label: {
            VStack(spacing: 3) {
                HStack(spacing: 6) {
                    Text(tool.shortcutKey)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .frame(width: 19, height: 19)
                        .background(selected ? Color.accentColor : Color.primary.opacity(0.11),
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    Image(systemName: tool.systemImageName)
                        .font(.system(size: 13, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                }
                Text(title)
                    .font(.system(size: 10, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.78))
            .frame(width: 116, height: 48)
            .background(selected ? Color.accentColor.opacity(0.16)
                        : Color.primary.opacity(hovered ? 0.08 : 0.035),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(selected ? 0.48 : 0), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                hoveredTool = hovering ? tool : nil
            }
        }
        .help("\(title) (\(tool.shortcutKey))")
        .accessibilityLabel(title)
        .accessibilityValue(tool.shortcutKey)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var subtitle: String {
        switch options.selectedTool {
        case .screenshot:
            if scrollingCaptureEnabled { return strings.scrollingCaptureSelectionHint }
            let base = isFrozen ? strings.frozenSelectionHint : strings.hintDrag + "  ·  " + strings.hintClick
            guard offersScrollingCapture, options.showsCaptureMenu else { return base }
            return base + "  ·  " + strings.scrollingCaptureHintOff
        case .scrolling:
            return strings.scrollingCaptureSelectionHint + "  ·  " + strings.hintClick
        case .recording:
            return FeatureStrings.recorder(l10n.language).selectionPurpose
                + "  ·  " + strings.hintDrag + "  ·  " + strings.hintClick
        case .text:
            return isFrozen ? l10n.s.ocrName + "  ·  " + strings.frozenSelectionHint : l10n.s.ocrCaption
        case .color:
            return l10n.s.colorPickerCaption
        }
    }
}

private struct CaptureKeyHint: View {
    let key: String
    let icon: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
