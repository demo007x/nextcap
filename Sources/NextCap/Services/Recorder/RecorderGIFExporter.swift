// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Samples the recorded take into a GIF: even ticks at the chosen rate, one
// scaled picture per tick, written by the chunked ImageIO writer.

import Accelerate
import AVFoundation
import CoreVideo
import Foundation

enum RecorderGIFSize: String, CaseIterable, Identifiable {
    case small, medium, large

    var id: String { rawValue }

    /// The GIF's longest side in pixels. A take smaller than the preset keeps
    /// its own size; these only cap how far a large region may shrink.
    var longEdge: CGFloat {
        switch self {
        case .small: return 540
        case .medium: return 800
        case .large: return 1200
        }
    }
}

enum RecorderGIFExportError: Error {
    case noVideo
    case readerFailed
    case writerFailed
    case cancelled
    case empty
}

enum RecorderGIFExporter {
    static let frameRates = [8, 12, 15]

    /// Longest side inside the preset, aspect kept, both axes even — GIF
    /// encoders and the delta pictures behave best on whole even canvases.
    static func outputSize(source: CGSize, size: RecorderGIFSize) -> CGSize {
        guard source.width > 0, source.height > 0, source.width.isFinite, source.height.isFinite else {
            return CGSize(width: 2, height: 2)
        }
        let longest = max(source.width, source.height)
        let scale = min(1, size.longEdge / longest)
        return RecorderSupport.evenSize(CGSize(width: max(2, source.width * scale),
                                               height: max(2, source.height * scale)))
    }

    static func frameCount(duration: Double, frameRate: Int) -> Int {
        guard duration.isFinite, duration > 0, frameRate > 0 else { return 0 }
        return max(1, Int((duration * Double(frameRate)).rounded(.down)))
    }

    /// Reads the chosen range at its own variable rate, then lays it on even
    /// ticks: a tick repeats the picture that was on screen at that moment.
    static func export(asset: AVURLAsset,
                       timeRange: CMTimeRange,
                       size: RecorderGIFSize,
                       frameRate: Int,
                       destination: URL,
                       progress: @escaping @Sendable (Double) -> Void,
                       isCancelled: @escaping @Sendable () -> Bool) async throws -> URL {
        guard frameRates.contains(frameRate) else { throw RecorderGIFExportError.writerFailed }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw RecorderGIFExportError.noVideo
        }
        let natural: CGSize
        let assetSeconds: Double
        do {
            natural = try await track.load(.naturalSize)
            let loadedDuration = try await asset.load(.duration)
            assetSeconds = loadedDuration.seconds
        } catch {
            throw RecorderGIFExportError.noVideo
        }
        guard natural.width > 0, natural.height > 0 else { throw RecorderGIFExportError.noVideo }

        return try await Task.detached(priority: .userInitiated) {
            try exportSynchronously(asset: asset,
                                    track: track,
                                    naturalSize: natural,
                                    assetSeconds: assetSeconds,
                                    timeRange: timeRange,
                                    size: size,
                                    frameRate: frameRate,
                                    destination: destination,
                                    progress: progress,
                                    isCancelled: isCancelled)
        }.value
    }

    private static func exportSynchronously(asset: AVURLAsset,
                                            track: AVAssetTrack,
                                            naturalSize natural: CGSize,
                                            assetSeconds: Double,
                                            timeRange: CMTimeRange,
                                            size: RecorderGIFSize,
                                            frameRate: Int,
                                            destination: URL,
                                            progress: @Sendable (Double) -> Void,
                                            isCancelled: @Sendable () -> Bool) throws -> URL {
        let canvas = outputSize(source: natural, size: size)

        // The GIF is written in a private scratch folder and only moved to the
        // chosen name once it is complete, so a cancelled export never leaves
        // a half file where the person looked.
        let workspace = try RecorderGIFWorkspace()
        defer { workspace.discard() }

        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String:
                                Int(kCVPixelFormatType_32BGRA)])
        output.alwaysCopiesSampleData = false
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = timeRange
        guard reader.canAdd(output) else { throw RecorderGIFExportError.readerFailed }
        reader.add(output)
        guard reader.startReading() else { throw RecorderGIFExportError.readerFailed }

        let writer = try RecorderGIFWriter(url: workspace.fileURL, fps: frameRate)
        let startSeconds = timeRange.start.seconds
        let duration = timeRange.duration.isNumeric
            ? timeRange.duration.seconds
            : assetSeconds - startSeconds
        let targetFrames = frameCount(duration: duration, frameRate: frameRate)
        let interval = 1 / Double(frameRate)
        let scaler = FrameScaler()
        var nextTick = 0.0
        var appended = 0
        var lastImage: CGImage?

        defer { reader.cancelReading() }

        while reader.status == .reading, appended < targetFrames {
            if isCancelled() { throw RecorderGIFExportError.cancelled }
            guard let sample = output.copyNextSampleBuffer() else { break }
            let presentation = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if let buffer = CMSampleBufferGetImageBuffer(sample),
               let scaled = scaler.scaled(buffer, to: canvas) {
                lastImage = scaled
            }
            guard let image = lastImage else { continue }
            let relative = max(0, presentation - startSeconds)
            while nextTick <= relative, appended < targetFrames {
                if isCancelled() { throw RecorderGIFExportError.cancelled }
                try writer.append(image)
                appended += 1
                nextTick += interval
                progress(Double(appended) / Double(targetFrames))
            }
        }
        if reader.status == .failed { throw RecorderGIFExportError.readerFailed }
        // The tail holds the last picture for however long the person kept
        // recording without changing the screen.
        if let image = lastImage {
            while appended < targetFrames {
                if isCancelled() { throw RecorderGIFExportError.cancelled }
                try writer.append(image)
                appended += 1
                progress(Double(appended) / Double(targetFrames))
            }
        }
        guard appended > 0, lastImage != nil else { throw RecorderGIFExportError.empty }
        try writer.finish()
        // The save panel already confirmed replacing an existing file.
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: workspace.fileURL, to: destination)
        return destination
    }

    /// Resamples straight from the decoder's buffer to the output canvas.
    /// vImage's high-quality resampling is a sharpening Lanczos-style filter,
    /// which is what keeps small text legible after a downscale; Core
    /// Graphics' bilinear high setting visibly softens it.
    private final class FrameScaler {
        private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

        func scaled(_ buffer: CVPixelBuffer, to size: CGSize) -> CGImage? {
            let width = Int(size.width)
            let height = Int(size.height)
            guard width > 0, height > 0 else { return nil }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
            let sourceWidth = CVPixelBufferGetWidth(buffer)
            let sourceHeight = CVPixelBufferGetHeight(buffer)
            guard sourceWidth > 0, sourceHeight > 0 else { return nil }
            let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
            // Same size in and out: hand the pixels over untouched. Any
            // resampler would only soften a picture that already is right.
            if sourceWidth == width, sourceHeight == height {
                return image(from: base, rowBytes: rowBytes, width: width, height: height)
            }

            var plane = vImage_Buffer(data: base,
                                      height: vImagePixelCount(sourceHeight),
                                      width: vImagePixelCount(sourceWidth),
                                      rowBytes: rowBytes)
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let produced = pixels.withUnsafeMutableBytes { raw -> Bool in
                guard let address = raw.baseAddress else { return false }
                var destination = vImage_Buffer(data: address,
                                                height: vImagePixelCount(height),
                                                width: vImagePixelCount(width),
                                                rowBytes: width * 4)
                return vImageScale_ARGB8888(&plane, &destination, nil,
                                            vImage_Flags(kvImageHighQualityResampling))
                    == kvImageNoError
            }
            guard produced else { return nil }
            return pixels.withUnsafeBytes { raw in
                image(from: raw.baseAddress, rowBytes: width * 4, width: width, height: height)
            }
        }

        private func image(from bytes: UnsafeRawPointer?,
                           rowBytes: Int, width: Int, height: Int) -> CGImage? {
            guard let bytes else { return nil }
            let data = Data(bytes: bytes, count: rowBytes * height)
            guard let provider = CGDataProvider(data: data as CFData) else { return nil }
            return CGImage(width: width, height: height,
                           bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                           space: colorSpace,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                                                    | CGBitmapInfo.byteOrder32Little.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: true,
                           intent: .defaultIntent)
        }
    }
}
