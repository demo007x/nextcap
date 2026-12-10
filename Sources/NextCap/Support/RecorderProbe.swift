// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// End-to-end check of the recording pieces this build keeps: a window this
// process owns is recorded through the real engine and writer, the take is
// exported to GIF, and the GIF is read back to prove it moves, loops, and has
// the expected canvas and frame count. Debug hook only.

import AVFoundation
import AppKit
import CoreGraphics
import ImageIO

@MainActor
enum RecorderProbe {
    static func run() {
        setbuf(stdout, nil)
        Task {
            await runAsync()
        }
    }

    private static func runAsync() async {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            print("REC no screen"); exit(2)
        }
        let scale = screen.backingScaleFactor
        let windowSize = CGSize(width: 960, height: 600)
        let windowFrame = NSRect(x: screen.frame.minX + 240, y: screen.frame.minY + 240,
                                 width: windowSize.width, height: windowSize.height)
        let window = NSWindow(contentRect: windowFrame,
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .floating
        window.isReleasedWhenClosed = false
        let page = ProbeAnimationView(frame: NSRect(origin: .zero, size: windowSize))
        window.contentView = page
        window.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 400_000_000)

        let displayPixels = CGRect(x: 0, y: 0,
                                   width: screen.frame.width * scale,
                                   height: screen.frame.height * scale)
        let pixelRect = ScreenshotSupport.imagePixelRect(
            fromView: ScreenshotSupport.flippedViewRect(fromCocoa: windowFrame,
                                                        screenFrame: screen.frame),
            viewSize: screen.frame.size,
            imageSize: displayPixels.size)
        let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let region = RecorderSupport.Region(
            displayID: screenNumber?.uint32Value ?? 0,
            windowID: nil,
            pixelRect: RecorderSupport.snappedPixelRect(pixelRect, in: displayPixels),
            anchorRect: windowFrame,
            scale: scale)
        print("REC region px=\(region.pixelRect)")

        let takeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("recorder-probe-\(UUID().uuidString).mov")
        guard let writer = RecorderWriter(url: takeURL, pixelSize: region.pixelSize, frameRate: 30),
              writer.start() else {
            print("REC writer unavailable"); exit(3)
        }
        let session = ProbeSession(writer: writer)
        let started = await session.engine.start(
            region: region,
            frameRate: 30,
            excludedWindowNumbers: [],
            willStartCapture: { writer.beginSession(at: $0) },
            isCancelled: { false })
        if let started {
            print("REC engine failed \(started)"); exit(4)
        }
        // One recorded second, one paused second, one more recorded second:
        // the take must carry two seconds, not three.
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        writer.pause(at: CMClockGetTime(CMClockGetHostTimeClock()))
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        writer.resume(at: CMClockGetTime(CMClockGetHostTimeClock()))
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        await session.engine.stop()
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        let finished = await writer.finish(at: end)
        print("REC finished=\(finished) frames=\(writer.videoFrameCount)")
        guard finished else { exit(5) }

        let gifURL = URL(fileURLWithPath: "/tmp/probe-record.gif")
        try? FileManager.default.removeItem(at: gifURL)
        let range = CMTimeRange(start: CMTime(seconds: 0.2, preferredTimescale: 600),
                                duration: CMTime(seconds: 1.8, preferredTimescale: 600))
        do {
            _ = try await RecorderGIFExporter.export(
                asset: AVURLAsset(url: takeURL),
                timeRange: range,
                size: .medium,
                frameRate: 12,
                destination: gifURL,
                progress: { _ in },
                isCancelled: { false })
        } catch {
            print("REC export failed \(error)"); exit(6)
        }
        // A take larger than the preset is capped at its long edge.
        check(gifURL: gifURL, expectedFrames: 21,
              longEdge: min(RecorderGIFSize.medium.longEdge, windowSize.width))

        // The trim range is what the editor's handles map to: a shorter range
        // samples fewer frames from the same take.
        let trimmed = URL(fileURLWithPath: "/tmp/probe-record-trim.gif")
        try? FileManager.default.removeItem(at: trimmed)
        let shortRange = CMTimeRange(start: CMTime(seconds: 0.2, preferredTimescale: 600),
                                     duration: CMTime(seconds: 0.6, preferredTimescale: 600))
        do {
            _ = try await RecorderGIFExporter.export(
                asset: AVURLAsset(url: takeURL),
                timeRange: shortRange,
                size: .small,
                frameRate: 12,
                destination: trimmed,
                progress: { _ in },
                isCancelled: { false })
        } catch {
            print("REC trim export failed \(error)"); exit(6)
        }
        let trimSource = CGImageSourceCreateWithURL(trimmed as CFURL, nil)
        let trimFrames = trimSource.map { CGImageSourceGetCount($0) } ?? -1
        print("REC trim frames=\(trimFrames) expected=7")
        if trimFrames != 7 { print("REC RESULT MISMATCH"); exit(9) }
        try? FileManager.default.removeItem(at: trimmed)

        // The video path exports the same trimmed range as an MP4; read it
        // back to prove the container, duration and canvas survived.
        let videoURL = URL(fileURLWithPath: "/tmp/probe-record.mp4")
        try? FileManager.default.removeItem(at: videoURL)
        do {
            _ = try await RecorderVideoExporter.export(
                asset: AVURLAsset(url: takeURL),
                timeRange: shortRange,
                destination: videoURL,
                progress: { _ in },
                isCancelled: { false })
        } catch {
            print("REC video export failed \(error)"); exit(6)
        }
        let videoAsset = AVURLAsset(url: videoURL)
        let videoTracks = (try? await videoAsset.loadTracks(withMediaType: .video)) ?? []
        let videoDuration = (try? await videoAsset.load(.duration).seconds) ?? 0
        let videoSize = (try? await videoTracks.first?.load(.naturalSize)) ?? .zero
        print("REC video tracks=\(videoTracks.count) duration=\(videoDuration) size=\(videoSize)")
        let videoOK = videoTracks.count == 1
            && (0.4...0.9).contains(videoDuration)
            && Int(videoSize.width) == Int(region.pixelSize.width)
            && Int(videoSize.height) == Int(region.pixelSize.height)
        if !videoOK { print("REC RESULT MISMATCH"); exit(9) }
        try? FileManager.default.removeItem(at: videoURL)

        // Paused time is cut out of the take's own clock.
        let takeDuration = (try? await AVURLAsset(url: takeURL).load(.duration).seconds) ?? 0
        print("REC pause duration=\(takeDuration) expected≈2.0")
        if !(1.7...2.4).contains(takeDuration) { print("REC RESULT MISMATCH"); exit(9) }
        try? FileManager.default.removeItem(at: takeURL)
        exit(0)
    }

    private static func check(gifURL: URL, expectedFrames: Int, longEdge: CGFloat) {
        guard let source = CGImageSourceCreateWithURL(gifURL as CFURL, nil) else {
            print("REC CHECK gif unreadable"); exit(7)
        }
        let count = CGImageSourceGetCount(source)
        let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let loop = gif?[kCGImagePropertyGIFLoopCount] as? Int ?? -1
        guard let first = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            print("REC CHECK no first frame"); exit(8)
        }
        let last = CGImageSourceCreateImageAtIndex(source, max(0, count - 1), nil)
        print("REC CHECK frames=\(count) expected=\(expectedFrames) loop=\(loop) size=\(first.width)x\(first.height)")

        let canvasOK = count == expectedFrames
            && max(first.width, first.height) == Int(longEdge)
            && first.width % 2 == 0 && first.height % 2 == 0
            && loop == 0
        let moved = last.map { framesDiffer(first, $0) } ?? false
        print("REC CHECK canvas=\(canvasOK) moves=\(moved)")
        if canvasOK && moved {
            print("REC RESULT MATCH")
        } else {
            print("REC RESULT MISMATCH"); exit(9)
        }
    }

    /// Both frames at 160×100 grayscale; the moving square and its counter
    /// are well past the noise floor at that size.
    private static func framesDiffer(_ a: CGImage, _ b: CGImage) -> Bool {
        guard let first = thumb(a), let second = thumb(b) else { return false }
        var changed = 0
        for index in 0..<first.count where abs(Int(first[index]) - Int(second[index])) > 10 {
            changed += 1
        }
        return changed > 40
    }

    private static func thumb(_ image: CGImage) -> [UInt8]? {
        let width = 160, height = 100
        var data = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(data: &data, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return data
    }
}

private final class ProbeSession: NSObject, RecorderCaptureEngineDelegate {
    let writer: RecorderWriter
    let engine = RecorderCaptureEngine()

    init(writer: RecorderWriter) {
        self.writer = writer
        super.init()
        engine.delegate = self
    }

    func captureEngine(_ engine: RecorderCaptureEngine, didOutput sampleBuffer: CMSampleBuffer) {
        writer.append(sampleBuffer)
    }

    func captureEngine(_ engine: RecorderCaptureEngine, didStopWith failure: RecorderFailure) {
        print("REC engine stopped \(failure)")
    }
}

/// A square circling the window on a timer; every frame differs.
private final class ProbeAnimationView: NSView {
    private var phase: CGFloat = 0
    private var timer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.phase += 0.06
                self?.needsDisplay = true
            }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        let x = bounds.midX + cos(phase) * 90 - 24
        let y = bounds.midY + sin(phase * 1.3) * 50 - 24
        NSColor.systemBlue.setFill()
        NSBezierPath(roundedRect: CGRect(x: x, y: y, width: 48, height: 48),
                     xRadius: 8, yRadius: 8).fill()
        let text = "REC \(Int(phase * 10))" as NSString
        text.draw(at: CGPoint(x: 10, y: 10),
                  withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 22, weight: .bold),
                                   .foregroundColor: NSColor.black])
    }
}
