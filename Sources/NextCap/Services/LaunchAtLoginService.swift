// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import Foundation
import ServiceManagement

/// Login item preference backed by `SMAppService`. The system record is the
/// source of truth; the stored choice also survives when macOS requires the
/// user to approve the item.
@MainActor
final class LaunchAtLoginService: ObservableObject {
    static let shared = LaunchAtLoginService()

    @Published private(set) var status: SMAppService.Status
    @Published private(set) var needsApplicationsFolder = false

    private init() {
        status = SMAppService.mainApp.status
    }

    var isOn: Bool { status == .enabled || status == .requiresApproval }
    var needsApproval: Bool { status == .requiresApproval }

    func setEnabled(_ enabled: Bool) {
        needsApplicationsFolder = false
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            UserDefaults.standard.set(enabled, forKey: DefaultsKey.launchAtLoginWanted)
        } catch {
            // Debug builds run outside an app bundle, where macOS refuses the
            // item; the settings page turns this into the move-to-Applications
            // guidance instead of a silent failure.
            needsApplicationsFolder = !Bundle.main.bundlePath.hasPrefix("/Applications/")
        }
        status = SMAppService.mainApp.status
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
