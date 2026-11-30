// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Standalone adaptation: settings-page furniture the screenshot preferences
// reference — the permission row, its kinds, section anchoring and the brand
// mark — trimmed to what this build shows.

import AppKit
import SwiftUI

/// The TCC permissions a settings page can surface.
enum PermissionKind {
    case accessibility
    case screenRecording
    case microphone
}

/// One row telling whether a permission is granted, with request and
/// System Settings shortcuts while it is not.
struct PermissionRow: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    let kind: PermissionKind

    private var granted: Bool {
        switch kind {
        case .accessibility: return permissions.accessibility
        case .screenRecording: return permissions.screenRecording
        case .microphone: return permissions.microphone == .granted
        }
    }

    private var name: String {
        switch kind {
        case .accessibility: return l10n.s.permissionAccessibility
        case .screenRecording: return l10n.s.permissionScreenRecording
        case .microphone: return FeatureStrings.recorder(l10n.language).microphonePermissionName
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(granted ? Color.green : Color.orange)
                Text(name)
                Spacer()
                Text(granted ? l10n.s.permissionGranted : l10n.s.permissionMissing)
                    .font(.caption)
                    .foregroundStyle(granted ? Color.green : Color.orange)
            }
            if !granted {
                HStack(spacing: 8) {
                    Button(l10n.s.permissionRequest) {
                        switch kind {
                        case .accessibility: permissions.requestAccessibility()
                        case .screenRecording: permissions.requestScreenRecording()
                        case .microphone: permissions.requestMicrophone()
                        }
                    }
                    Button(l10n.s.permissionOpenSettings) {
                        switch kind {
                        case .accessibility: permissions.openAccessibilitySettings()
                        case .screenRecording: permissions.openScreenRecordingSettings()
                        case .microphone: permissions.openMicrophoneSettings()
                        }
                    }
                }
                .controlSize(.small)
            }
        }
    }
}

extension View {
    /// Marks a stable destination inside a Settings page. Standalone has one
    /// page and no cross-page navigation, so this draws nothing.
    func settingsFormSectionAnchor(_ anchor: SettingsSectionAnchor) -> some View {
        self
    }
}

/// The official mark, tintable for light or dark surfaces. Standalone falls
/// back to a filled circle until a BrandMark asset is bundled.
struct BrandMark: View {
    var width: CGFloat
    var tint: Color = .white

    private static let mark: NSImage? = {
        guard let url = Bundle.main.url(forResource: "BrandMark", withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }()

    var body: some View {
        if let mark = Self.mark {
            Image(nsImage: mark)
                .renderingMode(.template)
                .interpolation(.high)
                .antialiased(true)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(tint)
                .frame(width: width)
        } else {
            Image(systemName: "circle.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(tint)
                .frame(width: width * 0.5)
        }
    }
}

/// Window layout is not part of this build, so no shortcut can collide with
/// one of its actions.
final class WindowLayoutService: ObservableObject {
    static let shared = WindowLayoutService()
    func shortcutConflictTitle(_ shortcut: GlobalShortcut) -> String? { nil }
}

extension GlobalShortcutModifiers {
    /// A directional trigger is a bare or modifier-carried arrow key. Only
    /// real key codes count; synthetic flags alone would fire on any key.
    var isValidWindowDirectionalTrigger: Bool { false }
}
