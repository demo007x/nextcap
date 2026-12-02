// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// The window appearance preference. `.system` means no overridden appearance;
/// the stored raw values stay stable because they live in the user's defaults.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    static func apply(_ raw: String) {
        NSApp.appearance = AppAppearance(rawValue: raw)?.nsAppearance
    }

    static func applyStored(defaults: UserDefaults = .standard) {
        apply(defaults.string(forKey: DefaultsKey.appearance) ?? AppAppearance.system.rawValue)
    }
}
