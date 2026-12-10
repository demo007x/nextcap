// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Trims the recorded take's movie file and writes it back out as an MP4.

import AVFoundation
import Foundation

enum RecorderVideoExportError: Error, Equatable {
    case unsupported
    case failed
    case cancelled
}

enum RecorderVideoExporter {
    /// Highest quality keeps the take's own pixel size, which is what the
    /// preview showed; a resolution preset could silently letterbox or scale.
    private static let presetNames = [AVAssetExportPresetHighestQuality,
                                      AVAssetExportPreset1920x1080,
                                      AVAssetExportPreset1280x720]

    /// AVAssetExportSession gives no async progress before macOS 15, so the
    /// export reports its own progress on a timer while the transcoder runs.
    static func export(asset: AVAsset,
                       timeRange: CMTimeRange,
                       destination: URL,
                       progress: @escaping @Sendable (Double) -> Void,
                       isCancelled: @escaping @Sendable () -> Bool) async throws -> URL {
        guard !isCancelled() else { throw RecorderVideoExportError.cancelled }
        guard let session = makeSession(asset: asset) else {
            throw RecorderVideoExportError.unsupported
        }
        // AVAssetExportSession is not Sendable but both callbacks below only
        // touch this one instance, and the transcoder serializes them.
        let box = ExportBox(session)
        // Writing beside the chosen name keeps a cancelled or failed export
        // from destroying a file the person already had.
        let staged = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).mp4")
        box.session.outputURL = staged
        box.session.outputFileType = .mp4
        box.session.timeRange = timeRange
        defer { try? FileManager.default.removeItem(at: staged) }

        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
        timer.setEventHandler {
            progress(Double(box.session.progress))
            if isCancelled() { box.session.cancelExport() }
        }
        timer.resume()

        do {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, Error>) in
                box.session.exportAsynchronously {
                    timer.setEventHandler {}
                    timer.cancel()
                    switch box.session.status {
                    case .completed:
                        continuation.resume()
                    case .cancelled:
                        continuation.resume(throwing: RecorderVideoExportError.cancelled)
                    default:
                        continuation.resume(throwing: RecorderVideoExportError.failed)
                    }
                }
            }
        } catch {
            timer.cancel()
            throw error
        }
        guard !isCancelled() else { throw RecorderVideoExportError.cancelled }
        // The save panel already confirmed replacing an existing file.
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: staged, to: destination)
        progress(1)
        return destination
    }

    private final class ExportBox: @unchecked Sendable {
        let session: AVAssetExportSession

        init(_ session: AVAssetExportSession) {
            self.session = session
        }
    }

    private static func makeSession(asset: AVAsset) -> AVAssetExportSession? {
        for preset in presetNames {
            guard let session = AVAssetExportSession(asset: asset, presetName: preset),
                  session.supportedFileTypes.contains(.mp4) else { continue }
            return session
        }
        return nil
    }
}
