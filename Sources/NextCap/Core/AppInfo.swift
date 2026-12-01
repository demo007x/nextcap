// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

extension Bundle {
    /// 面向存储路径的应用标识。SwiftPM 裸可执行没有 Info.plist，读不到
    /// bundleIdentifier，这里回落到固定名，让复制文件、最近捕捉等存储
    /// 功能在非 bundle 运行时也成立。
    var storageIdentifier: String {
        bundleIdentifier ?? "NextCap"
    }
}
