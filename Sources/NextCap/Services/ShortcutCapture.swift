// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Standalone adaptation: the only global keys this app holds are quick-tool
// Carbon hotkeys, so suspending them and re-syncing afterwards is the whole
// job the original coordinator did across every feature service.

import Foundation

/// Keeps the app's own global shortcuts quiet while the user is recording a
/// new one. Without this, typing a combination the app already answers to
/// fires that feature instead of landing in the field.
///
/// The state is a plain flag rather than a counter on purpose. Two fields can
/// never listen at once (only one view holds the keyboard), and if the two
/// ever disagreed, the safe outcome is shortcuts coming back on early, never
/// shortcuts left dead. `end` is therefore idempotent and every exit from
/// recording calls it.
enum ShortcutCapture {
    /// Installed by the app shell so `end` can re-register hotkeys through
    /// the same sync path that runs on preference changes.
    static var resync: (() -> Void)?

    private(set) static var isCapturing = false

    /// Releases every global key the app holds. Main thread only, like the
    /// services it drives.
    static func begin() {
        guard !isCapturing else { return }
        isCapturing = true
        QuickToolHotkey.unregisterAll()
    }

    /// Gives every key back. Safe to call when nothing was suspended, and safe
    /// to call twice.
    static func end() {
        guard isCapturing else { return }
        isCapturing = false
        resync?()
    }
}
