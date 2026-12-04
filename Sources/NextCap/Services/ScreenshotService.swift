// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ImageIO

/// The screenshot tool: freeze-first area, window and full screen capture
/// with an annotation editor, pinned floating captures and direct clipboard
/// or file output. Purely on demand and needs Screen Recording, requested
/// contextually on first use. The shared screen-capture service owns the
/// general shortcut and hands completed pictures back here.
final class ScreenshotService: ObservableObject {
    static let shared = ScreenshotService()

    @Published private(set) var fullScreenShortcutRegistrationFailed = false
    @Published private(set) var repeatRegionShortcutRegistrationFailed = false
    @Published private(set) var lastCaptureShortcutRegistrationFailed = false
    @Published private(set) var clipboardShortcutRegistrationFailed = false

    /// Identifies the newest capture, so opening it from the last-capture
    /// shortcut can take down only the shelf copy that capture put there.
    private var latestCaptureToken = UUID()

    private let lastCaptureHotkey = QuickToolHotkey(id: 22)
    private let fullScreenHotkey = QuickToolHotkey(id: 23)
    private let clipboardHotkey = QuickToolHotkey(id: 24)
    // Tool shortcuts occupy 25 and up in ScreenCaptureService; this one sits
    // clear of that range so adding a capture tool cannot collide with it.
    private let repeatRegionHotkey = QuickToolHotkey(id: 40)
    private var editors: [ScreenshotEditorController] = []
    private var directCaptureTask: Task<Void, Never>?
    private var autoCopyTask: Task<Void, Never>?
    private var autoCopyGeneration = 0
    private var autoShelfTasks: [UUID: Task<Void, Never>] = [:]
    /// Only the latest capture still has a preview that can discard it.
    /// Older captures stay on the shelf without a growing item registry.
    private var autoShelvedItem: (capture: UUID, item: UUID)?
    private var scrollingTask: Task<Void, Never>?
    private var scrollingCaptureID: UUID?
    private var scrollingFinishSignal: ScreenshotScrollingCapture.FinishSignal?
    /// The still the selection dim was showing; the guide and the result's
    /// mask keep painting it so neither hand-off swaps the masked pixels.
    private var scrollingBackdrop: CGImage?
    private let scrollingRegionGuide = CaptureRegionGuide()
    private let scrollingPreview = ScrollingCapturePreview()
    private lazy var scrollingClickGuard = ScrollingCaptureClickGuard(
        guideWindowNumber: { [weak self] in
            self?.scrollingRegionGuide.windowNumber.map(CGWindowID.init)
        })
    private var scrollingKeyMonitor: Any?
    /// Esc, as the scrolling session's way out (Carbon's kVK_Escape).
    private static let escapeKeyCode: UInt16 = 53

    private var hideNextCapWindows: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.screenshotHideNextCapWindows)
    }

    /// The surfaces that make up the act of capturing, kept out of the
    /// photograph: back-to-back captures would otherwise photograph the
    /// previous capture's toast.
    private var workflowWindowIDs: Set<CGWindowID> {
        var ids = ScreenCaptureService.shared.protectedWindowIDs
        if NotchSupport.isEnabled() { ids.formUnion(NotchService.shared.protectedWindowIDs) }
        if let number = QuickToolHUD.currentWindowNumber, number > 0 {
            ids.insert(CGWindowID(number))
        }
        if let number = QuickToolHUD.currentScrollingWindowNumber, number > 0 {
            ids.insert(CGWindowID(number))
        }
        if let number = scrollingRegionGuide.windowNumber, number > 0 {
            ids.insert(CGWindowID(number))
        }
        if let number = scrollingPreview.windowNumber, number > 0 {
            ids.insert(CGWindowID(number))
        }
        return ids
    }

    /// Ordinary windows somebody left on screen, which the "Hide NextCap
    /// windows" preference owns.
    private var contentWindowIDs: Set<CGWindowID> {
        var ids: Set<CGWindowID> = []
        for editor in editors {
            ids.formUnion(editor.protectedWindowIDs)
        }
        ids.formUnion(ScreenshotPinController.shared.protectedWindowIDs)
        return ids
    }

    private var protectedWindowIDs: Set<CGWindowID> {
        protectedWindowIDsForCapture(honoursVisibilityPreference: true)
    }

    func protectedWindowIDsForCapture(honoursVisibilityPreference: Bool) -> Set<CGWindowID> {
        ScreenshotCapturePolicy.protectedWindowIDs(
            workflowWindowIDs: workflowWindowIDs,
            contentWindowIDs: contentWindowIDs,
            honoursVisibilityPreference: honoursVisibilityPreference)
    }

    private var strings: ScreenshotFeatureStrings {
        FeatureStrings.screenshot(L10n.shared.language)
    }

    private init() {
        DispatchQueue.global(qos: .utility).async {
            ScreenshotSupport.removeTemporaryDragDirectories()
        }
        fullScreenHotkey.onPress = { [weak self] in self?.captureFullScreen() }
        repeatRegionHotkey.onPress = { [weak self] in self?.captureRepeatRegion() }
        lastCaptureHotkey.onPress = { [weak self] in self?.openLastCapture() }
        clipboardHotkey.onPress = { [weak self] in self?.openClipboardImage() }
    }

    func syncWithPreferences() {
        guard AppFeature.screenshot.isAvailable else {
            fullScreenShortcutRegistrationFailed = false
            repeatRegionShortcutRegistrationFailed = false
            lastCaptureShortcutRegistrationFailed = false
            clipboardShortcutRegistrationFailed = false
            fullScreenHotkey.unregister()
            repeatRegionHotkey.unregister()
            lastCaptureHotkey.unregister()
            clipboardHotkey.unregister()
            ScreenshotLastCaptureStore.clear()
            teardownSurfaces()
            return
        }
        let defaults = UserDefaults.standard
        let fullScreenEnabled = defaults.bool(
            forKey: DefaultsKey.screenshotFullScreenShortcutEnabled)
        let fullScreenShortcut = GlobalShortcut.saved(
            for: DefaultsKey.screenshotFullScreenShortcut,
            fallback: .screenshotFullScreenDefault)
        fullScreenShortcutRegistrationFailed = !fullScreenHotkey.sync(
            enabled: fullScreenEnabled,
            shortcut: fullScreenShortcut,
            storageKey: DefaultsKey.screenshotFullScreenShortcut)
        let repeatRegionEnabled = defaults.bool(
            forKey: DefaultsKey.screenshotRepeatRegionShortcutEnabled)
        let repeatRegionShortcut = GlobalShortcut.saved(
            for: DefaultsKey.screenshotRepeatRegionShortcut,
            fallback: .screenshotRepeatRegionDefault)
        repeatRegionShortcutRegistrationFailed = !repeatRegionHotkey.sync(
            enabled: repeatRegionEnabled,
            shortcut: repeatRegionShortcut,
            storageKey: DefaultsKey.screenshotRepeatRegionShortcut)
        let lastCaptureEnabled = defaults.bool(
            forKey: DefaultsKey.screenshotLastCaptureShortcutEnabled)
        let lastCaptureShortcut = GlobalShortcut.saved(
            for: DefaultsKey.screenshotLastCaptureShortcut,
            fallback: .screenshotLastCaptureDefault)
        lastCaptureShortcutRegistrationFailed = !lastCaptureHotkey.sync(
            enabled: lastCaptureEnabled,
            shortcut: lastCaptureShortcut,
            storageKey: DefaultsKey.screenshotLastCaptureShortcut)
        let clipboardEnabled = defaults.bool(
            forKey: DefaultsKey.screenshotClipboardShortcutEnabled)
        let clipboardShortcut = GlobalShortcut.saved(
            for: DefaultsKey.screenshotClipboardShortcut,
            fallback: .screenshotClipboardDefault)
        clipboardShortcutRegistrationFailed = !clipboardHotkey.sync(
            enabled: clipboardEnabled,
            shortcut: clipboardShortcut,
            storageKey: DefaultsKey.screenshotClipboardShortcut)
    }

    func suspend() {
        fullScreenHotkey.unregister()
        repeatRegionHotkey.unregister()
        lastCaptureHotkey.unregister()
        clipboardHotkey.unregister()
    }

    /// Hub-off means gone: open editors, pins and a selection in progress
    /// all leave the screen.
    private func teardownSurfaces() {
        ScreenCaptureService.shared.cancelCountdownIfActive()
        directCaptureTask?.cancel()
        directCaptureTask = nil
        autoCopyTask?.cancel()
        autoCopyTask = nil
        autoCopyGeneration += 1
        cancelAutoShelf()
        scrollingTask?.cancel()
        scrollingTask = nil
        scrollingCaptureID = nil
        scrollingFinishSignal = nil
        scrollingBackdrop = nil
        scrollingRegionGuide.hide()
        scrollingPreview.hide()
        scrollingClickGuard.stop()
        if let scrollingKeyMonitor {
            NSEvent.removeMonitor(scrollingKeyMonitor)
            self.scrollingKeyMonitor = nil
        }
        QuickToolHUD.dismissScrollingCapture()
        for editor in editors {
            editor.close()
        }
        editors.removeAll()
        ScreenshotPinController.shared.closeAll()
    }

    // MARK: - Entry

    /// Starts a capture; pressing the shortcut again while a countdown runs
    /// cancels it, and a session in progress is left alone.
    func capture() {
        ScreenCaptureService.shared.capture(initial: .screenshot)
    }

    func captureScrolling() {
        ScreenCaptureService.shared.capture(initial: .scrolling)
    }

    var hasActiveCapture: Bool { scrollingTask != nil || directCaptureTask != nil }

    @discardableResult
    func finishScrollingCaptureIfActive() -> Bool {
        guard scrollingTask != nil else { return false }
        QuickToolHUD.markScrollingCaptureFinishing()
        scrollingFinishSignal?.request()
        return true
    }

    /// Repeats the stored region in one step, exactly as the menu item does.
    func captureRepeatRegion() {
        ScreenCaptureService.shared.capture(initial: .screenshot, repeatLastRegion: true)
    }

    func captureFullScreen() {
        let chooser = ScreenCaptureService.shared
        guard !finishScrollingCaptureIfActive(), !chooser.cancelCountdownIfActive(),
              directCaptureTask == nil,
              !ScreenshotSelectionController.isSessionOnScreen else { return }
        guard Permissions.shared.screenRecording else {
            Permissions.shared.requestScreenRecording()
            return
        }
        let delay = ScreenshotSupport.sanitizedDelay(
            UserDefaults.standard.integer(forKey: DefaultsKey.screenshotDelay))
        chooser.performAfterDelay(delay) { [weak self] in
            self?.beginFullScreenCapture()
        }
    }

    func receiveUnifiedCapture(_ capture: ScreenshotSelectionController.Capture) {
        route(capture)
    }

    func receiveUnifiedScrollingRegion(_ region: RecorderSupport.Region, backdrop: CGImage?) {
        captureScrolling(region, backdrop: backdrop)
    }

    private func beginFullScreenCapture() {
        guard directCaptureTask == nil, !ScreenshotSelectionController.isSessionOnScreen else {
            return
        }
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) })
                ?? NSScreen.main,
              screen.displayID != 0 else {
            QuickToolHUD.show(icon: "camera.viewfinder", message: strings.captureFailed)
            return
        }
        let displayID = screen.displayID
        let scale = screen.backingScaleFactor
        let frame = screen.frame
        let includePointer = UserDefaults.standard.bool(forKey: DefaultsKey.screenshotIncludePointer)
        let hideWindows = hideNextCapWindows
        let protectedIDs = protectedWindowIDs
        directCaptureTask = Task { @MainActor [weak self] in
            let image = await ScreenshotCaptureEngine.captureDisplay(
                displayID,
                includePointer: includePointer,
                hideNextCapWindows: hideWindows,
                protectedWindowIDs: protectedIDs)
            guard let self, !Task.isCancelled else { return }
            self.directCaptureTask = nil
            guard let image else {
                QuickToolHUD.show(icon: "camera.viewfinder", message: self.strings.captureFailed)
                return
            }
            self.route(ScreenshotSelectionController.Capture(
                image: image,
                scale: scale,
                anchorRect: frame))
        }
    }

    private func captureScrolling(_ region: RecorderSupport.Region, backdrop: CGImage?) {
        guard scrollingTask == nil else { return }
        let automatic = UserDefaults.standard.bool(forKey: DefaultsKey.screenshotScrollingAutoScroll)
        if automatic, !Permissions.shared.accessibility {
            Permissions.shared.requestAccessibility()
            return
        }
        let hideWindows = hideNextCapWindows
        let scrollTarget = ScreenshotAutomaticScroller.targetWindow(
            region: region,
            hideNextCapWindows: hideWindows,
            protectedWindowIDs: protectedWindowIDs)
        // #region debug-point A:session-target
        InlineScrollWheelDebug.report("ScreenshotService.captureScrolling", hypothesis: "A",
                                      "session target resolved", data: [
            "targetID": scrollTarget?.id as Any,
            "targetPID": scrollTarget?.pid as Any,
            "bounds": scrollTarget.map { "\($0.bounds)" } as Any,
            "point": scrollTarget.map { "\($0.point)" } as Any,
            "automatic": automatic,
            "nextCapActive": NSApp.isActive,
            "frontmostPID": NSWorkspace.shared.frontmostApplication?.processIdentifier as Any])
        // #endregion
        let scroller = automatic ? ScreenshotAutomaticScroller(
            region: region, hideNextCapWindows: hideWindows, protectedWindowIDs: protectedWindowIDs) : nil
        if automatic, scroller == nil {
            QuickToolHUD.show(icon: "rectangle.stack", message: strings.captureFailed)
            return
        }
        let finishSignal = ScreenshotScrollingCapture.FinishSignal()
        scrollingFinishSignal = finishSignal
        scrollingBackdrop = backdrop
        scrollingRegionGuide.show(for: region, backdrop: backdrop)
        scrollingClickGuard.start(over: region.anchorRect,
                                  scrollTargetPID: scrollTarget?.pid)
        scrollingPreview.show(region: region.anchorRect)
        // Esc and Return leave the session wherever the keyboard focus has
        // wandered: the page below is live while it scrolls, and a click on
        // it hands focus away from the pill.
        scrollingKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            switch event.keyCode {
            case Self.escapeKeyCode:
                DispatchQueue.main.async {
                    self?.scrollingTask?.cancel()
                }
            case 36: // Return finishes, as it always has.
                DispatchQueue.main.async {
                    QuickToolHUD.markScrollingCaptureFinishing()
                    self?.scrollingFinishSignal?.request()
                }
            default:
                break
            }
        }
        QuickToolHUD.showScrollingCapture(
            finishTooltip: strings.done,
            cancelTooltip: strings.cancel,
            region: region.anchorRect,
            avoiding: automatic ? CGPoint(x: region.anchorRect.midX, y: region.anchorRect.midY) : nil,
            onFinish: { finishSignal.request() },
            onCancel: { [weak self] in self?.scrollingTask?.cancel() })
        // #region debug-point B:hud-shown
        InlineScrollWheelDebug.report("ScreenshotService.captureScrolling", hypothesis: "B",
                                      "scrolling HUD shown", data: [
            "nextCapActive": NSApp.isActive,
            "frontmostPID": NSWorkspace.shared.frontmostApplication?.processIdentifier as Any,
            "windowsAtPoint": InlineScrollWheelDebug.windows(
                at: CGPoint(x: region.anchorRect.midX,
                            y: (NSScreen.screens.first?.frame.maxY ?? 0) - region.anchorRect.midY))])
        // #endregion
        // A session re-run from the inline editor leaves NextCap frontmost.
        // Hand the page focus back after the editor closes; the wheel guard
        // above also forwards real wheel events if activation is refused.
        if let scrollTarget,
           let app = NSRunningApplication(processIdentifier: scrollTarget.pid) {
            DispatchQueue.main.async {
                // #region debug-point B:activation-before
                InlineScrollWheelDebug.report("ScreenshotService.captureScrolling", hypothesis: "B",
                                              "before activation", data: [
                    "targetPID": scrollTarget.pid, "nextCapActive": NSApp.isActive,
                    "targetActive": app.isActive,
                    "frontmostPID": NSWorkspace.shared.frontmostApplication?.processIdentifier as Any])
                // #endregion
                NSApp.yieldActivation(to: app)
                // #region debug-point B:activation-yielded
                InlineScrollWheelDebug.report("ScreenshotService.captureScrolling", hypothesis: "B",
                                              "after yield activation", data: [
                    "targetPID": scrollTarget.pid, "nextCapActive": NSApp.isActive,
                    "targetActive": app.isActive,
                    "frontmostPID": NSWorkspace.shared.frontmostApplication?.processIdentifier as Any])
                // #endregion
                app.activate(options: [])
                // #region debug-point B:activation-after
                InlineScrollWheelDebug.report("ScreenshotService.captureScrolling", hypothesis: "B",
                                              "after target activation", data: [
                    "targetPID": scrollTarget.pid, "nextCapActive": NSApp.isActive,
                    "targetActive": app.isActive,
                    "frontmostPID": NSWorkspace.shared.frontmostApplication?.processIdentifier as Any])
                // #endregion
            }
        }
        // Read after the controls are on screen so their window is protected,
        // and once for the whole run: the picture must not change halfway.
        let protectedIDs = protectedWindowIDs
        let captureID = UUID()
        scrollingCaptureID = captureID
        scrollingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await ScreenshotScrollingCapture.capture(
                region: region,
                includePointer: false,
                hideNextCapWindows: hideWindows,
                protectedWindowIDs: protectedIDs,
                finishSignal: finishSignal,
                autoScroll: scroller,
                onProgress: { height in
                    QuickToolHUD.updateScrollingCapture(height: height)
                },
                onPreview: { [weak self] image, newestAtTop in
                    self?.scrollingPreview.update(image: image, newestAtTop: newestAtTop)
                })
            guard self.scrollingCaptureID == captureID else { return }
            self.scrollingCaptureID = nil
            self.scrollingTask = nil
            self.scrollingFinishSignal = nil
            self.scrollingClickGuard.stop()
            if let scrollingKeyMonitor {
                NSEvent.removeMonitor(scrollingKeyMonitor)
                self.scrollingKeyMonitor = nil
            }
            let backdrop = self.scrollingBackdrop
            self.scrollingBackdrop = nil
            // Same hand-off rule as the release itself: the result's mask
            // paints this frozen still, so it must be on screen before the
            // guide leaves, or the masked screen jumps frozen → live again.
            var presented: ScreenshotSelectionController.Capture?
            var notice: (icon: String, message: String)?
            switch result {
            case .success(let capture):
                presented = capture
            case .partial(let capture):
                presented = capture
                notice = ("rectangle.stack", self.strings.scrollingCapturePartialHUD)
            case .limited(let capture):
                presented = capture
                notice = ("rectangle.stack", self.strings.scrollingCaptureTooLongHUD)
            case .cancelled:
                notice = ("xmark", L10n.shared.s.mediaCancelled)
            case .failed:
                notice = ("camera.viewfinder", self.strings.captureFailed)
            }
            if var capture = presented {
                capture.backdropImage = backdrop
                self.route(capture)
            }
            self.scrollingRegionGuide.hide()
            self.scrollingPreview.hide()
            QuickToolHUD.dismissScrollingCapture()
            if let notice {
                QuickToolHUD.show(icon: notice.icon, message: notice.message)
            }
        }
    }

    // MARK: - Routing

    /// Where a direct save landed, and which "%#" number it consumed — so a
    /// later Trash can remove the file and, if applicable, give exactly that
    /// number back.
    private struct SaveOutcome {
        let url: URL
        let consumedNumber: Int?
    }

    /// A finished capture opens the in-place editor; an automatic copy (its
    /// own toggle) has already run by then.
    ///
    /// The clipboard copy happens first and independently, so it also reaches
    /// the captures that open straight in the editor, where no preview button
    /// exists to reach for.
    private func route(_ capture: ScreenshotSelectionController.Capture) {
        beginLatestCapture(capture)
        // The island's companion blinks hard, as a flash, if it is there to see.
        NotchService.shared.reactMascot(.flash, patience: 1)
        if !capture.synthetic { RecentCaptureService.shared.recordScreenshot(capture) }
        let defaults = UserDefaults.standard
        // A demo capture is never the user's to copy.
        if !capture.synthetic, defaults.bool(forKey: DefaultsKey.screenshotCopyToClipboard) {
            autoCopy(capture)
        }
        // The in-place tool strip is the only after-capture surface: the pill
        // waits beside the frozen region, ✓ copies and ✕ throws away, its
        // overflow menu saves, pins and shares. Auto copy (its own toggle)
        // has already reached the clipboard by the time the editor opens.
        autoShelve(capture, saved: nil)
        // A stitched scrolling page has its own aspect ratio, so it opens in
        // a card beside the region instead of being pinned onto the region's
        // pixels, where it would shrink to an unreadable sliver.
        openEditor(with: capture, inline: true, resultCard: capture.isScrolling)
    }

    /// A discarded preview cancels only its capture, including a copy still
    /// being prepared. Other captures keep their place on the shelf.
    private func unshelve(_ capture: UUID?) {
        guard let capture else { return }
        autoShelfTasks.removeValue(forKey: capture)?.cancel()
        if let shelved = autoShelvedItem, shelved.capture == capture {
            ShelfService.shared.removeItem(shelved.item)
            autoShelvedItem = nil
        }
    }

    private func cancelAutoShelf() {
        for task in autoShelfTasks.values { task.cancel() }
        autoShelfTasks.removeAll()
    }

    /// A new capture becomes the latest one, kept untouched for the
    /// last-capture action — the menu offers it whether or not the hotkey is on.
    private func beginLatestCapture(_ capture: ScreenshotSelectionController.Capture) {
        latestCaptureToken = UUID()
        ScreenshotLastCaptureStore.save(capture)
    }

    // MARK: 历史直取动作

    /// 最近捕获列表的就地动作：列表行直接执行拷贝/存储/编辑/贴图/分享，
    /// 不再先弹出预览浮窗（那一次跳转是列表与小窗割裂的根源）。浮窗已随
    /// 就地工具条成为全新截图的唯一出图面而整体退役。

    @discardableResult
    func copyFromHistory(_ capture: ScreenshotSelectionController.Capture) -> Bool {
        copyDirect(capture)
    }

    @discardableResult
    func saveFromHistory(_ capture: ScreenshotSelectionController.Capture) -> Bool {
        saveDirect(capture) != nil
    }

    func editFromHistory(_ capture: ScreenshotSelectionController.Capture) {
        openEditor(with: capture)
    }

    func pinFromHistory(_ capture: ScreenshotSelectionController.Capture) {
        ScreenshotPinController.shared.pin(image: capture.image, scale: capture.scale)
    }

    /// 自测观察点：最近一个编辑器实例。
    var lastEditor: ScreenshotEditorController? { editors.last }

    /// `inline` pins the editor over the captured region with the floating
    /// tool strip — the fresh-capture flow. Re-edits (pins, recent
    /// captures, clipboard and file imports, the edit-last shortcut) open
    /// the full editor window, which has the room those need.
    func openEditor(with capture: ScreenshotSelectionController.Capture,
                    inline: Bool = false,
                    resultCard: Bool = false) {
        WindowActivationPolicy.retain()
        let editor = ScreenshotEditorController(capture: capture)
        editors.append(editor)
        if inline, capture.anchorRect.width > 0, capture.anchorRect.height > 0 {
            if resultCard {
                editor.showResultCard(in: capture.anchorRect)
            } else {
                editor.showInline(in: capture.anchorRect)
            }
        } else {
            editor.show()
        }
    }

    /// Kept internal for the status menu, which offers the same action as the
    /// last-capture hotkey.
    func openLastCapture() {
        guard let capture = ScreenshotLastCaptureStore.load() else {
            QuickToolHUD.show(icon: "camera.viewfinder", message: strings.lastCaptureMissing)
            return
        }
        // Editing the latest capture takes its raw copy off the Shelf, as
        // Edit in its preview does.
        unshelve(latestCaptureToken)
        openEditor(with: capture)
    }

    private enum ImageImportSource: Hashable {
        case clipboard, file
    }
    private var imageImportsInProgress: Set<ImageImportSource> = []

    /// Kept internal for the status menu, which offers the same action as the
    /// clipboard hotkey.
    func openClipboardImage() {
        importImage({ ScreenshotImageImport(pasteboard: .general) }, from: .clipboard) { [weak self] capture in
            self?.openEditor(with: capture)
        }
    }

    /// Opens a picture from the shelf through the same size choice as the clipboard.
    func editImage(at url: URL) {
        importImage({ ScreenshotImageImport(url: url) }, from: .file) { capture in
            NotchService.shared.perform {
                ScreenshotService.shared.openEditor(with: capture)
            }
        }
    }

    private func importImage(_ read: @escaping () -> ScreenshotImageImport?,
                             from source: ImageImportSource,
                             then completion: @escaping (ScreenshotSelectionController.Capture) -> Void) {
        guard AppFeature.screenshot.isAvailable, imageImportsInProgress.insert(source).inserted else { return }
        let imported: (ScreenshotImageImport?) -> Void = { [weak self] input in
            guard let self else { return }
            guard AppFeature.screenshot.isAvailable else {
                self.imageImportsInProgress.remove(source)
                return
            }
            guard let input else {
                self.imageImportsInProgress.remove(source)
                QuickToolHUD.show(icon: "photo", message: self.strings.imageImportFailed)
                return
            }
            if input.requiresSizeChoice {
                let strings = self.strings
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = strings.largeImageTitle
                alert.informativeText = strings.largeImageMessageFormat
                alert.addButton(withTitle: strings.editReducedImage)
                alert.addButton(withTitle: strings.cancel).keyEquivalent = "\u{1b}"
                WindowActivationPolicy.retain()
                NSApp.activate(ignoringOtherApps: true)
                let response = alert.runModal()
                WindowActivationPolicy.release()
                guard response == .alertFirstButtonReturn else {
                    self.imageImportsInProgress.remove(source)
                    return
                }
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let decoded = autoreleasepool { input.decode() }
                DispatchQueue.main.async {
                    self.imageImportsInProgress.remove(source)
                    guard AppFeature.screenshot.isAvailable else { return }
                    guard let decoded else {
                        QuickToolHUD.show(icon: "photo", message: self.strings.imageImportFailed)
                        return
                    }
                    completion(.init(image: decoded.image, scale: decoded.scale, anchorRect: .zero,
                                     sourceFormat: input.sourceFormat))
                }
            }
        }
        if source == .clipboard {
            GeneralPasteboardAccess.shared.async({ autoreleasepool(invoking: read) }, then: imported)
        } else {
            DispatchQueue.global(qos: .userInitiated).async {
                let input = autoreleasepool(invoking: read)
                DispatchQueue.main.async { imported(input) }
            }
        }
    }

    static func imageCapture(from image: NSImage) -> ScreenshotSelectionController.Capture? {
        guard image.size.width > 0, image.size.height > 0
        else { return nil }
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              cgImage.width > 0, cgImage.height > 0,
              cgImage.width <= ScreenshotSupport.scrollingCaptureMaximumPixels / cgImage.height
        else { return nil }
        let pixelSize = CGSize(width: cgImage.width, height: cgImage.height)
        let scale = ScreenshotSupport.clipboardImageScale(pixelSize: pixelSize,
                                                          pointSize: image.size)
        return ScreenshotSelectionController.Capture(image: cgImage,
                                                     scale: scale,
                                                     anchorRect: .zero)
    }

    /// Copying a file in Finder leaves both its URL and a small icon preview on
    /// the pasteboard, so the file on disk wins whenever it is a readable image.
    static func clipboardImage(from pasteboard: NSPasteboard) -> NSImage? {
        if let url = ScreenshotImageImport.fileURL(from: pasteboard),
           let image = NSImage(contentsOf: url),
           image.size.width > 0, image.size.height > 0 {
            return image
        }
        return NSImage(pasteboard: pasteboard)
    }

    func editorDidClose(_ editor: ScreenshotEditorController) {
        guard editors.contains(where: { $0 === editor }) else { return }
        editors.removeAll { $0 === editor }
        WindowActivationPolicy.release()
    }

    /// Automatic copy stays quiet on success: the preview or the editor is
    /// already appearing and says the capture happened, so a HUD on top of it
    /// would only repeat that. A failure still beeps, since nothing else
    /// would reveal an empty clipboard before the paste.
    private func autoCopy(_ capture: ScreenshotSelectionController.Capture) {
        let downscale = UserDefaults.standard.bool(forKey: DefaultsKey.screenshotDownscale)
        let imageOnly = UserDefaults.standard.bool(forKey: DefaultsKey.screenshotCopyImageOnly)
        let folder = imageOnly ? nil : ScreenshotSupport.copiedFilesDirectory()
        guard imageOnly || folder != nil else {
            NSSound.beep()
            return
        }
        let name = ScreenshotSupport.fileName(prefix: strings.fileNamePrefix, date: Date())
        autoCopyTask?.cancel()
        autoCopyGeneration += 1
        let generation = autoCopyGeneration
        let pasteboardChangeCount = NSPasteboard.general.changeCount
        autoCopyTask = Task { @MainActor [weak self] in
            let output = await Task.detached(priority: .userInitiated) {
                guard let export = Self.flatten(capture, downscaleTo1x: downscale) else {
                    return nil as (URL?, ScreenshotEditorController.ClipboardPayload)?
                }
                let payload = ScreenshotEditorController.clipboardPayload(from: export)
                guard let png = payload.png else { return nil }
                if imageOnly { return (nil, payload) }
                guard let folder, let url = try? ScreenshotSupport.copiedFile(
                        data: png, name: name, directory: folder) else { return nil }
                return (url, payload)
            }.value
            guard let output else {
                if !Task.isCancelled { NSSound.beep() }
                return
            }
            guard let self, !Task.isCancelled,
                  generation == self.autoCopyGeneration,
                  pasteboardChangeCount == NSPasteboard.general.changeCount,
                  AppFeature.screenshot.isAvailable
            else {
                if let url = output.0 { try? FileManager.default.removeItem(at: url) }
                return
            }
            guard ScreenshotEditorController.copyFile(output.0, payload: output.1,
                                                       imageOnly: imageOnly)
            else {
                if let url = output.0 { try? FileManager.default.removeItem(at: url) }
                NSSound.beep()
                return
            }
            if let folder, let url = output.0 {
                ScreenshotSupport.pruneCopiedFiles(in: folder, preserving: url)
            }
            self.autoCopyTask = nil
        }
    }

    /// Runs `body` once an automatic copy still being prepared has reached
    /// the clipboard, or at once when none is. A preview's Copy text waits
    /// for it: the capture lands first, as the after-capture setting asks,
    /// and the text then replaces it, while a capture with no text stays.
    func afterAutoCopy(_ body: @escaping () -> Void) {
        guard let pending = autoCopyTask else {
            body()
            return
        }
        Task { @MainActor in
            await pending.value
            body()
        }
    }

    /// The shelf gets a copy of its own, not the file a Save wrote, which can
    /// later be deleted or moved to the Trash outside NextCap. A saved
    /// capture lends its bytes and name, so nothing is encoded twice. Any
    /// other is encoded off the main thread. Each capture owns its task so
    /// taking another capture cannot lose one still being prepared. Quiet on
    /// success like the automatic copy; a shelf that refuses it beeps.
    private func autoShelve(_ capture: ScreenshotSelectionController.Capture, saved: URL?) {
        autoShelvedItem = nil
        guard ScreenshotSupport.addsCapturesToShelf() else { return }
        let token = latestCaptureToken
        let downscale = UserDefaults.standard.bool(forKey: DefaultsKey.screenshotDownscale)
        let name = saved?.lastPathComponent
            ?? ScreenshotSupport.fileName(prefix: strings.fileNamePrefix, date: Date())
        autoShelfTasks[token] = Task { @MainActor [weak self] in
            let work = Task.detached(priority: .userInitiated) { () -> Data? in
                guard !Task.isCancelled else { return nil }
                if let saved { return try? Data(contentsOf: saved) }
                guard let export = Self.flatten(capture, downscaleTo1x: downscale),
                      !Task.isCancelled else { return nil }
                return ScreenshotRenderer.pngData(from: export.image, scale: export.scale)
            }
            let png = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard let self else { return }
            self.autoShelfTasks[token] = nil
            guard !Task.isCancelled, AppFeature.screenshot.isAvailable,
                  ScreenshotSupport.addsCapturesToShelf() else { return }
            guard let png, let item = ShelfService.shared.shelveGeneratedFile(png, named: name) else {
                NSSound.beep()
                return
            }
            if self.latestCaptureToken == token {
                self.autoShelvedItem = (token, item)
            }
        }
    }

    @discardableResult
    private func copyDirect(_ capture: ScreenshotSelectionController.Capture) -> Bool {
        guard let export = flatten(capture) else { return false }
        guard ScreenshotEditorController.copyImage(
            export, fileNamePrefix: strings.fileNamePrefix) else {
            NSSound.beep()
            return false
        }
        QuickToolHUD.show(icon: "camera.viewfinder", message: strings.copiedHUD)
        return true
    }

    private func saveDirect(_ capture: ScreenshotSelectionController.Capture) -> SaveOutcome? {
        guard let export = flatten(capture),
              let data = ScreenshotRenderer.pngData(from: export.image, scale: export.scale)
        else { return nil }
        let (url, consumedNumber) = Self.saveDestination(strings: strings)
        do {
            try data.write(to: url, options: .atomic)
            ScreenshotSupport.markAsScreenCapture(url)
            QuickToolHUD.show(icon: "camera.viewfinder",
                              message: String(format: strings.savedHUDFormat,
                                              url.deletingLastPathComponent().lastPathComponent))
            return SaveOutcome(url: url, consumedNumber: consumedNumber)
        } catch {
            if let consumedNumber {
                Self.rewindNumberSequence(toReuse: consumedNumber)
            }
            NSSound.beep()
            return nil
        }
    }

    /// The copy half is reported honestly: when the pasteboard write fails
    /// the HUD keeps the plain saved message, so the caller leaves the Copy
    /// button available instead of claiming work that never happened.
    private func saveAndCopyDirect(_ capture: ScreenshotSelectionController.Capture)
        -> (outcome: SaveOutcome, copied: Bool)? {
        guard let export = flatten(capture),
              let data = ScreenshotRenderer.pngData(from: export.image, scale: export.scale)
        else { return nil }
        let (url, consumedNumber) = Self.saveDestination(strings: strings)
        do {
            try data.write(to: url, options: .atomic)
            ScreenshotSupport.markAsScreenCapture(url)
        } catch {
            if let consumedNumber {
                Self.rewindNumberSequence(toReuse: consumedNumber)
            }
            NSSound.beep()
            return nil
        }

        let copied = ScreenshotEditorController.copyFile(
            url, payload: ScreenshotEditorController.clipboardPayload(from: export, png: data))
        let format = copied ? strings.savedAndCopiedHUDFormat : strings.savedHUDFormat
        QuickToolHUD.show(icon: "camera.viewfinder",
                          message: String(format: format,
                                          url.deletingLastPathComponent().lastPathComponent))
        return (SaveOutcome(url: url, consumedNumber: consumedNumber), copied)
    }

    /// Direct outputs go through the same pipeline as the editor so the 1x
    /// downscale preference applies everywhere; no backdrop, no rounding and
    /// no watermark, a direct capture is the raw pixels.
    private func flatten(_ capture: ScreenshotSelectionController.Capture)
        -> ScreenshotRenderer.Export? {
        Self.flatten(
            capture,
            downscaleTo1x: UserDefaults.standard.bool(forKey: DefaultsKey.screenshotDownscale))
    }

    private static func flatten(_ capture: ScreenshotSelectionController.Capture,
                                downscaleTo1x: Bool) -> ScreenshotRenderer.Export? {
        ScreenshotRenderer.renderExport(
            baseImage: capture.image,
            annotations: [],
            blurSources: .none,
            scale: capture.scale,
            annotationShadowsEnabled: false,
            watermark: ScreenshotSupport.WatermarkStyle(),
            watermarkImage: nil,
            style: ScreenshotSupport.BackdropStyle(kind: .none, cornerRadius: 0),
            fill: .none,
            downscaleTo1x: downscaleTo1x)
    }

    /// Vends a full-resolution image for dragging into a folder or another app.
    /// The temporary write begins only when the person starts the drag.
    static func dragItemProvider(image: CGImage,
                                 scale: CGFloat,
                                 strings: ScreenshotFeatureStrings,
                                 preferredFormat: MediaImageFormat = .png) -> NSItemProvider? {
        guard let url = temporaryExportFile(image: image, scale: scale, strings: strings,
                                           preferredFormat: preferredFormat) else {
            return nil
        }
        guard let provider = NSItemProvider(contentsOf: url) else {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            return nil
        }
        return provider
    }

    /// A dated image in its own temporary folder, for a drag or the system
    /// share sheet. The receiving side reads the file after the gesture ends,
    /// so the folder stays for an hour before it is removed.
    static func temporaryExportFile(image: CGImage,
                                    scale: CGFloat,
                                    strings: ScreenshotFeatureStrings,
                                    preferredFormat: MediaImageFormat = .png) -> URL? {
        guard let file = ScreenshotImageFile.encode(.init(image: image, scale: scale),
                                                    preferredFormat: preferredFormat) else {
            return nil
        }
        let name = ScreenshotSupport.fileName(prefix: strings.fileNamePrefix, date: Date(),
                                             fileExtension: file.format.fileExtension)
        guard let url = try? ScreenshotSupport.temporaryDragFile(data: file.data, name: name) else {
            return nil
        }
        let folder = url.deletingLastPathComponent()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 60 * 60) {
            try? FileManager.default.removeItem(at: folder)
        }
        return url
    }

    // MARK: - Save location

    /// The configured folder when it still exists, otherwise the Desktop,
    /// with a unique dated file name.
    static func saveDestination(strings: ScreenshotFeatureStrings,
                                fileExtension: String = "png") -> (url: URL, consumedNumber: Int?) {
        let manager = FileManager.default
        var folder: URL?
        let stored = UserDefaults.standard.string(forKey: DefaultsKey.screenshotSaveFolder) ?? ""
        if !stored.isEmpty {
            let expanded = (stored as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            if manager.fileExists(atPath: expanded, isDirectory: &isDirectory),
               isDirectory.boolValue {
                folder = URL(fileURLWithPath: expanded)
            }
        }
        var destination = folder
            ?? manager.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? manager.homeDirectoryForCurrentUser
        let subfolderPattern = UserDefaults.standard.string(forKey: DefaultsKey.screenshotSaveSubfolder) ?? ""
        let subfolder = ScreenshotSupport.expandSaveSubfolder(subfolderPattern, date: Date())
        if !subfolder.isEmpty {
            let dated = destination.appendingPathComponent(subfolder, isDirectory: true)
            // Only descend into the dated subfolder if we can actually create
            // it; otherwise fall back to the base folder rather than losing
            // the screenshot.
            if (try? manager.createDirectory(at: dated, withIntermediateDirectories: true)) != nil {
                destination = dated
            }
        }
        let (name, consumedNumber) = Self.fileName(strings: strings, fileExtension: fileExtension)
        let unique = ScreenshotSupport.uniqueFileName(name) { candidate in
            manager.fileExists(atPath: destination.appendingPathComponent(candidate).path)
        }
        return (destination.appendingPathComponent(unique), consumedNumber)
    }

    /// The default localized "Screenshot yyyy-MM-dd at HH.mm.ss.png" name
    /// when no pattern is set, otherwise the pattern with date tokens and
    /// an optional "%#" number sequence expanded. Advances and persists the
    /// number sequence when the pattern actually uses it.
    private static func fileName(strings: ScreenshotFeatureStrings,
                                  fileExtension: String) -> (name: String, consumedNumber: Int?) {
        let defaults = UserDefaults.standard
        let pattern = (defaults.string(forKey: DefaultsKey.screenshotFileNamePattern) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else {
            return (ScreenshotSupport.fileName(prefix: strings.fileNamePrefix, date: Date(),
                                               fileExtension: fileExtension), nil)
        }

        if ScreenshotSupport.fileNamePatternUsesNumber(pattern) {
            let number = defaults.integer(forKey: DefaultsKey.screenshotFileNumberNext)
            let expanded = ScreenshotSupport.expandFileNamePattern(pattern, date: Date(), number: number)
            defaults.set(number + 1, forKey: DefaultsKey.screenshotFileNumberNext)
            return (expanded + "." + fileExtension, number)
        } else {
            let expanded = ScreenshotSupport.expandFileNamePattern(pattern, date: Date(), number: 0)
            return (expanded + "." + fileExtension, nil)
        }
    }

    /// Gives a consumed "%#" number back after its save failed or was
    /// deleted — but only while nothing else advanced the sequence since,
    /// so a rewind can never undo another capture's number.
    static func rewindNumberSequence(toReuse consumed: Int) {
        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: DefaultsKey.screenshotFileNumberNext) == consumed + 1 else {
            return
        }
        defaults.set(consumed, forKey: DefaultsKey.screenshotFileNumberNext)
    }
}

/// One discardable PNG on disk keeps this shortcut useful across launches
/// without holding a full-resolution screenshot in memory while the app rests.
enum ScreenshotLastCaptureStore {
    private static let writeQueue = DispatchQueue(
        label: "com.nextcap.app.latest-screenshot",
        qos: .utility)
    private static let stateLock = NSLock()
    private static var generation = 0
    private static var pendingCapture: ScreenshotSelectionController.Capture?

    private static var fileURL: URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory,
                                                  in: .userDomainMask).first
        else { return nil }
        return base
            .appendingPathComponent(Bundle.main.storageIdentifier, isDirectory: true)
            .appendingPathComponent("LatestScreenshot.png")
    }

    static func save(_ capture: ScreenshotSelectionController.Capture) {
        guard let fileURL else { return }
        stateLock.lock()
        generation += 1
        let operation = generation
        pendingCapture = capture
        stateLock.unlock()

        writeQueue.async {
            guard let data = ScreenshotRenderer.pngData(
                from: capture.image, scale: capture.scale)
            else {
                finish(operation, fileURL: fileURL, removeFile: true)
                return
            }
            guard isCurrent(operation) else { return }
            do {
                try FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try data.write(to: fileURL, options: .atomic)
                guard isCurrent(operation) else {
                    try? FileManager.default.removeItem(at: fileURL)
                    return
                }
                finish(operation, fileURL: fileURL, removeFile: false)
            } catch {
                finish(operation, fileURL: fileURL, removeFile: true)
            }
        }
    }

    static func load() -> ScreenshotSelectionController.Capture? {
        stateLock.lock()
        let pending = pendingCapture
        stateLock.unlock()
        if let pending { return pending }

        guard let fileURL else { return nil }
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, sourceOptions),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary?,
              let dpi = properties[kCGImagePropertyDPIWidth] as? NSNumber,
              let scale = ScreenshotSupport.captureScale(fromDPI: dpi.doubleValue)
        else { return nil }
        let imageOptions = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, imageOptions) else { return nil }
        return ScreenshotSelectionController.Capture(image: image, scale: scale, anchorRect: .zero)
    }

    static func clear() {
        stateLock.lock()
        generation += 1
        pendingCapture = nil
        stateLock.unlock()
        guard let fileURL else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }

    private static func isCurrent(_ operation: Int) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return generation == operation
    }

    private static func finish(_ operation: Int, fileURL: URL, removeFile: Bool) {
        guard isCurrent(operation) else { return }
        if removeFile {
            try? FileManager.default.removeItem(at: fileURL)
        }
        stateLock.lock()
        if generation == operation {
            pendingCapture = nil
        }
        stateLock.unlock()
    }
}
