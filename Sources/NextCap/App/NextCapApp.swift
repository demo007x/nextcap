// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Standalone menu bar shell for the screenshot feature extracted from
// vorssaint-utils.

import SwiftUI

@main
struct NextCapApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        let general = L10n.shared.s
        MenuBarExtra {
            StatusMenuContent()
        } label: {
            StatusItemIcon()
        }

        Window(general.panelSettings, id: "settings") {
            ScreenCaptureSettingsWindow()
                .environmentObject(L10n.shared)
                // Window creation lands a runloop turn or two after the menu
                // action ran; activating here too keeps the window in front
                // even when the scene already existed and was just raised.
                .onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
        // The Mac's own Settings has no title text: the split runs to the very
        // top of the window, so the toolbar strip never draws a full-width bar
        // across the two columns.
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}

/// 独立观察更新状态：MenuBarExtra 的 label 不会因为 App 结构体重新求值而换图，
/// 只有它自己观察的对象变化才会重画。
private struct StatusItemIcon: View {
    @ObservedObject private var updates = UpdateService.shared

    var body: some View {
        Image(systemName: updates.phase.release == nil ? "square.on.square" : "arrow.down.circle")
    }
}

/// 菜单项同样自成一个观察者：检查结束时「发现新版本」条目必须立刻出现，而
/// MenuBarExtra 的内容只在它自己观察的对象变化时重建。
private struct StatusMenuContent: View {
    @Environment(\.openWindow) private var openWindow
    // The menu is rebuilt when the language changes, so language picks in
    // Settings apply without relaunching.
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var updates = UpdateService.shared
    @AppStorage(DefaultsKey.screenshotShortcut)
    private var captureShortcutRaw = GlobalShortcut.screenshotDefault.storageValue
    @AppStorage(DefaultsKey.screenshotShortcutEnabled)
    private var captureShortcutEnabled = false
    @AppStorage(DefaultsKey.screenshotRepeatRegionShortcut)
    private var repeatRegionShortcutRaw = GlobalShortcut.screenshotRepeatRegionDefault.storageValue
    @AppStorage(DefaultsKey.screenshotRepeatRegionShortcutEnabled)
    private var repeatRegionShortcutEnabled = false
    @AppStorage(DefaultsKey.screenshotScrollingShortcut)
    private var scrollingShortcutRaw = GlobalShortcut.screenshotScrollingDefault.storageValue
    @AppStorage(DefaultsKey.screenshotScrollingShortcutEnabled)
    private var scrollingShortcutEnabled = false
    @AppStorage(DefaultsKey.recorderShortcut)
    private var recorderShortcutRaw = GlobalShortcut.screenRecorderDefault.storageValue
    @AppStorage(DefaultsKey.recorderShortcutEnabled)
    private var recorderShortcutEnabled = false
    @AppStorage(DefaultsKey.recentCapturesShortcut)
    private var recentCapturesShortcutRaw = GlobalShortcut.recentCapturesDefault.storageValue
    @AppStorage(DefaultsKey.recentCapturesShortcutEnabled)
    private var recentCapturesShortcutEnabled = false
    @AppStorage(DefaultsKey.screenshotFullScreenShortcut)
    private var fullScreenShortcutRaw = GlobalShortcut.screenshotFullScreenDefault.storageValue
    @AppStorage(DefaultsKey.screenshotFullScreenShortcutEnabled)
    private var fullScreenShortcutEnabled = false
    @AppStorage(DefaultsKey.screenshotLastCaptureShortcut)
    private var lastCaptureShortcutRaw = GlobalShortcut.screenshotLastCaptureDefault.storageValue
    @AppStorage(DefaultsKey.screenshotLastCaptureShortcutEnabled)
    private var lastCaptureShortcutEnabled = false
    @AppStorage(DefaultsKey.screenshotClipboardShortcut)
    private var clipboardShortcutRaw = GlobalShortcut.screenshotClipboardDefault.storageValue
    @AppStorage(DefaultsKey.screenshotClipboardShortcutEnabled)
    private var clipboardShortcutEnabled = false
    @AppStorage(DefaultsKey.screenshotLocalImageShortcut)
    private var localImageShortcutRaw = GlobalShortcut.screenshotLocalImageDefault.storageValue
    @AppStorage(DefaultsKey.screenshotLocalImageShortcutEnabled)
    private var localImageShortcutEnabled = false

    var body: some View {
        let general = l10n.s
        let strings = FeatureStrings.screenshot(l10n.language)
        let recorder = FeatureStrings.recorder(l10n.language)
        let recent = FeatureStrings.recentCaptures(l10n.language)

        Button(strings.captureButton) {
            ScreenCaptureService.shared.capture(initial: .screenshot)
        }
        .menuShortcut(raw: captureShortcutRaw,
                      enabled: captureShortcutEnabled,
                      fallback: .screenshotDefault)

        // 有上次选区时按该区域直接出图并打开就地编辑器（胶囊工具条），
        // 不再多一步调框；没有记录时退化成一次普通截屏。
        // 菜单内容不随静态记录刷新，因此不按有无记录置灰。
        Button(strings.repeatLastRegion) {
            ScreenCaptureService.shared.capture(initial: .screenshot, repeatLastRegion: true)
        }
        .menuShortcut(raw: repeatRegionShortcutRaw,
                      enabled: repeatRegionShortcutEnabled,
                      fallback: .screenshotRepeatRegionDefault)

        Button(strings.scrollingCaptureTitle) {
            ScreenCaptureService.shared.capture(initial: .scrolling)
        }
        .menuShortcut(raw: scrollingShortcutRaw,
                      enabled: scrollingShortcutEnabled,
                      fallback: .screenshotScrollingDefault)

        Button(recorder.pageTitle) {
            ScreenRecorderService.shared.toggle()
        }
        .menuShortcut(raw: recorderShortcutRaw,
                      enabled: recorderShortcutEnabled,
                      fallback: .screenRecorderDefault)

        Button(strings.fullScreenShortcutTitle) {
            ScreenshotService.shared.captureFullScreen()
        }
        .menuShortcut(raw: fullScreenShortcutRaw,
                      enabled: fullScreenShortcutEnabled,
                      fallback: .screenshotFullScreenDefault)

        Divider()

        Button(recent.title) {
            RecentCaptureService.shared.showHistoryWindow()
        }
        .menuShortcut(raw: recentCapturesShortcutRaw,
                      enabled: recentCapturesShortcutEnabled,
                      fallback: .recentCapturesDefault)

        Button(strings.editLastCapture) {
            ScreenshotService.shared.openLastCapture()
        }
        .menuShortcut(raw: lastCaptureShortcutRaw,
                      enabled: lastCaptureShortcutEnabled,
                      fallback: .screenshotLastCaptureDefault)

        Button(strings.editClipboardImage) {
            ScreenshotService.shared.openClipboardImage()
        }
        .menuShortcut(raw: clipboardShortcutRaw,
                      enabled: clipboardShortcutEnabled,
                      fallback: .screenshotClipboardDefault)

        Button(strings.editLocalImage) {
            ScreenshotService.shared.openLocalImage()
        }
        .menuShortcut(raw: localImageShortcutRaw,
                      enabled: localImageShortcutEnabled,
                      fallback: .screenshotLocalImageDefault)

        Divider()

        // 新版本是唯一需要用户主动知道的状态：给一条能直接安装的条目，
        // 否则菜单栏应用没有任何提示场景。
        if let release = updates.phase.release {
            Button("\(strings.updateFound) v\(release.version)") {
                updates.downloadAndInstall()
            }
            Divider()
        } else if updates.phase == .working {
            Button(strings.updateWorking) {}.disabled(true)
            Divider()
        }

        Button(general.panelSettings) {
            // An accessory app never comes forward on its own: without
            // this activation the settings window opens behind whatever
            // app is frontmost and reads as a dead click. The history
            // window orders itself front regardless; this one relies on
            // the app being active.
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "settings")
        }

        Divider()

        Button(general.panelQuit) {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var defaultsObserver: NSObjectProtocol?
    private var updateTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before anything reads a preference: an untouched setting must answer
        // with its default, not false.
        Defaults.register()

        // The window appearance must be in place before the debug hooks can
        // snapshot the settings window.
        AppAppearance.applyStored()

        // A recording killed with the process leaves its take behind; nothing
        // owns it at launch.
        ScreenRecorderService.shared.pruneAbandonedTakes()

        // Debug and test hooks (see README). Next, because the self-test
        // relaunches into a home of its own and ends this process.
        DebugHooks.install()

        // The app is a pure menu bar tool: keep it alive without a dock tile.
        NSApp.setActivationPolicy(.accessory)

        // Shortcut recording suspends the Carbon hotkeys; reinstall them on
        // the same sync path preference changes use.
        ShortcutCapture.resync = { [weak self] in
            self?.syncAll()
        }

        syncAll()

        // One quiet check a day; the App pane's update card owns the install.
        // Delayed so launch work (hotkeys, permissions) finishes first.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            UpdateService.shared.autoCheckIfDue()
        }
        // 菜单栏应用可能几天不重开，只有启动检查的话用户永远收不到提示。
        // 每小时看一眼（服务里再按一小时节流），发现新版本后菜单才挂得出条目。
        updateTimer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { _ in
            Task { @MainActor in UpdateService.shared.checkWhenSurfaced() }
        }

        // Re-register hotkeys and surface states whenever any preference the
        // capture workflow reads changes.
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.syncAll()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ScreenCaptureService.shared.suspend()
        ScreenshotService.shared.suspend()
        ScreenRecorderService.shared.suspend()
        RecentCaptureService.shared.suspend()
    }

    private func syncAll() {
        AppAppearance.applyStored()
        Permissions.shared.refresh()
        ScreenCaptureService.shared.syncWithPreferences()
        ScreenshotService.shared.syncWithPreferences()
        RecentCaptureService.shared.syncWithPreferences()
    }
}

private extension View {
    /// Menu items name the combination their shortcut field holds, but only
    /// while that row is on: a switched-off shortcut is not a promise the menu
    /// can keep. Key equivalents here belong to the status menu, so they only
    /// act while the menu is open — the Carbon hotkey remains the live one.
    @ViewBuilder
    func menuShortcut(raw: String, enabled: Bool, fallback: GlobalShortcut) -> some View {
        let shortcut = GlobalShortcut(storageValue: raw) ?? fallback
        if enabled, let key = shortcut.menuKeyEquivalent {
            keyboardShortcut(key, modifiers: shortcut.menuEventModifiers)
        } else {
            self
        }
    }
}

extension GlobalShortcut {
    /// AppKit 用 0xF704–0xF717 表示 F1–F20 的键帽：功能键统一按 0xF703 加序号。
    private static let functionKeyUnicodeBase: UInt32 = 0xF703

    /// The form a menu key equivalent can carry. Keys without a printable cap
    /// are left off rather than guessed at: a wrong hint is worse than none.
    var menuKeyEquivalent: KeyEquivalent? {
        switch keyCaps.last {
        case "Tab": return .tab
        case "Space": return .space
        case "Return": return .return
        case "Esc": return .escape
        case "←": return .leftArrow
        case "→": return .rightArrow
        case "↑": return .upArrow
        case "↓": return .downArrow
        case "⌫": return .delete
        case "⌦": return .deleteForward
        case "↖": return .home
        case "↘": return .end
        case "⇞": return .pageUp
        case "⇟": return .pageDown
        default:
            guard let raw = keyCaps.last else { return nil }
            if let functionKey = Self.functionKeyEquivalent(raw) { return functionKey }
            let label = raw.lowercased()
            guard label.count == 1, let character = label.first else { return nil }
            return KeyEquivalent(character)
        }
    }

    /// F1–F20 没有 KeyEquivalent 静态成员，但 NSMenuItem 会把对应的 AppKit
    /// 功能键 Unicode 字符画成「F1」这样的键帽；漏掉它们菜单就不显示组合键。
    private static func functionKeyEquivalent(_ label: String) -> KeyEquivalent? {
        guard label.hasPrefix("F"), let number = Int(label.dropFirst()),
              (1...20).contains(number),
              let scalar = UnicodeScalar(functionKeyUnicodeBase + UInt32(number))
        else { return nil }
        return KeyEquivalent(Character(scalar))
    }

    var menuEventModifiers: EventModifiers {
        var modifiers: EventModifiers = []
        if self.modifiers.contains(.control) { modifiers.insert(.control) }
        if self.modifiers.contains(.option) { modifiers.insert(.option) }
        if self.modifiers.contains(.shift) { modifiers.insert(.shift) }
        if self.modifiers.contains(.command) { modifiers.insert(.command) }
        return modifiers
    }
}
