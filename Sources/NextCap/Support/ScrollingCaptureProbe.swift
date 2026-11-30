// SPDX-License-Identifier: GPL-3.0-or-later
// End-to-end check of the scrolling capture: a long page this process owns,
// scrolled programmatically, stitched by the real workflow and compared
// pixel for pixel against its source. Debug hook only, never part of the UI.

import AppKit
import CoreGraphics

@MainActor
enum ScrollingCaptureProbe {
    static func run(mode: String) {
        setbuf(stdout, nil)
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            print("PROBE no screen"); exit(2)
        }
        let scale = screen.backingScaleFactor
        let upward = mode.hasPrefix("up")
        let fast = mode.hasSuffix("-fast")
        let gap = mode.hasSuffix("-gap")
        let headerHeight: CGFloat = mode == "up-header" ? 44 : 0
        let viewport = CGSize(width: 620, height: 440)
        let pageSize = CGSize(width: 620, height: 4000)

        let windowFrame = NSRect(x: screen.frame.minX + 260, y: screen.frame.minY + 260,
                                 width: viewport.width, height: viewport.height + headerHeight)
        let window = NSWindow(contentRect: windowFrame,
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.backgroundColor = .white

        let container = NSView(frame: NSRect(origin: .zero, size: windowFrame.size))
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0,
                                                width: viewport.width, height: viewport.height))
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        let page = ProbePageView(frame: NSRect(origin: .zero, size: pageSize),
                                 blankBands: gap ? 20..<30 : nil)
        scroll.documentView = page
        container.addSubview(scroll)
        if headerHeight > 0 {
            let header = ProbeHeaderView(frame: NSRect(x: 0, y: viewport.height,
                                                       width: viewport.width, height: headerHeight))
            container.addSubview(header)
        }
        window.contentView = container
        window.orderFrontRegardless()

        // Start at the page's bottom (a chat sitting at its newest message).
        scroll.contentView.scroll(to: NSPoint(x: 0, y: upward ? 0 : pageSize.height - viewport.height))
        scroll.reflectScrolledClipView(scroll.contentView)

        let screenFrame = screen.frame
        let displayPixels = CGRect(x: 0, y: 0,
                                   width: screenFrame.width * scale,
                                   height: screenFrame.height * scale)
        let pixelRect = RecorderSupport.snappedPixelRect(
            ScreenshotSupport.imagePixelRect(
                fromView: ScreenshotSupport.flippedViewRect(fromCocoa: windowFrame,
                                                            screenFrame: screenFrame),
                viewSize: screenFrame.size,
                imageSize: displayPixels.size),
            in: displayPixels)
        let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let region = RecorderSupport.Region(displayID: screenNumber?.uint32Value ?? 0,
                                            windowID: nil,
                                            pixelRect: pixelRect,
                                            anchorRect: windowFrame,
                                            scale: scale)
        print("PROBE mode=\(mode) region=\(pixelRect) scale=\(scale)")

        let step: CGFloat = fast ? 380 : 160
        let steps = fast ? 8 : 10
        let interval: UInt64 = fast ? 280_000_000 : 450_000_000
        let totalScroll = step * CGFloat(steps)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            let finish = ScreenshotScrollingCapture.FinishSignal()
            let preview = ScrollingCapturePreview()
            preview.show(region: windowFrame)
            Task { @MainActor in
                let captureTask = Task {
                    await ScreenshotScrollingCapture.capture(
                        region: region,
                        includePointer: false,
                        hideVorssaintWindows: false,
                        protectedWindowIDs: [],
                        finishSignal: finish,
                        autoScroll: nil,
                        onProgress: { height in
                            print("PROGRESS \(height)")
                        },
                        onPreview: { image, newestAtTop in
                            preview.update(image: image, newestAtTop: newestAtTop)
                        })
                }
                for index in 0..<steps {
                    try? await Task.sleep(nanoseconds: interval)
                    let maxOrigin = max(0, pageSize.height - viewport.height)
                    var origin = scroll.contentView.bounds.origin
                    origin.y = max(0, min(maxOrigin, origin.y + (upward ? step : -step)))
                    scroll.contentView.scroll(to: origin)
                    scroll.reflectScrolledClipView(scroll.contentView)
                    if index == 4,
                       ProcessInfo.processInfo.environment["NEXTCAP_SCROLL_PROBE_PREVIEW"] == "1",
                       let screenImage = await ScreenshotCaptureEngine.captureDisplay(
                           region.displayID, includePointer: false,
                           hideVorssaintWindows: false, protectedWindowIDs: []) {
                        if let data = ScreenshotRenderer.pngData(from: screenImage, scale: scale) {
                            try? data.write(to: URL(fileURLWithPath: "/tmp/probe-preview-\(mode).png"))
                            print("RESULT wrote /tmp/probe-preview-\(mode).png")
                        }
                    }
                }
                try? await Task.sleep(nanoseconds: 800_000_000)
                finish.request()
                let result = await captureTask.value
                preview.hide()
                switch result {
                case .success(let capture), .partial(let capture), .limited(let capture):
                    let expected = Int((viewport.height + headerHeight + totalScroll) * scale)
                    print("RESULT \(capture.image.width)x\(capture.image.height) expected≈\(expected)")
                    if let data = ScreenshotRenderer.pngData(from: capture.image, scale: capture.scale) {
                        try? data.write(to: URL(fileURLWithPath: "/tmp/probe-\(mode).png"))
                    }
                    BandChecker.report(capture.image, upward: upward,
                                       headerPoints: headerHeight, scale: scale,
                                       pageRows: Int((viewport.height + totalScroll) * scale),
                                       page: gap ? ProbePageView.gapPageImage : ProbePageView.pageImage)
                    if ProcessInfo.processInfo.environment["NEXTCAP_SCROLL_PROBE_WHEEL_WINDOWED"] == "1" {
                        ScreenshotService.shared.openEditor(with: capture)
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        ScreenshotService.shared.lastEditor?.model.setZoom(2)
                        try? await Task.sleep(nanoseconds: 800_000_000)
                        if let before = await ScreenshotCaptureEngine.captureDisplay(
                            region.displayID, includePointer: false,
                            hideVorssaintWindows: false, protectedWindowIDs: []),
                           let frame = ScreenshotService.shared.lastEditor?.window?.frame {
                            print("WHEEL windowed frame=\(frame) zoom=\(ScreenshotService.shared.lastEditor?.model.zoomOverride ?? -1)")
                            if let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                                   wheelCount: 1, wheel1: 400, wheel2: 0, wheel3: 0) {
                                wheel.location = CGPoint(x: frame.midX, y: screen.frame.maxY - frame.midY)
                                wheel.flags = []
                                wheel.post(tap: .cghidEventTap)
                            }
                            try? await Task.sleep(nanoseconds: 700_000_000)
                            if let after = await ScreenshotCaptureEngine.captureDisplay(
                                region.displayID, includePointer: false,
                                hideVorssaintWindows: false, protectedWindowIDs: []) {
                                print("WHEEL windowed scrolled=\(changedFraction(before: before, after: after, rect: frame) > 0.05)")
                            }
                        }
                    }
                    if ProcessInfo.processInfo.environment["NEXTCAP_SCROLL_PROBE_EDITOR"] == "1" {
                        ScreenshotService.shared.openEditor(with: capture, inline: true, resultCard: true)
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        if let screenImage = await ScreenshotCaptureEngine.captureDisplay(
                            region.displayID, includePointer: false,
                            hideVorssaintWindows: false, protectedWindowIDs: []) {
                            if let data = ScreenshotRenderer.pngData(from: screenImage, scale: scale) {
                                try? data.write(to: URL(fileURLWithPath: "/tmp/probe-inline-\(mode).png"))
                                print("RESULT wrote /tmp/probe-inline-\(mode).png")
                            }
                            if ProcessInfo.processInfo.environment["NEXTCAP_SCROLL_PROBE_SLIDER"] == "1",
                               let editor = ScreenshotService.shared.lastEditor {
                                let pointSize = CGSize(width: CGFloat(capture.image.width) / capture.scale,
                                                       height: CGFloat(capture.image.height) / capture.scale)
                                let card = ScreenshotSupport.resultCardFrame(
                                    imageSize: pointSize, visibleFrame: screen.frame)
                                // Middle of the 86pt track: chip is bottom-trailing,
                                // inset 12; track sits 74pt in from the chip's left.
                                let point = CGPoint(x: card.maxX - 161,
                                                    y: screen.frame.maxY - (card.minY + 30))
                                for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                                    CGEvent(mouseEventSource: nil, mouseType: type,
                                            mouseCursorPosition: point, mouseButton: .left)?
                                        .post(tap: .cghidEventTap)
                                }
                                try? await Task.sleep(nanoseconds: 450_000_000)
                                let percent = (editor.model.zoomOverride ?? -1)
                                    * editor.model.scale * 100
                                print("SLIDER percent=\(percent)")
                                // The step buttons are ±5 points: one step must
                                // land exactly five above the slider's reading.
                                editor.model.stepZoom(byPoints: 5)
                                let stepped = (editor.model.zoomOverride ?? -1)
                                    * editor.model.scale * 100
                                print("STEP percent=\(stepped)")
                            }
                            if let pan = ProcessInfo.processInfo.environment["NEXTCAP_SCROLL_PROBE_PAN"],
                               !pan.isEmpty {
                                let pointSize = CGSize(width: CGFloat(capture.image.width) / capture.scale,
                                                       height: CGFloat(capture.image.height) / capture.scale)
                                let card = ScreenshotSupport.resultCardFrame(
                                    imageSize: pointSize, visibleFrame: screen.frame)
                                let start = CGPoint(x: card.midX, y: screen.frame.maxY - card.midY)
                                func post(_ type: CGEventType, _ button: CGMouseButton, _ point: CGPoint) {
                                    CGEvent(mouseEventSource: nil, mouseType: type,
                                            mouseCursorPosition: point, mouseButton: button)?
                                        .post(tap: .cghidEventTap)
                                }
                                if pan == "middle" {
                                    post(.otherMouseDown, .center, start)
                                    for step in 1...6 {
                                        post(.otherMouseDragged, .center,
                                             CGPoint(x: start.x, y: start.y - CGFloat(step) * 20))
                                        try? await Task.sleep(nanoseconds: 20_000_000)
                                    }
                                    post(.otherMouseUp, .center, CGPoint(x: start.x, y: start.y - 120))
                                } else {
                                    CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true)?
                                        .post(tap: .cghidEventTap)
                                    try? await Task.sleep(nanoseconds: 120_000_000)
                                    post(.leftMouseDown, .left, start)
                                    for step in 1...6 {
                                        post(.leftMouseDragged, .left,
                                             CGPoint(x: start.x, y: start.y - CGFloat(step) * 20))
                                        try? await Task.sleep(nanoseconds: 30_000_000)
                                    }
                                    post(.leftMouseUp, .left, CGPoint(x: start.x, y: start.y - 120))
                                    CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: false)?
                                        .post(tap: .cghidEventTap)
                                }
                                try? await Task.sleep(nanoseconds: 600_000_000)
                                if let after = await ScreenshotCaptureEngine.captureDisplay(
                                    region.displayID, includePointer: false,
                                    hideVorssaintWindows: false, protectedWindowIDs: []) {
                                    print("PAN \(pan) moved=\(changedFraction(before: screenImage, after: after, rect: card) > 0.03)")
                                }
                            }
                            if ProcessInfo.processInfo.environment["NEXTCAP_SCROLL_PROBE_WHEEL"] == "1" {
                                let pointSize = CGSize(width: CGFloat(capture.image.width) / capture.scale,
                                                       height: CGFloat(capture.image.height) / capture.scale)
                                let card = ScreenshotSupport.resultCardFrame(
                                    imageSize: pointSize, visibleFrame: screen.frame)
                                print("WHEEL card=\(card) editorWindow=\(ScreenshotService.shared.lastEditor?.window?.windowNumber ?? -1) zoom=\(ScreenshotService.shared.lastEditor?.model.zoomOverride ?? -1)")
                                if let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                                       wheelCount: 1, wheel1: 400,
                                                       wheel2: 0, wheel3: 0) {
                                    wheel.location = CGPoint(x: card.midX,
                                                             y: screen.frame.maxY - card.midY)
                                    wheel.flags = []
                                    wheel.setIntegerValueField(
                                        .eventTargetUnixProcessID,
                                        value: Int64(ProcessInfo.processInfo.processIdentifier))
                                    wheel.post(tap: .cgSessionEventTap)
                                }
                                try? await Task.sleep(nanoseconds: 700_000_000)
                                if let after = await ScreenshotCaptureEngine.captureDisplay(
                                    region.displayID, includePointer: false,
                                    hideVorssaintWindows: false, protectedWindowIDs: []) {
                                    print("WHEEL scrolled=\(changedFraction(before: screenImage, after: after, rect: card) > 0.05)")
                                }
                            }
                        }
                    }
                case .cancelled:
                    print("RESULT cancelled")
                case .failed:
                    print("RESULT failed")
                }
                exit(0)
            }
        }
    }
}

/// The long page: every row carries its own deterministic strokes, so a
/// shifted copy matches at exactly one offset. A narrow left strip encodes
/// the band number, which the checker reads back from the stitched image.
final class ProbePageView: NSView {
    static let bandHeight: CGFloat = 40
    static let bands = 100
    static let stripWidth: CGFloat = 24
    static let pageImage: CGImage? = ProbePageView.render(blankBands: nil)
    static let gapPageImage: CGImage? = ProbePageView.render(blankBands: 20..<30)
    private let image: CGImage?

    init(frame frameRect: NSRect, blankBands: Range<Int>?) {
        image = blankBands == nil ? Self.pageImage : Self.gapPageImage
        super.init(frame: frameRect)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isOpaque: Bool { true }
    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let image else { return }
        NSGraphicsContext.current?.cgContext.draw(
            image, in: CGRect(origin: .zero, size: bounds.size))
    }

    private static func render(blankBands: Range<Int>?) -> CGImage? {
        let width = 620
        let height = Int(bandHeight) * bands
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for band in 0..<bands {
            if let blankBands, blankBands.contains(band) { continue }
            let y0 = CGFloat(band) * bandHeight
            // The band strip: red = band % 16, green = band / 16.
            context.setFillColor(CGColor(red: CGFloat(band % 16) / 15.0,
                                         green: CGFloat((band / 16) % 16) / 15.0,
                                         blue: 0.5, alpha: 1))
            context.fill(CGRect(x: 0, y: y0, width: stripWidth, height: bandHeight))
            // Per-row strokes make every row unique along y.
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            var seed = UInt64(bitPattern: Int64(band)) &* 0x9E37_79B9_7F4A_7C15 &+ 0xDEAD_BEEF
            for row in 0..<Int(bandHeight) {
                for _ in 0..<26 {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let x = stripWidth + 8 + CGFloat((seed >> 33) % UInt64(width - Int(stripWidth) - 16))
                    context.fill(CGRect(x: x, y: y0 + CGFloat(row), width: 2, height: 1))
                }
            }
        }
        return context.makeImage()
    }
}

final class ProbeHeaderView: NSView {
    override var isOpaque: Bool { true }
    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 0.16, green: 0.18, blue: 0.22, alpha: 1).setFill()
        bounds.fill()
        NSColor(calibratedWhite: 0.85, alpha: 1).setFill()
        for x in stride(from: 12, to: bounds.width - 12, by: 18) {
            NSRect(x: x, y: bounds.midY - 6, width: 8, height: 12).fill()
        }
    }
}

/// Compares the stitched image against the page it should reproduce. The
/// screen passed through the display's color profile, so pixels are compared
/// with a tolerance and the best vertical alignment is searched for.
enum BandChecker {
    static func report(_ image: CGImage, upward: Bool, headerPoints: CGFloat,
                       scale: CGFloat, pageRows: Int, page: CGImage?) {
        let headerRows = Int(headerPoints * scale)
        guard let page,
              let stitchedPixels = pixels(of: image),
              let pagePixels = pixels(of: page)
        else { print("CHECK unavailable"); return }
        let pageStart = upward ? page.height - pageRows : 0
        var best: (offset: Int, bad: Double)?
        for offset in -6...6 {
            let bad = mismatch(stitched: stitchedPixels, width: image.width,
                               startRow: headerRows,
                               page: pagePixels, pageWidth: page.width,
                               pageStartRow: pageStart, pageHeight: page.height,
                               rows: pageRows, offset: offset)
            if best == nil || bad < best!.bad { best = (offset, bad) }
        }
        guard let best else { return }
        print("CHECK bestOffset=\(best.offset) mismatched=\(String(format: "%.4f%%", best.bad * 100))")
        print("RESULT \(best.bad < 0.005 && best.offset == 0 ? "MATCH" : "MISMATCH")")
    }

    private static func mismatch(stitched: [UInt8], width: Int, startRow: Int,
                                 page: [UInt8], pageWidth: Int,
                                 pageStartRow: Int, pageHeight: Int,
                                 rows: Int, offset: Int) -> Double {
        let columns = 30..<min(width, pageWidth) - 6
        var bad = 0
        var total = 0
        for row in 0..<rows {
            let pageRow = pageStartRow + row + offset
            guard pageRow >= 0, pageRow < pageHeight else { bad += columns.count; total += columns.count; continue }
            let s = ((startRow + row) * width)
            let p = (pageRow * pageWidth)
            for column in columns {
                let si = (s + column) * 4
                let pi = (p + column) * 4
                let delta = abs(Int(stitched[si]) - Int(page[pi]))
                    + abs(Int(stitched[si + 1]) - Int(page[pi + 1]))
                    + abs(Int(stitched[si + 2]) - Int(page[pi + 2]))
                if delta > 24 { bad += 1 }
                total += 1
            }
        }
        return total > 0 ? Double(bad) / Double(total) : 1
    }

    private static func pixels(of image: CGImage) -> [UInt8]? {
        let width = image.width, height = image.height
        var px = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &px, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return px
    }
}

/// Fraction of pixels inside `rect` (Cocoa points on the primary screen) that
/// differ between two full-display captures.
func changedFraction(before: CGImage, after: CGImage, rect: CGRect) -> Double {
    guard before.width == after.width, before.height == after.height,
          let main = NSScreen.screens.first, before.width > 0, before.height > 0
    else { return 0 }
    let width = before.width, height = before.height
    func pixels(_ image: CGImage) -> [UInt8]? {
        var px = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(data: &px, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return px
    }
    guard let lhs = pixels(before), let rhs = pixels(after) else { return 0 }
    let scale = CGFloat(width) / main.frame.width
    let x0 = max(0, Int(rect.minX * scale)), x1 = min(width, Int(rect.maxX * scale))
    let y0 = max(0, Int((main.frame.maxY - rect.maxY) * scale))
    let y1 = min(height, Int((main.frame.maxY - rect.minY) * scale))
    guard x1 > x0, y1 > y0 else { return 0 }
    var changed = 0, total = 0
    for y in y0..<y1 {
        for x in x0..<x1 {
            let i = (y * width + x) * 4
            let delta = abs(Int(lhs[i]) - Int(rhs[i]))
                + abs(Int(lhs[i + 1]) - Int(rhs[i + 1]))
                + abs(Int(lhs[i + 2]) - Int(rhs[i + 2]))
            if delta > 24 { changed += 1 }
            total += 1
        }
    }
    return total > 0 ? Double(changed) / Double(total) : 0
}
