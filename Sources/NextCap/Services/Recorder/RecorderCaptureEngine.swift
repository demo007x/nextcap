// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Video-only port of the original recorder's capture engine: it owns the
// ScreenCaptureKit stream and nothing else. The GIF is made from the written
// take afterwards, so no compositing happens here.

import AVFoundation
import AppKit
import ScreenCaptureKit

/// Why a recording could not start, or why one ended on its own.
enum RecorderFailure: Equatable {
    case permissionDenied
    case noContent
    case streamFailed
    case writerFailed
    case diskFull
}

protocol RecorderCaptureEngineDelegate: AnyObject {
    /// Called on the engine's own serial queue, never on the main thread.
    func captureEngine(_ engine: RecorderCaptureEngine,
                       didOutput sampleBuffer: CMSampleBuffer)
    /// The stream ended without being asked to. Delivered on the main thread.
    func captureEngine(_ engine: RecorderCaptureEngine, didStopWith failure: RecorderFailure)
}

final class RecorderCaptureEngine: NSObject {

    weak var delegate: RecorderCaptureEngineDelegate?

    private let queue = DispatchQueue(label: "com.nextcap.app.recorder.capture",
                                      qos: .userInitiated)
    private let lifecycleLock = NSLock()
    private var lifecycle = RecorderCaptureLifecycle()
    private var stream: SCStream?

    /// True while pixels are being delivered. Read from the main thread.
    var isRunning: Bool {
        lifecycleLock.withLock { lifecycle.isRunning }
    }

    // MARK: - Lifecycle

    func start(region: RecorderSupport.Region,
               frameRate: Int,
               excludedWindowNumbers: [Int],
               willStartCapture: (CMTime) -> Void,
               isCancelled: @escaping () -> Bool) async -> RecorderFailure? {
        guard lifecycleLock.withLock({ self.stream == nil }), !isCancelled() else {
            return .streamFailed
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(
                false, onScreenWindowsOnly: true)
        } catch {
            return Self.failure(for: error)
        }
        guard !isCancelled() else { return .streamFailed }

        guard let prepared = Self.prepare(for: region,
                                          in: content,
                                          excluding: excludedWindowNumbers)
        else { return .noContent }

        let configuration = SCStreamConfiguration()
        configuration.width = Int(region.pixelRect.width)
        configuration.height = Int(region.pixelRect.height)
        configuration.minimumFrameInterval = CMTime(value: 1,
                                                    timescale: CMTimeScale(frameRate))
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        // An isolated window keeps the output dimensions chosen when the
        // recording starts; scaling makes later resizes follow instead of
        // leaving an empty frame.
        configuration.scalesToFit = !prepared.cropsDisplay
        configuration.preservesAspectRatio = true
        configuration.captureResolution = .best
        // The GIF is a picture format the system pointer would only clutter.
        configuration.showsCursor = true
        configuration.shouldBeOpaque = true
        // Shadows belong to the desktop, not to the thing being recorded.
        configuration.ignoreShadowsDisplay = true
        configuration.ignoreShadowsSingleWindow = true
        if prepared.cropsDisplay {
            configuration.sourceRect = Self.sourceRect(for: region)
        }

        let stream = SCStream(filter: prepared.filter, configuration: configuration, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            guard !isCancelled() else { return .streamFailed }
            let willStart = lifecycleLock.withLock { () -> Bool in
                guard self.stream == nil, lifecycle.beginStart() else { return false }
                self.stream = stream
                return true
            }
            guard willStart else { return .streamFailed }
            willStartCapture(CMClockGetTime(CMClockGetHostTimeClock()))
            try await stream.startCapture()
        } catch {
            let failure = Self.failure(for: error)
            lifecycleLock.withLock {
                lifecycle.stop()
                if self.stream === stream { self.stream = nil }
            }
            await stopAndDrain(stream)
            return failure
        }

        if isCancelled() {
            lifecycleLock.withLock {
                lifecycle.stop()
                if self.stream === stream { self.stream = nil }
            }
            await stopAndDrain(stream)
            return .streamFailed
        }

        let didStart = lifecycleLock.withLock { () -> Bool in
            guard self.stream === stream, lifecycle.didStart() else { return false }
            return true
        }
        guard didStart else {
            await stopAndDrain(stream)
            return .streamFailed
        }
        return nil
    }

    /// Stops the stream and waits for it, so the writer can finish knowing no
    /// further buffer is on its way.
    func stop() async {
        let stream = lifecycleLock.withLock { () -> SCStream? in
            lifecycle.stop()
            let stream = self.stream
            self.stream = nil
            return stream
        }
        if let stream { try? await stream.stopCapture() }
        // A callback may already have passed its lifecycle check. Draining its
        // serial queue makes it reach the writer before finalization.
        queue.sync {}
    }

    private func stopAndDrain(_ stream: SCStream) async {
        try? await stream.stopCapture()
        queue.sync {}
    }

    // MARK: - Filter

    /// Which filter to record with, and whether the pixels come from the
    /// display (cropped to the region) or from one isolated window.
    private struct PreparedCapture {
        let filter: SCContentFilter
        let cropsDisplay: Bool
    }

    private static func prepare(for region: RecorderSupport.Region,
                                in content: SCShareableContent,
                                excluding windowNumbers: [Int]) -> PreparedCapture? {
        let display = content.displays.first { $0.displayID == region.displayID }
        if let windowID = region.windowID,
           let window = content.windows.first(where: { $0.windowID == windowID }) {
            // 录窗口时按窗口矩形去裁显示器画面：盖在窗口上的东西（划词工具条、
            // 通知、键帽）也是这次录制的一部分。只在该窗口完整落在这一块屏幕里时
            // 这么做——跨屏或有一半在屏外时，裁切会丢内容，退回只取该窗口。
            if let display, RecorderSupport.windowFitsDisplay(window: window.frame,
                                                              display: display.frame),
               let filter = displayFilter(display: display, in: content,
                                          excluding: windowNumbers) {
                return PreparedCapture(filter: filter, cropsDisplay: true)
            }
            return PreparedCapture(filter: SCContentFilter(desktopIndependentWindow: window),
                                   cropsDisplay: false)
        }
        guard let display,
              let filter = displayFilter(display: display, in: content,
                                         excluding: windowNumbers)
        else { return nil }
        return PreparedCapture(filter: filter, cropsDisplay: true)
    }

    /// The display's composition without this app's own chrome.
    private static func displayFilter(display: SCDisplay,
                                      in content: SCShareableContent,
                                      excluding windowNumbers: [Int]) -> SCContentFilter? {
        let excluded = Set(windowNumbers.map { CGWindowID($0) })
        let ownPID = NSRunningApplication.current.processIdentifier
        let ownWindows = content.windows.filter { $0.owningApplication?.processID == ownPID }
        guard let ownApplication = content.applications.first(where: { $0.processID == ownPID })
                ?? ownWindows.compactMap(\.owningApplication).first else { return nil }
        let exceptedIDs = RecorderSupport.exceptedOwnWindowIDs(
            ownWindowIDs: Set(ownWindows.map(\.windowID)),
            protectedWindowIDs: excluded
        )
        let ordinaryWindows = ownWindows.filter { exceptedIDs.contains($0.windowID) }
        return SCContentFilter(display: display,
                               excludingApplications: [ownApplication],
                               exceptingWindows: ordinaryWindows)
    }

    /// The recorded area inside the display, in points with a top-left origin,
    /// which is the space ScreenCaptureKit reads `sourceRect` in.
    private static func sourceRect(for region: RecorderSupport.Region) -> CGRect {
        let scale = region.scale > 0 ? region.scale : 1
        return CGRect(x: region.pixelRect.origin.x / scale,
                      y: region.pixelRect.origin.y / scale,
                      width: region.pixelRect.width / scale,
                      height: region.pixelRect.height / scale)
    }

    // MARK: - Errors

    private static func failure(for error: Error) -> RecorderFailure {
        let nsError = error as NSError
        guard nsError.domain == SCStreamErrorDomain,
              let code = SCStreamError.Code(rawValue: nsError.code)
        else { return .streamFailed }
        switch code {
        case .userDeclined:
            return .permissionDenied
        case .noWindowList, .noDisplayList, .noCaptureSource:
            return .noContent
        default:
            return .streamFailed
        }
    }
}

// MARK: - Stream callbacks

extension RecorderCaptureEngine: SCStreamOutput {
    func stream(_ stream: SCStream,
                didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen,
              lifecycleLock.withLock({
                  lifecycle.acceptsSamples && self.stream === stream
              }),
              CMSampleBufferIsValid(sampleBuffer),
              let clock = stream.synchronizationClock
        else { return }
        guard Self.carriesPixels(sampleBuffer) else { return }
        guard let synchronized = RecorderSampleTiming.converted(
            sampleBuffer, from: clock, to: CMClockGetHostTimeClock())
        else { return }
        delegate?.captureEngine(self, didOutput: synchronized)
    }

    /// A screen buffer only counts when the display actually changed and the
    /// buffer really carries an image. Appending an idle or blank frame would
    /// fault the writer, and the take is written at a variable rate on
    /// purpose, so a still screen costs nothing.
    private static func carriesPixels(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard CMSampleBufferGetImageBuffer(sampleBuffer) != nil else { return false }
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
            let raw = attachments.first?[.status] as? Int,
            let status = SCFrameStatus(rawValue: raw)
        else { return false }
        return status == .complete || status == .started
    }
}

extension RecorderCaptureEngine: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let shouldReport = lifecycleLock.withLock { () -> Bool in
            guard lifecycle.acceptsSamples, self.stream === stream else { return false }
            lifecycle.stop()
            self.stream = nil
            return true
        }
        guard shouldReport else { return }
        let failure = Self.failure(for: error)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delegate?.captureEngine(self, didStopWith: failure)
        }
    }
}
