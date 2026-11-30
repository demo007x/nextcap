// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// A sidebar preference window, in the style of the Mac's own Settings: one
// category per pane, and the panes partition the preferences so nothing
// appears twice (the old capture tabs repeated the shortcut rows and the
// save options on both).

import SwiftUI

/// The settings window's categories.
enum ScreenCaptureSettingsTab: Hashable {
    case general
    case shortcuts
    case save
    case editor
    case share
}

/// Root view of the settings window: a fixed-size sidebar with one pane.
struct ScreenCaptureSettingsWindow: View {
    @State private var tab: ScreenCaptureSettingsTab
    @ObservedObject private var l10n = L10n.shared

    init(initialTab: ScreenCaptureSettingsTab = .general) {
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        NavigationSplitView {
            // The List is here for the sidebar chrome only — the material that
            // runs under the window title bar and the split-view integration.
            // It carries no selection binding and the rows carry no tags, so
            // the list style never paints its own selection on top of the
            // row's own painted one.
            List {
                SettingsSidebarRow(title: strings.settingsGeneralTitle, icon: "gearshape",
                                   color: Color(red: 0.58, green: 0.58, blue: 0.60),
                                   tab: .general, selection: $tab)
                SettingsSidebarRow(title: strings.settingsShortcutsTitle, icon: "command",
                                   color: Color(red: 0.17, green: 0.52, blue: 0.95),
                                   tab: .shortcuts, selection: $tab)
                SettingsSidebarRow(title: strings.settingsSaveTitle, icon: "externaldrive.fill",
                                   color: Color(red: 0.16, green: 0.66, blue: 0.29),
                                   tab: .save, selection: $tab)
                SettingsSidebarRow(title: strings.toolShortcutsTitle, icon: "pencil.and.outline",
                                   color: Color(red: 0.46, green: 0.46, blue: 0.86),
                                   tab: .editor, selection: $tab)
                SettingsSidebarRow(title: strings.shareSectionTitle, icon: "link",
                                   color: Color(red: 0.94, green: 0.55, blue: 0.10),
                                   tab: .share, selection: $tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(200)
        } detail: {
            Group {
                switch tab {
                case .general: ScreenshotCaptureSettings(page: .general)
                case .shortcuts: ScreenshotCaptureSettings(page: .shortcuts)
                case .save: ScreenshotCaptureSettings(page: .save)
                case .editor: ScreenshotCaptureSettings(page: .editor)
                case .share: ScreenshotCaptureSettings(page: .share)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(minWidth: 680, maxWidth: 680, minHeight: 560, maxHeight: 560)
    }

    private var strings: ScreenshotFeatureStrings {
        FeatureStrings.screenshot(l10n.language)
    }

    /// Sidebar row in the System Settings style: an 18-pt colored tile with a
    /// white glyph, an 8-pt gap, 13-pt text, and an explicit 28-pt row so the
    /// sidebar is as tight as the Mac's own Settings.
    ///
    /// The row paints its own selection — a solid accent rounded rect, like
    /// the Mac's own Settings — instead of tagging into a List: the sidebar
    /// list style draws its own selection layers whose geometry shifts with
    /// window state (measured: translucent accent when active, a wider dimmed
    /// band when not), which stacked a second, longer blue under the painted
    /// one. A plain Button keeps the tap target and accessibility traits.
    private struct SettingsSidebarRow: View {
        let title: String
        let icon: String
        let color: Color
        let tab: ScreenCaptureSettingsTab
        @Binding var selection: ScreenCaptureSettingsTab
        @State private var windowActive = true

        private var isSelected: Bool { tab == selection }
        /// 窗口未激活时原生侧栏的选中会整体变暗，实心层跟着降一档。
        /// （controlActiveState 在 accessory 应用里恒报 inactive，实测不可用，
        /// 所以直接跟 NSApplication 的激活通知。）
        private var selectionFill: Color {
            Color(nsColor: .controlAccentColor)
                .opacity(windowActive ? 1 : 0.7)
        }

        var body: some View {
            Button {
                selection = tab
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(tileBackground)
                    Text(title)
                        .font(.system(size: 13))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .lineLimit(1)
                }
                .padding(.leading, 12)
                .padding(.trailing, 12)
                .frame(height: 28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(selectionFill)
                            .padding(.horizontal, -6)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets())
            .onReceive(NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification)) { _ in windowActive = true }
            .onReceive(NotificationCenter.default.publisher(
                for: NSApplication.didResignActiveNotification)) { _ in windowActive = false }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        }

        private var tileBackground: some View {
            ZStack {
                RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(color)
                LinearGradient(colors: [.white.opacity(0.16), .black.opacity(0.12)],
                               startPoint: .top, endPoint: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        }
    }

    /// Hosts the same root view in a plain window for headless inspection.
    /// Windows are retained here so nothing closes them mid-inspection.
    private static var debugWindows: [NSWindow] = []

    static func makeDebugWindow() -> NSWindow {
        makeDebugWindow(tab: .general)
    }

    static func makeDebugWindow(tab: ScreenCaptureSettingsTab, offset: CGFloat = 0,
                                drop: CGFloat = 0) -> NSWindow {
        let host = NSHostingController(rootView: ScreenCaptureSettingsWindow(initialTab: tab)
            .environmentObject(L10n.shared))
        let window = NSWindow(contentViewController: host)
        window.title = "NextCap"
        window.styleMask = [.titled, .closable]
        // The real settings window comes from a SwiftUI Window scene, whose
        // toolbar lets the sidebar run to the top of the window. A bare
        // NSWindow draws a full-width title strip instead and turns the
        // layout into a T, so dissolve the title bar into the content: the
        // inspection surface then matches what users actually get.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.setFrameTopLeftPoint(NSPoint(x: 120 + offset, y: 1200 - drop))
        debugWindows.append(window)
        return window
    }
}
