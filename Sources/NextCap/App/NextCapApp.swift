// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Standalone menu bar shell for the screenshot feature extracted from
// vorssaint-utils.

import SwiftUI

@main
struct NextCapApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        let general = L10n.shared.s
        MenuBarExtra {
            let strings = FeatureStrings.screenshot(L10n.shared.language)
            let recorder = FeatureStrings.recorder(L10n.shared.language)
            let recent = FeatureStrings.recentCaptures(L10n.shared.language)

            Button(strings.captureButton) {
                ScreenCaptureService.shared.capture(initial: .screenshot)
            }

            // 有上次选区时按该区域直接出图并打开就地编辑器（胶囊工具条），
            // 不再多一步调框；没有记录时退化成一次普通截屏。
            // 菜单内容不随静态记录刷新，因此不按有无记录置灰。
            Button(strings.repeatLastRegion) {
                ScreenCaptureService.shared.capture(initial: .screenshot, repeatLastRegion: true)
            }

            Button(strings.scrollingCaptureTitle) {
                ScreenCaptureService.shared.capture(initial: .scrolling)
            }

            Button(recorder.pageTitle) {
                ScreenRecorderService.shared.toggle()
            }

            Button(recent.title) {
                RecentCaptureService.shared.showHistoryWindow()
            }

            Divider()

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
        } label: {
            Image(systemName: "square.on.square")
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

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var defaultsObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before anything reads a preference: an untouched setting must answer
        // with its default, not false.
        Defaults.register()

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
        Permissions.shared.refresh()
        ScreenCaptureService.shared.syncWithPreferences()
        ScreenshotService.shared.syncWithPreferences()
        RecentCaptureService.shared.syncWithPreferences()
    }
}
