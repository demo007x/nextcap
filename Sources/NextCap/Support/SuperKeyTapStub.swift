// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Standalone adaptation: degenerate super key event model. The shortcut
// recorder consults the super key's event state so a field can record a
// combination held through the super key; this build has no super key, so
// every event passes through untouched and no trigger key code exists.

import CoreGraphics
import Foundation

enum SuperKeySupport {
    /// No key code can ever match, so no event is treated as a trigger.
    static let triggerKeyCode: Int64 = -1

    enum Event: Equatable {
        case triggerDown(isRepeat: Bool, hasPrimaryModifiers: Bool, timestamp: UInt64)
        case triggerUp(timestamp: UInt64)
        case otherKey
    }

    enum Decision: Equatable {
        case swallow
        case soloTap(repeated: Bool)
        case soloHold(repeated: Bool)
        case addModifiers
        case pass
        case interceptAndRemap
    }

    struct State {
        mutating func reset() {}

        /// Only live while a super key keyboard tap exists; none does here.
        func shouldCapture(_ event: Event, enabled: Bool) -> Bool { enabled }

        /// Pass-through: without a super key nothing is swallowed or remapped.
        func decide(_ event: Event) -> Decision { .pass }
    }
}

extension SuperKeyService {
    /// The keyboard tap the super key feature runs, if any. Always nil here,
    /// which the recorder treats as "no super key is held".
    var keyboardTapForRecording: CFMachPort? { nil }

    /// The modifier combination the super key stands for. Never consulted,
    /// because no tap exists to produce a trigger event.
    var modifiers: GlobalShortcutModifiers { [] }
}
