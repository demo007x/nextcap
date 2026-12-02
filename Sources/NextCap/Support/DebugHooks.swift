// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Debug hooks, each switched on by an environment variable and listed in the
// README. They open the app's windows around a synthetic capture, so a layout
// or a workflow can be checked without taking a real screenshot, and none of
// them leaves a trace in the user's captures.

import AppKit
import SwiftUI

enum DebugHooks {
    /// Keeps the guide alive for the guide probe.
    private static var guide: CaptureRegionGuide?

    private static var environment: [String: String] {
        ProcessInfo.processInfo.environment
    }

    /// The demo capture: a gradient under a grid of squares, at 2x.
    static func demoCapture(region: CGRect) -> ScreenshotSelectionController.Capture {
        let scale: CGFloat = 2
        let pixels = CGSize(width: region.width * scale, height: region.height * scale)
        let context = CGContext(data: nil,
                                width: Int(pixels.width),
                                height: Int(pixels.height),
                                bitsPerComponent: 8,
                                bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colors = [CGColor(red: 0.95, green: 0.72, blue: 0.40, alpha: 1),
                      CGColor(red: 0.36, green: 0.55, blue: 0.95, alpha: 1)] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                     colors: colors, locations: [0, 1]) {
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: pixels.height),
                end: CGPoint(x: pixels.width, y: 0), options: [])
        }
        let step = max(pixels.width, pixels.height) / 16
        let side = step * 0.62
        for row in 0...16 {
            for column in 0...16 {
                let rect = CGRect(x: CGFloat(column) * step + step * 0.19,
                                  y: CGFloat(row) * step + step * 0.19,
                                  width: side, height: side)
                guard rect.maxX <= pixels.width, rect.maxY <= pixels.height else { continue }
                context.setFillColor(
                    CGColor(red: 0.1 + Double(row) * 0.04,
                            green: 0.2 + Double(column) * 0.03,
                            blue: 0.35 + Double(row) * 0.03, alpha: 0.4))
                context.fill(rect)
            }
        }
        var capture = ScreenshotSelectionController.Capture(
            image: context.makeImage()!, scale: scale, anchorRect: region)
        // A demo capture is not one the user took: it stays out of history.
        capture.synthetic = true
        // 合成底图，让就地遮罩吃到与真实截图相同的「冻结帧垫底」路径：真实
        // 截图带的是整屏冻结帧，demo 以前没有它，遮罩只压暗实时桌面，这条
        // 路径（交接连续性）从没被快照/真机截图覆盖过。上缘亮带、下缘暗带
        // 让方向一眼可辨——遮罩里的画面若上下颠倒，截图立刻现形。
        if let screen = NSScreen.screens.first {
            let backdropPixels = CGSize(width: screen.frame.width * scale,
                                        height: screen.frame.height * scale)
            if let backdropContext = CGContext(data: nil,
                                               width: Int(backdropPixels.width),
                                               height: Int(backdropPixels.height),
                                               bitsPerComponent: 8,
                                               bytesPerRow: 0,
                                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                             colors: colors, locations: [0, 1]) {
                    backdropContext.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: 0, y: backdropPixels.height),
                        end: CGPoint(x: backdropPixels.width, y: 0), options: [])
                }
                let band = backdropPixels.height * 0.05
                backdropContext.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                backdropContext.fill(CGRect(x: 0, y: backdropPixels.height - band,
                                            width: backdropPixels.width, height: band))
                backdropContext.setFillColor(CGColor(red: 0.04, green: 0.04, blue: 0.07, alpha: 1))
                backdropContext.fill(CGRect(x: 0, y: 0,
                                            width: backdropPixels.width, height: band))
                capture.backdropImage = backdropContext.makeImage()
            }
        }
        return capture
    }

    /// Every hook the environment asks for. The self-test comes first: when
    /// it has to relaunch, the process ends here.
    static func install() {
        if environment["NEXTCAP_SELFTEST"] == "1" {
            SelfTestLauncher.launchOrSchedule()
            return
        }
        if environment["NEXTCAP_DEMO_INLINE"] == "1"
            || environment["NEXTCAP_DEMO_WINDOWED"] == "1" {
            openDemo()
        }
        // The real selection flow: opens the actual overlay panels. Drive it
        // with posted mouse events (accessibility required) for an end-to-end
        // check of everything a fresh capture runs.
        if environment["NEXTCAP_DEMO_REAL"] == "1" {
            let tool: ScreenCaptureTool
            switch environment["NEXTCAP_DEMO_REAL_TOOL"] {
            case "recording": tool = .recording
            case "scrolling": tool = .scrolling
            default: tool = .screenshot
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                ScreenCaptureService.shared.capture(initial: tool)
            }
        }
        if let raw = environment["NEXTCAP_SELECT_CAPTURE"] {
            let parts = raw.split(separator: ",").compactMap { Double($0) }
            if parts.count == 4 {
                let rect = CGRect(x: parts[0], y: parts[1],
                                  width: parts[2], height: parts[3])
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    ScreenshotSelectionController.debugConfirmImageRegion(rect)
                }
            }
        }
        if let raw = environment["NEXTCAP_SELECT_RECT"] {
            // Completes the live selection as a scrolling region at the given
            // view rect (top-left origin points), the same path a release runs.
            let parts = raw.split(separator: ",").compactMap { Double($0) }
            if parts.count == 4 {
                let rect = CGRect(x: parts[0], y: parts[1],
                                  width: parts[2], height: parts[3])
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    ScreenshotSelectionController.debugConfirmScrollingRegion(rect)
                }
            }
        }
        if environment["NEXTCAP_RECORD_PROBE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                RecorderProbe.run()
            }
        }
        if let mode = environment["NEXTCAP_SCROLL_PROBE"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                ScrollingCaptureProbe.run(mode: mode)
            }
        }
        if environment["NEXTCAP_GUIDE_PROBE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard let screen = NSScreen.main else { return }
                Self.guide = CaptureRegionGuide()
                let anchor = CGRect(x: screen.frame.maxX - 460,
                                    y: screen.frame.minY + 200,
                                    width: 360, height: 260)
                let number = screen.deviceDescription[
                    NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
                let region = RecorderSupport.Region(
                    displayID: number?.uint32Value ?? 0,
                    windowID: nil,
                    pixelRect: CGRect(x: 0, y: 0, width: 400, height: 300),
                    anchorRect: anchor,
                    scale: screen.backingScaleFactor)
                Self.guide?.show(for: region,
                                 backdrop: demoCapture(region: anchor).backdropImage)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        if let tab = environment["NEXTCAP_OPEN_SETTINGS_TAB"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let picked: ScreenCaptureSettingsTab
                switch tab {
                case "app": picked = .app
                case "shortcuts": picked = .shortcuts
                case "save": picked = .save
                case "editor": picked = .editor
                default: picked = .general
                }
                ScreenCaptureSettingsWindow.makeDebugWindow(tab: picked)
                    .makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        if environment["NEXTCAP_OPEN_SETTINGS"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let tabs: [(ScreenCaptureSettingsTab, String)] = [
                    (.editor, "editor"), (.save, "save"), (.app, "app"),
                    (.shortcuts, "shortcuts"), (.general, "general"),
                ]
                for (index, (tab, _)) in tabs.enumerated() {
                    // Diagonal cascade, so no pane fully covers the next.
                    let window = ScreenCaptureSettingsWindow.makeDebugWindow(
                        tab: tab, offset: CGFloat(index) * 60, drop: CGFloat(index) * 46)
                    window.makeKeyAndOrderFront(nil)
                }
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        if environment["NEXTCAP_OPEN_RECENT"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                RecentCaptureService.shared.showHistoryWindow()
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        if let settingsSnapshot = environment["NEXTCAP_SNAPSHOT_SETTINGS"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                // 渲染设置窗口到文件（`_TAB` 选页）。外观始终显式指定：
                // README 的浅/深两张图必须与运行机的系统外观无关，否则深色
                // 机器上浅色图也会是深色。
                let tab: ScreenCaptureSettingsTab
                switch environment["NEXTCAP_SNAPSHOT_SETTINGS_TAB"] {
                case "app": tab = .app
                case "shortcuts": tab = .shortcuts
                case "save": tab = .save
                case "editor": tab = .editor
                default: tab = .general
                }
                let window = ScreenCaptureSettingsWindow.makeDebugWindow(tab: tab)
                window.appearance = NSAppearance(
                    named: environment["NEXTCAP_SNAPSHOT_SETTINGS_DARK"] == "1"
                        ? .darkAqua : .aqua)
                if let screen = NSScreen.main {
                    // Inset from the top-left corner: at the exact corner the
                    // menu bar and the window titlebar overlap, so the first
                    // row would be clipped in the shot.
                    let snapshotCornerInset: CGFloat = 120
                    window.setFrameTopLeftPoint(
                        NSPoint(x: screen.visibleFrame.minX + snapshotCornerInset,
                                y: screen.visibleFrame.maxY))
                }
                // 开关只有在窗口真正上屏并成为 key window 后才绘制真实状态；
                // 对从未显示的窗口 cacheDisplay 会得到默认关闭态，并在分栏线
                // 上留下首轮布局的残影。强调色还需要应用本身被激活，命令行
                // 启动时拿不到，开启态会画成灰底——位置仍然正确，README 接受。
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    SelfTestSupport.snapshot(window: window, to: settingsSnapshot)
                    NSApp.terminate(nil)
                }
            }
        }
    }

    /// Shift-Return, a second line, Return — posted to this process so the
    /// real key path runs without an accessibility prompt from a script.
    private static func typeKeys() {
        let source = CGEventSource(stateID: .hidSystemState)
        func key(_ code: CGKeyCode, flags: CGEventFlags = []) {
            let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)
            down?.flags = flags
            down?.post(tap: .cghidEventTap)
            let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
            up?.flags = flags
            up?.post(tap: .cghidEventTap)
        }
        func type(_ text: String) {
            let units = Array(text.utf16)
            let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true)
            down?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            down?.post(tap: .cghidEventTap)
            CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)?
                .post(tap: .cghidEventTap)
        }
        key(36, flags: .maskShift)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            type("第二行")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                key(36)
            }
        }
    }

    /// Opens the editor around the synthetic capture.
    ///
    /// - `NEXTCAP_DEMO_INLINE=1` pins it in place, `NEXTCAP_DEMO_WINDOWED=1`
    ///   opens the full window.
    /// - `NEXTCAP_DEMO_REGION=x,y,w,h` places the region (Cocoa global
    ///   coordinates, points); `NEXTCAP_DEMO_POS=bottom` is the short way to
    ///   a region near the screen's bottom edge.
    /// - `NEXTCAP_DEMO_TOOL=arrow,text,…` chooses the tool, and with a
    ///   snapshot takes one picture per tool.
    /// - `NEXTCAP_SNAPSHOT=/path/name.png` writes the window to a PNG once
    ///   it has settled and quits. It renders offscreen, so it works with the
    ///   display asleep or the screen locked, where a real capture cannot.
    private static func openDemo() {
        let size = CGSize(width: 400, height: 250)
        var region = CGRect(x: 300, y: 900, width: size.width, height: size.height)
        if environment["NEXTCAP_DEMO_POS"] == "bottom" {
            region = CGRect(x: 300, y: 60, width: size.width, height: size.height)
        }
        if let raw = environment["NEXTCAP_DEMO_REGION"] {
            let parts = raw.split(separator: ",").compactMap { Double($0) }
            guard parts.count == 4 else {
                fputs("NEXTCAP_DEMO_REGION wants x,y,w,h\n", stderr)
                return
            }
            region = CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
        }
        let windowed = environment["NEXTCAP_DEMO_WINDOWED"] == "1"
        let capture = demoCapture(region: region)
        let tools = (environment["NEXTCAP_DEMO_TOOL"] ?? "")
            .split(separator: ",").compactMap { ScreenshotSupport.Tool(rawValue: String($0)) }
        let snapshotPath = environment["NEXTCAP_SNAPSHOT"]

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            // Route through the real post-capture decision, so the demo
            // exercises exactly what a fresh capture runs.
            if windowed {
                ScreenshotService.shared.openEditor(with: capture)
            } else {
                ScreenshotService.shared.receiveUnifiedCapture(capture)
            }
            guard let editor = ScreenshotService.shared.lastEditor else { return }
            if let spec = environment["NEXTCAP_DEMO_TEXT"] {
                let parts = spec.split(separator: ",", maxSplits: 2,
                                       omittingEmptySubsequences: false)
                let x = Double(parts[0]) ?? 40
                let y = parts.count > 1 ? Double(parts[1]) ?? 40 : 40
                let text = parts.count > 2 ? String(parts[2]) : "text"
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    let model = editor.model
                    var annotation = ScreenshotSupport.Annotation(
                        tool: .text, color: .orange, stroke: .medium, textSize: model.textSize)
                    annotation.rect = ScreenshotRenderer.textBounds(
                        "", at: CGPoint(x: x * model.scale, y: y * model.scale),
                        textSize: model.textSize, scale: model.scale)
                    model.annotations.append(annotation)
                    model.selectedID = annotation.id
                    model.editingTextID = annotation.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        model.editingText = text
                        if environment["NEXTCAP_DEMO_TEXT_COMMIT"] == "1" {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                                model.commitText(annotation.id)
                            }
                        }
                        if environment["NEXTCAP_DEMO_TEXT_KEYS"] == "1" {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                                NSApp.activate(ignoringOtherApps: true)
                                typeKeys()
                            }
                        }
                    }
                }
            }
            guard let snapshotPath else {
                if let tool = tools.last { editor.model.tool = tool }
                return
            }
            // Each tool is picked when its turn comes, so every picture shows
            // its own state and not the last one picked.
            var delay = 0.9
            for tool in tools {
                let path = tools.count == 1
                    ? snapshotPath
                    : snapshotPath.replacingOccurrences(of: ".png", with: "-\(tool.rawValue).png")
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    editor.model.tool = tool
                    // A beat for the layout and its animation to settle.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        if let window = editor.window {
                            SelfTestSupport.snapshot(window: window, to: path)
                        }
                    }
                }
                delay += 1.9
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.3) {
                NSApp.terminate(nil)
            }
        }
    }
}

/// The self-test runs in a home of its own, launched from this process, so
/// the preferences it changes and the files it writes never reach the user's.
private enum SelfTestLauncher {
    static func launchOrSchedule() {
        let environment = ProcessInfo.processInfo.environment
        guard environment["NEXTCAP_SELFTEST_CHILD"] == "1" else { launchChild() }
        // From a timer, not from the main dispatch queue: the tests wait on
        // nested run loops, and a queue that is already being drained does not
        // run its blocks again inside them.
        let timer = Timer(timeInterval: 0.8, repeats: false) { _ in
            MainActor.assumeIsolated { EditorSelfTest.run() }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private static func launchChild() -> Never {
        let environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("NextCapSelfTest", isDirectory: true)
        // Fresh each run, so one run's leftovers never shape the next.
        try? FileManager.default.removeItem(at: home)
        try? FileManager.default.createDirectory(
            at: home.appendingPathComponent("Library/Preferences"), withIntermediateDirectories: true)
        var childEnvironment = environment
        childEnvironment["CFFIXED_USER_HOME"] = home.path
        childEnvironment["NEXTCAP_SELFTEST_CHILD"] = "1"
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.environment = childEnvironment
        do {
            try process.run()
        } catch {
            fputs("self-test could not launch: \(error)\n", stderr)
            exit(1)
        }
        // This process only waits, so the shell gets the tests' own exit code.
        process.waitUntilExit()
        exit(process.terminationStatus)
    }
}

/// What the self-test and the snapshot hook share.
enum SelfTestSupport {
    /// Path and build time of the running binary, so a log says which build
    /// it tested: a stale one is how a fix goes out looking like it failed.
    static func binaryStamp() -> String {
        guard let path = Bundle.main.executablePath,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let date = attributes[.modificationDate] as? Date
        else { return "?" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return "\(path)  构建于 \(formatter.string(from: date))"
    }

    /// Renders a window's content over a stand-in desktop and writes a PNG.
    static func snapshot(window: NSWindow, to path: String) {
        guard let view = window.contentView else {
            fputs("snapshot: no content view\n", stderr)
            return
        }
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: bounds)
        else {
            fputs("snapshot: empty content view\n", stderr)
            return
        }
        view.cacheDisplay(in: bounds, to: rep)
        guard let content = rep.cgImage else { return }

        // A dark desktop with lines of light text: the worst case for a strip
        // that lets its background show through.
        let width = Int(bounds.width), height = Int(bounds.height)
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        context.setFillColor(CGColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let lines = ["~/codeplay/NextCap  build complete", "Sources/NextCap/UI",
                     "LICENSE  README.md  Package.swift", "AGENTS.md  selftest_results.log",
                     "swift build --sdk MacOSX26.5.sdk", "error: build failed", "21:50  [PASS] L2c"]
        for (index, line) in lines.enumerated() {
            let y = height - 18 - index * 22
            guard y > 0 else { break }
            (line as NSString).draw(at: CGPoint(x: 12, y: y), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor(white: 0.85, alpha: 1),
            ])
        }
        NSGraphicsContext.restoreGraphicsState()
        context.draw(content, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage(),
              let png = ScreenshotRenderer.pngData(from: image, scale: 1)
        else { return }
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try png.write(to: url)
            print("snapshot: \(path)")
        } catch {
            fputs("snapshot: \(error)\n", stderr)
        }
    }
}
