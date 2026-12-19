// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import AVFoundation
import Carbon.HIToolbox
import ImageIO
import SwiftUI

/// A bounded, on-demand list of captures. Screenshots live in this cache so
/// copy-only captures can return after their preview closes. Recordings keep
/// only their file path and a small thumbnail, never a second video copy.
final class RecentCaptureService: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = RecentCaptureService()

    @Published private(set) var entries: [RecentCaptureEntry] = []
    /// 列表当前选中的条目（单击或 ↑↓ 移动）：底部动作条和键盘动作（⏎ 拷贝、
    /// ⌫ 删除）都作用在它上面。选择模型属于服务，键监视器在面板为 key 时
    /// 直接驱动它，不依赖 SwiftUI 焦点。
    @Published var selectedID: UUID?
    /// 大图预览正在看的那一条（nil = 网格视图）。放服务层是为了让键盘
    /// 监视器知道当前在哪一层：预览里 Esc 只退预览、⏎ 拷贝这一张。
    @Published var previewingID: UUID? {
        didSet { previewOpenedAt = previewingID == nil ? nil : Date() }
    }
    /// 预览是哪一刻铺开的。双击的判定要靠它：网格上的第一下立刻开预览，
    /// 第二下被预览接住，只有"紧跟着上次打开"的连击才算双击。
    private var previewOpenedAt: Date?
    /// +1 when the preview steps forward, -1 backward, 0 when it opens fresh.
    /// The preview reads this to slide the new picture in from that side.
    @Published var previewStepDirection = 0
    @Published private(set) var shortcutRegistrationFailed = false

    private let manager = FileManager.default
    private let hotkey = QuickToolHotkey(id: 21)
    private let queue = DispatchQueue(label: "com.nextcap.app.recent-captures",
                                      qos: .utility)
    private let generationLock = NSLock()
    private let thumbnailCache = NSCache<NSString, NSImage>()
    private let fileSizeCache = NSCache<NSUUID, NSNumber>()
    /// 正在后台重建大图的条目，避免同一张被重复排进队列。只在主线程读写。
    private var thumbnailsBeingUpgraded: Set<UUID> = []
    private lazy var store = RecentCaptureStore(directoryURL: root)
    private var clearGeneration = 0
    private var panel: NSPanel?
    private var panelKeyMonitor: Any?
    private var panelLocalClickMonitor: Any?
    private var panelGlobalClickMonitor: Any?
    private var panelActivationObserver: NSObjectProtocol?

    private override init() {
        super.init()
        thumbnailCache.countLimit = ScreenshotSupport.recentCaptureLimit
        hotkey.onPress = { [weak self] in self?.showHistoryWindow() }
        reload()
    }

    func syncWithPreferences() {
        let available = AppFeature.screenshot.isAvailable || AppFeature.screenRecorder.isAvailable
        let enabled = available
            && UserDefaults.standard.bool(forKey: DefaultsKey.recentCapturesShortcutEnabled)
        let shortcut = GlobalShortcut.saved(for: DefaultsKey.recentCapturesShortcut,
                                            fallback: .recentCapturesDefault)
        shortcutRegistrationFailed = !hotkey.sync(enabled: enabled, shortcut: shortcut,
                                                  storageKey: DefaultsKey.recentCapturesShortcut)
        if !available { hideHistoryWindow() }
    }

    func suspend() {
        hotkey.unregister()
        hideHistoryWindow()
    }

    // MARK: - History palette

    func showHistoryWindow() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.showHistoryWindow() }
            return
        }
        guard AppFeature.screenshot.isAvailable || AppFeature.screenRecorder.isAvailable else {
            return
        }
        let anchor = NSApp.keyWindow?.isVisible == true ? NSApp.keyWindow : nil
        let panel = ensurePanel()
        reload()
        position(panel, over: anchor)
        installPanelMonitors(for: panel)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        // 激活本应用再 key：非激活应用的窗口收不到键盘事件，↑↓/⏎/⌫ 和 Esc
        // 全都到不了面板的 key 监视器（表现为"键盘完全没反应"）。菜单栏应用
        // 保持 accessory 也能激活，不需要为此变成带 Dock 图标的 regular。
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    func hideHistoryWindow() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.hideHistoryWindow() }
            return
        }
        removePanelMonitors()
        // 下次打开从网格开始，不留着上次的大图。
        previewingID = nil
        // Ordering out alone keeps the confirmation attached for the next opening.
        if let panel, let sheet = panel.attachedSheet { panel.endSheet(sheet) }
        panel?.orderOut(nil)
    }

    private final class KeyableHistoryPanel: OverlayPanel {
        override var canBecomeKey: Bool { true }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        // 标准窗口 chrome（标题栏 + 红绿灯 + 系统圆角投影），与完整编辑器窗口
        // 同一套结构：fullSizeContentView + 透明标题栏，标题文字留在内容首行，
        // 关闭交给红绿灯 / Esc / 点击外部（原有监视器不变）。此前 borderless +
        // clear 底 + 无投影，内容直接漂在桌面上，读不出"这是个窗口"。
        let panel = KeyableHistoryPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 500),
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.title = FeatureStrings.recentCaptures(L10n.shared.language).title
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        // The palette is summoned from other apps. A panel that hides on deactivate
        // stays off screen until this app activates, so it would appear late.
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.level = .floating
        // The panel follows the app's appearance choice like every other
        // window; a forced light appearance here ignored Settings → App.
        // Its surfaces read `.windowBackgroundColor` / `.primary`, so both
        // light and dark stay legible without a second palette.
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.backgroundColor = .windowBackgroundColor
        panel.isOpaque = true
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingController(rootView: RecentCapturesWindowView())
        // The view declares its own 700×660; letting the hosting controller
        // derive a fitting size added the title bar on top of it and left that
        // height as a bare window-background strip under the actions.
        host.sizingOptions = []
        panel.contentViewController = host
        panel.setContentSize(NSSize(width: 700, height: 660))
        panel.delegate = self
        self.panel = panel
        return panel
    }

    /// 红绿灯关闭面板：监视器随窗口一起撤，下次打开重新装（showHistoryWindow）。
    func windowWillClose(_ notification: Notification) {
        removePanelMonitors()
    }

    private func position(_ panel: NSPanel, over anchor: NSWindow?) {
        panel.contentViewController?.view.layoutSubtreeIfNeeded()
        let size = panel.frame.size
        let screen = anchor?.screen?.visibleFrame ?? NSScreen.pointerVisibleFrame
        let center = anchor.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
            ?? CGPoint(x: screen.midX, y: screen.midY)
        let x = min(max(center.x - size.width / 2, screen.minX + 16),
                    screen.maxX - size.width - 16)
        let y = min(max(center.y - size.height / 2, screen.minY + 16),
                    screen.maxY - size.height - 16)
        panel.setFrame(NSRect(origin: CGPoint(x: x, y: y), size: size),
                       display: true,
                       animate: false)
    }

    private func refreshPanelLayout() {
        guard let panel, panel.isVisible else { return }
        panel.contentViewController?.view.layoutSubtreeIfNeeded()
        let size = panel.frame.size
        let screen = panel.screen?.visibleFrame ?? NSScreen.pointerVisibleFrame
        var frame = panel.frame
        frame.origin.y = min(max(frame.maxY - size.height, screen.minY + 16),
                             screen.maxY - size.height - 16)
        frame.origin.x = min(max(frame.origin.x, screen.minX + 16),
                             screen.maxX - size.width - 16)
        frame.size = size
        panel.setFrame(frame, display: true, animate: false)
    }

    private func installPanelMonitors(for panel: NSPanel) {
        removePanelMonitors()
        panelKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak self, weak panel] event in
            guard event.window === panel else { return event }
            if Int(event.keyCode) == kVK_Escape {
                // 预览层先退：Esc 在预览里只关大图，不该把整个面板也收掉。
                if let self, self.previewingID != nil {
                    self.previewingID = nil
                } else {
                    self?.hideHistoryWindow()
                }
                return nil
            }
            return self?.handleHistoryKey(event) ?? event
        }
        panelLocalClickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak panel] event in
                // The Clear history confirmation is a sheet, a window of its own
                // attached to the palette. Hiding on a click there closed the
                // palette before the button could act (issue #3380).
                if event.window !== panel, event.window?.sheetParent !== panel {
                    self?.hideHistoryWindow()
                    return event
                }
                // 双击网格里的截图 = 直接进编辑器。第一下已经把预览铺满整窗，
                // 第二下只能落在预览上，瓦片再也收不到它；这里按系统给的
                // clickCount 把这一下还原成双击。只在"刚打开预览"的连击里
                // 生效，之后在预览里的双击仍按单击处理（点空白退网格）。
                if let self, event.type == .leftMouseDown,
                   Self.doubleClickContinuesPreview(clickCount: event.clickCount,
                                                    openedAt: self.previewOpenedAt,
                                                    now: Date()),
                   let entry = self.previewingEntry, entry.kind == .screenshot {
                    self.previewingID = nil
                    self.editScreenshot(entry)
                    return nil
                }
                return event
            }
        panelGlobalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.hideHistoryWindow()
            }
        panelActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication,
                      app.bundleIdentifier != Bundle.main.bundleIdentifier,
                      app.bundleIdentifier != AssistiveKeyboard.bundleID
                else { return }
                self?.hideHistoryWindow()
            }
    }

    /// 面板内的键盘导航。网格层：方向键在 3 列里移动焦点、⏎ 打开大图、
    /// ⌫ 删除；预览层：⏎ 拷贝、⌫ 删除并退出、Esc 退回网格（见调用处）。
    /// 只认无修饰键的裸键，⌘/⌥/⌃ 组合一律放行。
    /// 注意 `.function` 不能算修饰键：方向键与 ⌫ 本身就带这个标志
    /// （系统把它们归为功能键），把它排除在外会让 ↑↓ 永远收不到。
    private func handleHistoryKey(_ event: NSEvent) -> NSEvent? {
        guard panel?.isVisible == true,
              event.modifierFlags.intersection([.command, .option, .control]).isEmpty
        else { return event }
        let entries = entries
        let key = Int(event.keyCode)
        let isPreviewing = previewingID != nil

        switch key {
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            guard !entries.isEmpty else { return event }
            // 预览里左右 = 上一张/下一张（按时间顺序），看得清再决定要不要；
            // 上下留给大图滚动。
            if isPreviewing {
                guard key == kVK_LeftArrow || key == kVK_RightArrow else { return event }
                stepPreview(by: key == kVK_LeftArrow ? -1 : 1)
                return nil
            }
            // 瀑布流里"上/下"按列走、不按数组下标：每列高度各不相同，按
            // 下标移动会跳到视觉上不相邻的格子（列优先填充，下标是隔列的）。
            let columns = gridColumns()
            var column = 0
            var row = 0
            if let id = selectedID,
               let found = columns.enumerated().first(where: { _, list in
                   list.contains { $0.id == id }
               }),
               let indexInColumn = found.element.firstIndex(where: { $0.id == id }) {
                column = found.offset
                row = indexInColumn
            }
            switch key {
            case kVK_UpArrow:
                guard row > 0 else { return nil }
                selectedID = columns[column][row - 1].id
            case kVK_DownArrow:
                guard row + 1 < columns[column].count else { return nil }
                selectedID = columns[column][row + 1].id
            case kVK_LeftArrow:
                guard column > 0 else { return nil }
                let target = columns[column - 1]
                selectedID = target[min(row, target.count - 1)].id
            default:
                guard column + 1 < columns.count else { return nil }
                let target = columns[column + 1]
                selectedID = target[min(row, target.count - 1)].id
            }
            return nil

        case kVK_Return, 0x4C /* kVK_ANSIKeypadEnter */:
            guard let entry = selectedEntry else { return event }
            if isPreviewing {
                if entry.kind == .screenshot { copyScreenshot(entry) }
                else { openRecording(entry) }
            } else {
                previewingID = entry.id
            }
            return nil

        case kVK_Delete:
            guard let entry = selectedEntry else { return event }
            previewingID = nil
            removeFixingSelection(entry)
            return nil

        case kVK_Space:
            // 空格在网格里也打开大图，和 Finder/照片的习惯一致。
            guard !isPreviewing, let entry = selectedEntry else { return event }
            previewingID = entry.id
            return nil

        default:
            return event
        }
    }

    /// 网格列数：键盘左右移动按这个宽度算一行。视图与这里共用同一常量。
    static let historyColumnCount = 3

    /// 预览里翻到上一张/下一张（按时间顺序，与网格的视觉位置无关——预览
    /// 是"逐张确认"的地方，时间先后才是可预期的次序）。到头就停住。
    func stepPreview(by offset: Int) {
        guard let id = previewingID,
              let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let next = min(max(index + offset, 0), entries.count - 1)
        guard next != index else { return }
        previewStepDirection = offset > 0 ? 1 : -1
        previewingID = entries[next].id
        selectedID = entries[next].id
    }

    /// 视图与键盘共用同一份列分配：按最短列优先把条目分进各列。两边各算
    /// 一次也必须同源，否则方向键会与眼睛看到的相邻格对不上。
    func gridColumns() -> [[RecentCaptureEntry]] {
        let count = Self.historyColumnCount
        var heights = [CGFloat](repeating: 0, count: count)
        var result = [[RecentCaptureEntry]](repeating: [], count: count)
        for entry in entries {
            var shortest = 0
            for index in 1..<count where heights[index] < heights[shortest] { shortest = index }
            result[shortest].append(entry)
            heights[shortest] += Self.estimatedTileRatio(entry) + 0.06
        }
        return result
    }

    /// 瓦片高度 / 列宽 的比例（只看图，文字行对所有条目一样高）。长截图
    /// 封顶 1.35，与视图里 `tileImageMaxHeight` 保持一致。
    static func estimatedTileRatio(_ entry: RecentCaptureEntry) -> CGFloat {
        guard let width = entry.anchorWidth, let height = entry.anchorHeight,
              width > 0, height > 0 else { return 0.625 }
        return min(max(CGFloat(height / width), 0.3), 1.35)
    }

    private var selectedEntry: RecentCaptureEntry? {
        entries.first { $0.id == selectedID }
    }

    private var previewingEntry: RecentCaptureEntry? {
        entries.first { $0.id == previewingID }
    }

    /// 这一下算不算"上一张开预览的那次双击的第二下"。
    /// 判据只有两条：系统说这是第二下（clickCount ≥ 2），且预览刚铺开不到
    /// 一个双击间隔。用系统给的间隔而不是自定阈值，与用户在系统设置里调的
    /// 双击速度保持一致；超出这个窗口就不再升级，免得过一会儿在预览里随手
    /// 双击也会跳进编辑器。
    static func doubleClickContinuesPreview(clickCount: Int,
                                            openedAt: Date?,
                                            now: Date) -> Bool {
        guard clickCount >= 2, let openedAt else { return false }
        return now.timeIntervalSince(openedAt) <= NSEvent.doubleClickInterval
    }

    /// 删除选中条目后把选中交给相邻行（末行则交给新末行），列表不会悬空。
    func removeFixingSelection(_ entry: RecentCaptureEntry) {
        let index = entries.firstIndex { $0.id == entry.id }
        remove(entry)
        let remaining = entries.filter { $0.id != entry.id }
        if let index, !remaining.isEmpty {
            selectedID = remaining[min(index, remaining.count - 1)].id
        } else {
            selectedID = remaining.first?.id
        }
    }

    private func removePanelMonitors() {
        if let panelKeyMonitor { NSEvent.removeMonitor(panelKeyMonitor) }
        if let panelLocalClickMonitor { NSEvent.removeMonitor(panelLocalClickMonitor) }
        if let panelGlobalClickMonitor { NSEvent.removeMonitor(panelGlobalClickMonitor) }
        if let panelActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(panelActivationObserver)
        }
        panelKeyMonitor = nil
        panelLocalClickMonitor = nil
        panelGlobalClickMonitor = nil
        panelActivationObserver = nil
    }

    private var root: URL? {
        guard let base = manager.urls(for: .cachesDirectory, in: .userDomainMask).first
        else { return nil }
        return base
            .appendingPathComponent(Bundle.main.storageIdentifier, isDirectory: true)
            .appendingPathComponent("RecentCaptures", isDirectory: true)
    }

    func reload() {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.store.loadIfNeeded() else { return }
            self.pruneMissingEntries()
            self.store.persist()
            self.publish()
        }
    }

    func recordScreenshot(_ capture: ScreenshotSelectionController.Capture) {
        let id = UUID()
        let screenshotName = "\(id.uuidString).png"
        let thumbnailName = "\(id.uuidString)-thumbnail.png"
        let entry = RecentCaptureEntry(
            id: id,
            kind: .screenshot,
            createdAt: Date(),
            screenshotName: screenshotName,
            recordingPath: nil,
            thumbnailName: thumbnailName,
            scale: Double(capture.scale),
            anchorX: Double(capture.anchorRect.origin.x),
            anchorY: Double(capture.anchorRect.origin.y),
            anchorWidth: Double(capture.anchorRect.width),
            anchorHeight: Double(capture.anchorRect.height))
        let image = capture.image
        let scale = capture.scale

        queue.async { [weak self] in
            guard let self, let root = self.root else { return }
            guard self.store.loadIfNeeded() else { return }
            do {
                guard let full = ScreenshotRenderer.pngData(from: image, scale: scale),
                      let smallImage = Self.thumbnail(from: image),
                      let small = ScreenshotRenderer.pngData(from: smallImage, scale: 1)
                else { return }
                try RecentCaptureStore.write(full, to: root.appendingPathComponent(screenshotName))
                do {
                    try RecentCaptureStore.write(small, to: root.appendingPathComponent(thumbnailName))
                } catch {
                    try? self.manager.removeItem(at: root.appendingPathComponent(screenshotName))
                    try? self.manager.removeItem(at: root.appendingPathComponent(thumbnailName))
                    throw error
                }
                self.prepend(entry)
            } catch {
                return
            }
        }
    }

    func recordRecording(at url: URL) {
        guard RecentCaptureStore.isRegularFile(url) else { return }
        let id = UUID()
        let thumbnailName = "\(id.uuidString)-thumbnail.png"
        let createdAt = Date()
        let generation = currentClearGeneration()

        Task { @MainActor [weak self] in
            let thumbnail = await Self.recordingThumbnail(at: url)
            self?.storeRecording(at: url, id: id, createdAt: createdAt,
                                 thumbnailName: thumbnailName, thumbnail: thumbnail,
                                 generation: generation)
        }
    }

    private func storeRecording(at url: URL,
                                id: UUID,
                                createdAt: Date,
                                thumbnailName: String,
                                thumbnail: CGImage?,
                                generation: Int) {
        queue.async { [weak self] in
            guard let self, self.currentClearGeneration() == generation,
                  let root = self.root, RecentCaptureStore.isRegularFile(url) else { return }
            guard self.store.loadIfNeeded() else { return }
            var storedThumbnail: String?
            if let thumbnail,
               let data = ScreenshotRenderer.pngData(from: thumbnail, scale: 1),
               (try? RecentCaptureStore.write(data, to: root.appendingPathComponent(thumbnailName))) != nil {
                storedThumbnail = thumbnailName
            }
            guard self.currentClearGeneration() == generation else {
                if let storedThumbnail {
                    try? self.manager.removeItem(
                        at: root.appendingPathComponent(storedThumbnail))
                }
                return
            }
            let entry = RecentCaptureEntry(
                id: id,
                kind: .recording,
                createdAt: createdAt,
                screenshotName: nil,
                recordingPath: url.standardizedFileURL.path,
                thumbnailName: storedThumbnail,
                scale: nil,
                anchorX: nil,
                anchorY: nil,
                anchorWidth: nil,
                anchorHeight: nil)
            self.prepend(entry)
        }
    }

    func remove(_ entry: RecentCaptureEntry) {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.store.loadIfNeeded() else { return }
            guard self.store.entries.contains(where: { $0.id == entry.id }) else { return }
            self.store.entries.removeAll { $0.id == entry.id }
            self.store.persist()
            self.publish()
        }
    }

    func clear() {
        selectedID = nil
        generationLock.lock()
        clearGeneration &+= 1
        generationLock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            guard self.store.loadIfNeeded() else { return }
            self.store.entries.removeAll()
            self.store.persist()
            self.thumbnailCache.removeAllObjects()
            self.publish()
        }
    }

    func thumbnail(for entry: RecentCaptureEntry) -> NSImage? {
        guard let name = entry.thumbnailName, Self.isSafeName(name), let root else { return nil }
        let key = name as NSString
        if let cached = thumbnailCache.object(forKey: key) { return cached }
        guard let image = NSImage(contentsOf: root.appendingPathComponent(name)) else { return nil }
        thumbnailCache.setObject(image, forKey: key)
        upgradeLegacyThumbnailIfNeeded(entry, name: name, image: image, root: root)
        return image
    }

    /// 列表把缩略图放大到 256pt 宽之后，老档位（最长边 360px）在 Retina 上
    /// 会被放大而发软。这里按原图静默重建一次并覆盖缓存文件——旧条目第一
    /// 次出现在列表里就自动变清晰，不需要用户重新截一遍。
    ///
    /// 解码 + 缩放 + PNG 编码全部在后台队列：这段如果留在主线程，滚动时
    /// 每冒出一张旧图就卡一下（一屏三张大图，几十毫秒一次）。
    private func upgradeLegacyThumbnailIfNeeded(_ entry: RecentCaptureEntry,
                                                name: String,
                                                image: NSImage,
                                                root: URL) {
        guard entry.kind == .screenshot,
              let rep = image.representations.first,
              max(rep.pixelsWide, rep.pixelsHigh) < 512,
              let fullName = entry.screenshotName, Self.isSafeName(fullName),
              !thumbnailsBeingUpgraded.contains(entry.id)
        else { return }
        let entryID = entry.id
        let thumbnailURL = root.appendingPathComponent(name)
        let fullURL = root.appendingPathComponent(fullName)
        thumbnailsBeingUpgraded.insert(entryID)
        queue.async { [weak self] in
            guard let self else { return }
            defer {
                DispatchQueue.main.async { self.thumbnailsBeingUpgraded.remove(entryID) }
            }
            guard let source = CGImageSourceCreateWithURL(
                    fullURL as CFURL,
                    [kCGImageSourceShouldCache: false] as CFDictionary),
                  let cg = CGImageSourceCreateImageAtIndex(
                    source, 0,
                    [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
                  let refreshed = Self.thumbnail(from: cg),
                  let data = ScreenshotRenderer.pngData(from: refreshed, scale: 1)
            else { return }
            // 重建期间条目可能被清掉：写之前再确认一次它还在历史里。
            guard self.store.entries.contains(where: { $0.id == entryID }) else { return }
            try? RecentCaptureStore.write(data, to: thumbnailURL)
            DispatchQueue.main.async {
                self.thumbnailCache.removeObject(forKey: name as NSString)
                if let reloaded = NSImage(contentsOf: thumbnailURL) {
                    self.thumbnailCache.setObject(reloaded, forKey: name as NSString)
                }
                self.objectWillChange.send()
            }
        }
    }

    /// 大图预览专用：直接读缓存里的原始 PNG。缩略图（最长边 640）放大
    /// 到面板宽度会糊，预览就是为了看清内容，必须给原图。
    nonisolated func fullImage(for entry: RecentCaptureEntry) -> NSImage? {
        guard let url = fileURL(for: entry),
              RecentCaptureStore.isRegularFile(url) else { return nil }
        return NSImage(contentsOf: url)
    }

    /// 载入一张历史截图后在其上执行动作。文件已丢失的条目就地清出历史
    /// （原来的 open→restorePreview 流程把它当副作用处理，行为一致）。
    private func withLoadedScreenshot(_ entry: RecentCaptureEntry,
                                      _ perform: @escaping (ScreenshotSelectionController.Capture) -> Void) {
        queue.async { [weak self] in
            guard let self, let capture = self.loadScreenshot(entry) else {
                DispatchQueue.main.async { [weak self] in
                    self?.remove(entry)
                    NSSound.beep()
                }
                return
            }
            DispatchQueue.main.async { perform(capture) }
        }
    }

    // MARK: 列表就地动作（不再跳转预览浮窗）

    func copyScreenshot(_ entry: RecentCaptureEntry) {
        withLoadedScreenshot(entry) {
            ScreenshotService.shared.copyFromHistory($0)
        }
    }

    func saveScreenshot(_ entry: RecentCaptureEntry) {
        withLoadedScreenshot(entry) {
            ScreenshotService.shared.saveFromHistory($0)
        }
    }

    func editScreenshot(_ entry: RecentCaptureEntry) {
        // 编辑器是完整窗口，浮着的历史面板先收起，别压在编辑器上。
        hideHistoryWindow()
        withLoadedScreenshot(entry) {
            ScreenshotService.shared.editFromHistory($0)
        }
    }

    func pinScreenshot(_ entry: RecentCaptureEntry) {
        hideHistoryWindow()
        withLoadedScreenshot(entry) {
            ScreenshotService.shared.pinFromHistory($0)
        }
    }

    func revealInFinder(_ entry: RecentCaptureEntry) {
        guard let url = fileURL(for: entry), RecentCaptureStore.isRegularFile(url) else {
            remove(entry)
            NSSound.beep()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openRecording(_ entry: RecentCaptureEntry) {
        guard let url = entry.recordingURL, RecentCaptureStore.isRegularFile(url) else {
            remove(entry)
            NSSound.beep()
            return
        }
        appDelegate()?.closePopover()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            NSWorkspace.shared.open(url)
        }
    }

    /// 行内动作要用的文件：截图缓存文件或录屏原文件。
    func fileURL(for entry: RecentCaptureEntry) -> URL? {
        switch entry.kind {
        case .screenshot:
            guard let name = entry.screenshotName, Self.isSafeName(name) else { return nil }
            return root?.appendingPathComponent(name)
        case .recording:
            return entry.recordingURL
        }
    }

    /// 条目的磁盘字节数，行内显示"大小"用。stat 很轻，走缓存避免重复。
    func fileSize(for entry: RecentCaptureEntry) -> Int? {
        if let cached = fileSizeCache.object(forKey: entry.id as NSUUID) as NSNumber? {
            return cached.intValue
        }
        guard let url = fileURL(for: entry),
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int
        else { return nil }
        fileSizeCache.setObject(NSNumber(value: size), forKey: entry.id as NSUUID)
        return size
    }

    private func loadScreenshot(_ entry: RecentCaptureEntry)
        -> ScreenshotSelectionController.Capture? {
        guard entry.kind == .screenshot,
              let name = entry.screenshotName,
              Self.isSafeName(name),
              let root,
              let scale = entry.scale,
              scale.isFinite, scale > 0,
              let source = CGImageSourceCreateWithURL(
                root.appendingPathComponent(name) as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateImageAtIndex(
                source, 0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        let anchor = CGRect(
            x: entry.anchorX ?? 0,
            y: entry.anchorY ?? 0,
            width: entry.anchorWidth ?? 0,
            height: entry.anchorHeight ?? 0)
        return ScreenshotSelectionController.Capture(
            image: image, scale: CGFloat(scale), anchorRect: anchor)
    }

    private func pruneMissingEntries() {
        var kept: [RecentCaptureEntry] = []
        for entry in store.entries where entryExists(entry) {
            kept.append(entry)
        }
        let keepIDs = cappedIDs(for: kept)
        store.entries = kept.filter { keepIDs.contains($0.id) }
    }

    private func prepend(_ entry: RecentCaptureEntry) {
        if let path = entry.recordingPath,
           let previous = store.entries.first(where: { $0.recordingPath == path }) {
            store.entries.removeAll { $0.id == previous.id }
        }
        store.entries.append(entry)
        store.entries.sort { $0.createdAt > $1.createdAt }
        let keepIDs = cappedIDs(for: store.entries)
        store.entries.removeAll { !keepIDs.contains($0.id) }
        store.persist()
        publish()
    }

    private func entryExists(_ entry: RecentCaptureEntry) -> Bool {
        switch entry.kind {
        case .screenshot:
            guard let name = entry.screenshotName, Self.isSafeName(name), let root else { return false }
            return RecentCaptureStore.isRegularFile(root.appendingPathComponent(name))
        case .recording:
            guard let url = entry.recordingURL else { return false }
            return RecentCaptureStore.isRegularFile(url)
        }
    }

    private func cappedIDs(for entries: [RecentCaptureEntry]) -> Set<UUID> {
        var screenshotBytes: [UUID: Int64] = [:]
        if let root {
            for entry in entries where entry.kind == .screenshot {
                guard let name = entry.screenshotName, Self.isSafeName(name),
                      let size = try? root.appendingPathComponent(name).resourceValues(
                        forKeys: [.fileSizeKey]).fileSize
                else { continue }
                screenshotBytes[entry.id] = Int64(size)
            }
        }
        return Set(ScreenshotSupport.cappedRecentCaptureIDs(
            entries.map(\.id), screenshotBytes: screenshotBytes))
    }

    private func publish() {
        let value = store.entries
        DispatchQueue.main.async { [weak self] in
            self?.entries = value
            DispatchQueue.main.async { [weak self] in self?.refreshPanelLayout() }
        }
    }

    private func currentClearGeneration() -> Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        return clearGeneration
    }

    private static func isSafeName(_ name: String) -> Bool {
        !name.isEmpty && name == URL(fileURLWithPath: name).lastPathComponent
    }

    private static func thumbnail(from image: CGImage) -> CGImage? {
        // 最长边 640：列表里的缩略图是 256pt 宽，Retina（@2x）需要 512px
        // 才不被放大而发软。360px 是老的小图档位，只够 96pt 的旧列表用。
        let maximum = CGFloat(640)
        let longest = CGFloat(max(image.width, image.height))
        let factor = min(1, maximum / max(1, longest))
        let width = max(1, Int((CGFloat(image.width) * factor).rounded()))
        let height = max(1, Int((CGFloat(image.height) * factor).rounded()))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func recordingThumbnail(at url: URL) async -> CGImage? {
        if url.pathExtension.lowercased() == "gif" {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 360,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 360, height: 360)
        return try? await generator.image(at: .zero).image
    }
}
