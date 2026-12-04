// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// A sidebar preference window, in the style of the Mac's own Settings: one
// category per pane, and the panes partition the preferences so nothing
// appears twice (the old capture tabs repeated the shortcut rows and the
// save options on both).

import AppKit
import SwiftUI

/// The settings window's categories.
enum ScreenCaptureSettingsTab: Hashable {
    case general
    case app
    case shortcuts
    case save
    case editor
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
            // The List is here for the sidebar chrome only — the split-view
            // integration and its row layout. It carries no selection binding
            // and the rows carry no tags, so the list style never paints its
            // own selection on top of the row's own painted one.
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
                SettingsSidebarRow(title: strings.settingsAppTitle, icon: "app.badge",
                                   color: Color(red: 0.93, green: 0.56, blue: 0.20),
                                   tab: .app, selection: $tab)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .contentMargins(.top, SettingsStyle.sidebarTopContentInset, for: .scrollContent)
            // The sidebar's few rows leave a tall column of nothing under them;
            // a pinned app and version closes the column instead of the eye
            // running into empty material.
            .safeAreaInset(edge: .bottom, spacing: 0) { sidebarFooter }
            // The system's own sidebar material, so both appearances match the
            // Mac's Settings instead of a painted gray. The window is opaque,
            // so the material blends with the window background; the content
            // pane stays the standard page fill.
            .background(SidebarMaterial())
            .navigationSplitViewColumnWidth(
                min: SettingsStyle.sidebarWidth,
                ideal: SettingsStyle.sidebarWidth,
                max: SettingsStyle.sidebarWidth)
        } detail: {
            Group {
                switch tab {
                case .general: ScreenshotCaptureSettings(page: .general)
                case .app: ScreenshotCaptureSettings(page: .app)
                case .shortcuts: ScreenshotCaptureSettings(page: .shortcuts)
                case .save: ScreenshotCaptureSettings(page: .save)
                case .editor: ScreenshotCaptureSettings(page: .editor)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        // The shortcuts pane carries eight optional hotkeys; the window has to
        // fit that card without cutting its last row.
        .frame(minWidth: 720, maxWidth: 720, minHeight: 680, maxHeight: 680)
    }

    private var strings: ScreenshotFeatureStrings {
        FeatureStrings.screenshot(l10n.language)
    }

    /// Pins the app's identity to the sidebar's bottom. The version comes from
    /// the Info.plist packaging writes, or the one `build.sh` embeds in a bare
    /// development binary.
    private var sidebarFooter: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(SettingsStyle.separator)
                .frame(height: 1)
            HStack(spacing: SettingsStyle.sidebarFooterSpacing) {
                Image(nsImage: Self.appIcon)
                    .resizable()
                    .frame(width: SettingsStyle.sidebarFooterIconSize,
                           height: SettingsStyle.sidebarFooterIconSize)
                VStack(alignment: .leading, spacing: SettingsStyle.sidebarFooterLineSpacing) {
                    Text(Self.appName)
                        .font(.system(size: SettingsStyle.sidebarFooterFontSize, weight: .medium))
                    if let version = Self.appVersion {
                        Text(version)
                            .font(.system(size: SettingsStyle.sidebarVersionFontSize).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, SettingsStyle.sidebarRowInset)
            .padding(.vertical, SettingsStyle.sidebarFooterVerticalPadding)
        }
    }

    private static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "NextCap"
    }

    /// The packaged app carries its icon in the bundle; a development binary
    /// has none, so `build.sh` copies the same art next to it.
    private static var appIcon: NSImage {
        if let url = Bundle.main.url(forResource: "NextCap", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSApplication.shared.applicationIconImage
    }

    private static var appVersion: String? {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !version.isEmpty else { return nil }
        return version
    }

    /// Sidebar row in the System Settings style: an 18-pt colored tile with a
    /// white glyph and 13-pt text, in a 30-pt row. Selection is the system's
    /// accent-filled block with white text; hover stays a quiet primary tint so
    /// it never competes with the selection.
    ///
    /// The row paints its own selection instead of tagging into a List: the
    /// sidebar list style draws its own selection layers whose geometry shifts
    /// with window state (measured: translucent accent when active, a wider
    /// dimmed band when not), which stacked a second, longer blue under the
    /// painted one. A plain Button keeps the tap target and accessibility
    /// traits.
    private struct SettingsSidebarRow: View {
        let title: String
        let icon: String
        let color: Color
        let tab: ScreenCaptureSettingsTab
        @Binding var selection: ScreenCaptureSettingsTab
        @State private var isHovering = false

        private var isSelected: Bool { tab == selection }

        var body: some View {
            Button {
                selection = tab
            } label: {
                HStack(spacing: SettingsStyle.sidebarRowSpacing) {
                    Image(systemName: icon)
                        .font(.system(size: SettingsStyle.sidebarGlyphSize, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: SettingsStyle.sidebarIconSize,
                               height: SettingsStyle.sidebarIconSize)
                        .background(tileBackground)
                    Text(title)
                        .font(.system(size: SettingsStyle.sidebarTitleFontSize,
                                      weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, SettingsStyle.sidebarRowInset)
                .frame(height: SettingsStyle.sidebarRowHeight)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: SettingsStyle.sidebarSelectionRadius,
                                         style: .continuous)
                            .fill(Color.accentColor)
                            .padding(.vertical, SettingsStyle.sidebarSelectionVerticalInset)
                    } else if isHovering {
                        RoundedRectangle(cornerRadius: SettingsStyle.sidebarSelectionRadius,
                                         style: .continuous)
                            .fill(.quaternary)
                            .padding(.vertical, SettingsStyle.sidebarSelectionVerticalInset)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets())
            .onHover { isHovering = $0 }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        }

        private var tileBackground: some View {
            ZStack {
                RoundedRectangle(cornerRadius: SettingsStyle.sidebarIconCornerRadius,
                                 style: .continuous)
                    .fill(color)
                LinearGradient(colors: [.white.opacity(0.16), .black.opacity(0.12)],
                               startPoint: .top, endPoint: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: SettingsStyle.sidebarIconCornerRadius,
                                        style: .continuous))
        }
    }

    /// The sidebar's system material. The settings window is opaque, so the
    /// material blends with the window background instead of the desktop; that
    /// keeps the content pane on its normal page fill. It follows the window's
    /// active state so the sidebar dims with the rest of the chrome.
    private struct SidebarMaterial: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.material = .sidebar
            view.blendingMode = .withinWindow
            view.state = .followsWindowActiveState
            return view
        }

        func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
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
