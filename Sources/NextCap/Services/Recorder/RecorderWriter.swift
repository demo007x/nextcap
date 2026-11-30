// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Video-only port of the original recorder writer: it stores the pixels as
// they were on screen, paced by the gap between captures, so a still screen
// costs almost nothing and every look decision stays open for export.

import AVFoundation
import CoreMedia
import VideoToolbox

/// Everything except `start()`, `beginSession()` and `finish()` runs on the
/// session's serial writer queue. `finish()` is only called once the stream
/// has been stopped and awaited, so no buffer can still be in flight.
final class RecorderWriter {

    private static let preparationQueue = DispatchQueue(
        label: "com.demo007x.nextcap.nextcap.recorder.prepare", qos: .userInitiated)

    /// Encoder discovery can wait for VideoToolbox. Keep it off the UI thread
    /// and return a fully prepared writer before any capture starts.
    static func prepare(url: URL,
                        pixelSize: CGSize,
                        frameRate: Int,
                        completion: @escaping (RecorderWriter?) -> Void) {
        preparationQueue.async {
            let writer = RecorderWriter(url: url, pixelSize: pixelSize, frameRate: frameRate)
            DispatchQueue.main.async { completion(writer) }
        }
    }

    enum AppendOutcome {
        case appended
        case notReady
        case dropped
    }

    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    /// The take's own clock: pauses are cut out of it, so the file carries
    /// only recorded time.
    let clock = RecorderPauseClock()

    private var lastVideoSample: CMSampleBuffer?
    private var lastVideoTime: CMTime = .zero
    private var started = false
    private var failed = false

    /// Frames actually written, so a recording that produced nothing can be
    /// reported as a failure instead of leaving an unplayable file behind.
    private(set) var videoFrameCount = 0

    var url: URL { writer.outputURL }

    init?(url: URL, pixelSize: CGSize, frameRate: Int) {
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return nil }
        // A take that outlives a crash is worth the extra bytes.
        writer.movieFragmentInterval = CMTime(seconds: 10, preferredTimescale: 600)

        let width = Int(pixelSize.width)
        let height = Int(pixelSize.height)
        let settings = Self.videoSettings(width: width, height: height,
                                          frameRate: frameRate, codec: .hevc)
        let resolved = writer.canApply(outputSettings: settings, forMediaType: .video)
            && Self.hevcEncodes(width: width, height: height)
            ? settings
            : Self.videoSettings(width: width, height: height,
                                 frameRate: frameRate, codec: .h264)
        guard writer.canApply(outputSettings: resolved, forMediaType: .video) else { return nil }

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: resolved)
        videoInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(videoInput) else { return nil }
        writer.add(videoInput)

        self.writer = writer
        self.videoInput = videoInput
    }

    // MARK: - Settings

    /// `canApply` accepts HEVC for sizes the encoder then rejects on the first
    /// frame, which fails the whole file. Encoding one blank frame is the only
    /// reliable test.
    static func hevcEncodes(width: Int, height: Int) -> Bool {
        var session: VTCompressionSession?
        guard VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height),
                                         codecType: kCMVideoCodecType_HEVC, encoderSpecification: nil,
                                         imageBufferAttributes: nil, compressedDataAllocator: nil,
                                         outputCallback: nil, refcon: nil,
                                         compressionSessionOut: &session) == noErr,
              let session else { return false }
        defer { VTCompressionSessionInvalidate(session) }
        var frame: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &frame) == noErr,
              let frame else { return false }
        let produced = Locked(false)
        var flags = VTEncodeInfoFlags()
        guard VTCompressionSessionEncodeFrame(session, imageBuffer: frame, presentationTimeStamp: .zero,
                                              duration: .invalid, frameProperties: nil,
                                              infoFlagsOut: &flags, outputHandler: { status, _, sample in
            produced.set(status == noErr && sample != nil)
        }) == noErr else { return false }
        guard VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) == noErr
        else { return false }
        return produced.value
    }

    private final class Locked: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Bool
        init(_ value: Bool) { stored = value }
        var value: Bool { lock.lock(); defer { lock.unlock() }; return stored }
        func set(_ value: Bool) { lock.lock(); stored = value; lock.unlock() }
    }

    private static func videoSettings(width: Int,
                                      height: Int,
                                      frameRate: Int,
                                      codec: AVVideoCodecType) -> [String: Any] {
        let bitRate = RecorderSupport.averageBitRate(width: width, height: height,
                                                     frameRate: frameRate)
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitRate,
            AVVideoExpectedSourceFrameRateKey: frameRate,
            AVVideoMaxKeyFrameIntervalDurationKey: RecorderSupport.takeKeyframeSeconds,
            // No reordering: screen content gains little and the sampler that
            // makes the GIF seeks far more smoothly without B-frames.
            AVVideoAllowFrameReorderingKey: false,
        ]
        if codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        return [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
    }

    // MARK: - Writing

    func start() -> Bool {
        writer.startWriting()
    }

    /// Pins the recording's zero to the first captured frame, so the take
    /// starts at 0:00 no matter how long the stream took to produce pixels.
    func beginSession(at time: CMTime) {
        guard !started, time.isNumeric, clock.begin(at: time.seconds) else { return }
        writer.startSession(atSourceTime: .zero)
        started = true
    }

    func pause(at time: CMTime) {
        guard time.isNumeric else { return }
        clock.pause(at: time.seconds)
    }

    func resume(at time: CMTime) {
        guard time.isNumeric else { return }
        clock.resume(at: time.seconds)
    }

    @discardableResult
    func append(_ sampleBuffer: CMSampleBuffer) -> AppendOutcome {
        guard !failed, started else { return .dropped }
        let presentation = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard presentation.isValid else { return .dropped }
        let duration = CMSampleBufferGetDuration(sampleBuffer)
        let seconds = duration.isValid && !duration.isIndefinite ? max(0, duration.seconds) : 0
        // A buffer inside a pause — or crossing its start — is dropped whole.
        guard let mapped = clock.sampleTime(start: presentation.seconds, duration: seconds)
        else { return .dropped }

        let shifted = CMTime(seconds: mapped, preferredTimescale: 600_000_000)
        // Hold the first captured image over startup latency.
        let videoTime: CMTime = videoFrameCount == 0 ? .zero : shifted
        guard videoInput.isReadyForMoreMediaData else { return .notReady }
        guard let retimed = RecorderSampleTiming.retimed(sampleBuffer, to: videoTime)
        else { return .dropped }
        guard videoInput.append(retimed) else {
            failed = true
            return .dropped
        }
        videoFrameCount += 1
        lastVideoSample = sampleBuffer
        lastVideoTime = videoTime
        return .appended
    }

    /// Closes the file. The last frame is written once more at the moment the
    /// person pressed stop, otherwise a recording that ended on a still screen
    /// would be as short as its last change instead of as long as it felt.
    func finish(at wallClockEnd: CMTime) async -> Bool {
        guard started, !failed, videoFrameCount > 0 else {
            writer.cancelWriting()
            return false
        }
        if let lastVideoSample {
            let end = max(lastVideoTime,
                          CMTime(seconds: max(0, clock.elapsed(at: wallClockEnd.seconds)),
                                 preferredTimescale: 600_000_000))
            if end > lastVideoTime, videoInput.isReadyForMoreMediaData,
               let tail = RecorderSampleTiming.retimed(lastVideoSample, to: end) {
                videoInput.append(tail)
            }
            writer.endSession(atSourceTime: end)
        }
        lastVideoSample = nil
        videoInput.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed
    }

    func cancel() {
        lastVideoSample = nil
        guard writer.status == .writing else { return }
        writer.cancelWriting()
    }
}
