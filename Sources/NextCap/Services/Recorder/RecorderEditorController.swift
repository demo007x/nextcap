// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// The recording's preview editor: loop the picked range, trim both ends, and
// export the GIF or MP4 the session was started for. The take is a temporary
// file; closing the window deletes it.

import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What the person asked the recorder to produce. The take is the same movie
/// file either way; only the export step and the editor's controls differ.
enum RecorderOutput: Equatable {
    case gif
    case video

    var fileNameExtension: String { self == .gif ? "gif" : "mp4" }

    var contentType: UTType { self == .gif ? .gif : .mpeg4Movie }
}

/// Thread-safe cancel flag the exporter reads from its own worker task.
final class RecorderExportCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

@MainActor
final class RecorderEditorModel: ObservableObject {
    /// Export formats default to the long-standing GIF.
    static let defaultOutput: RecorderOutput = .gif

    let takeURL: URL
    /// The take's own pixel canvas, so the editor can show what an export
    /// really produces before it runs.
    let pixelSize: CGSize
    /// What the save button writes. The take is the same movie either way;
    /// the person picks the container after recording, at export time.
    @Published var output: RecorderOutput = defaultOutput
    let player: AVPlayer
    private let strings: RecorderFeatureStrings
    private var boundary: Any?
    private var durationObserver: Any?
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    /// What the person asked for, which the loop boundary must honour even
    /// while the player briefly reports itself paused at the take's end.
    private var wantsPlayback = false

    @Published private(set) var duration: Double = 0
    @Published private(set) var currentTime: Double = 0
    @Published var trimStart: Double = 0
    @Published var trimEnd: Double = 0
    /// Defaults to the clearest preset: a take smaller than it keeps its own
    /// size anyway, so only large regions actually shrink.
    @Published var gifSize: RecorderGIFSize = .large
    @Published var frameRate: Int = 12
    @Published var isPlaying = false
    @Published var isExporting = false
    @Published var exportProgress: Double = 0
    @Published var errorText: String?
    let onExportFinished: (URL) -> Void
    let onClose: () -> Void
    private var cancellation: RecorderExportCancellation?

    init(takeURL: URL, pixelSize: CGSize,
         strings: RecorderFeatureStrings,
         onExportFinished: @escaping (URL) -> Void,
         onClose: @escaping () -> Void) {
        self.takeURL = takeURL
        self.pixelSize = pixelSize
        self.strings = strings
        self.onExportFinished = onExportFinished
        self.onClose = onClose
        player = AVPlayer(url: takeURL)
        player.actionAtItemEnd = .pause
        observePlayback()
        loadDuration()
    }

    /// The button follows the player instead of remembering its own state:
    /// stopping at the take's end or a stalled item must flip it back.
    private func observePlayback() {
        // KVO does not promise a thread; hop explicitly before touching
        // published state.
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) {
            [weak self] player, _ in
            let playing = player.timeControlStatus == .playing
            Task { @MainActor in self?.isPlaying = playing }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.05, preferredTimescale: 600), queue: .main) {
            [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let seconds = time.seconds
                guard seconds.isFinite else { return }
                self.currentTime = min(max(seconds, 0), self.duration)
            }
        }
    }

    var trimRange: CMTimeRange {
        let start = min(max(trimStart, 0), max(0, duration - 0.1))
        let end = min(max(trimEnd, start + 0.1), max(duration, start + 0.1))
        return CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                           duration: CMTime(seconds: max(0.1, end - start),
                                            preferredTimescale: 600))
    }

    var selectedDuration: Double {
        max(0, trimEnd - trimStart)
    }

    var frameCount: Int {
        RecorderGIFExporter.frameCount(duration: selectedDuration, frameRate: frameRate)
    }

    var outputSize: CGSize {
        output == .gif
            ? RecorderGIFExporter.outputSize(source: pixelSize, size: gifSize)
            : pixelSize
    }

    private func loadDuration() {
        let url = takeURL
        Task {
            let asset = AVURLAsset(url: url)
            let loadedAssetDuration = try? await asset.load(.duration)
            let loaded = loadedAssetDuration?.seconds ?? 0
            guard loaded.isFinite, loaded > 0 else {
                errorText = strings.exportFailed
                return
            }
            duration = loaded
            trimEnd = loaded
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
            installLoopBoundary()
        }
    }

    // MARK: - Preview

    func togglePlayback() {
        if wantsPlayback {
            wantsPlayback = false
            player.pause()
            return
        }
        let current = player.currentTime().seconds
        if current < trimStart || current >= trimEnd {
            player.seek(to: CMTime(seconds: trimStart, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
        }
        wantsPlayback = true
        player.play()
    }

    /// Keeps the looping preview inside the picked range.
    func installLoopBoundary() {
        if let boundary {
            player.removeTimeObserver(boundary)
            self.boundary = nil
        }
        guard trimEnd > trimStart else { return }
        let end = CMTime(seconds: trimEnd, preferredTimescale: 600)
        boundary = player.addBoundaryTimeObserver(forTimes: [NSValue(time: end)],
                                                  queue: .main) { [weak self] in
            // The observer fires on the main queue; hop no further.
            MainActor.assumeIsolated {
                guard let self, self.wantsPlayback else { return }
                self.player.seek(to: CMTime(seconds: self.trimStart, preferredTimescale: 600),
                                 toleranceBefore: .zero, toleranceAfter: .zero)
                // Reaching the end pauses the item; the loop must resume.
                self.player.play()
            }
        }
    }

    func trimChanged() {
        if trimEnd <= trimStart { trimEnd = min(duration, trimStart + 0.1) }
        let current = player.currentTime().seconds
        if current < trimStart || current >= trimEnd {
            player.seek(to: CMTime(seconds: trimStart, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
        }
        installLoopBoundary()
    }

    // MARK: - Export

    func beginExport(to destination: URL) {
        guard !isExporting, duration > 0 else { return }
        isExporting = true
        exportProgress = 0
        errorText = nil
        let cancellation = RecorderExportCancellation()
        self.cancellation = cancellation
        let range = trimRange
        let size = gifSize
        let rate = frameRate
        let source = AVURLAsset(url: takeURL)
        Task { [weak self] in
            guard let self else { return }
            do {
                let written: URL
                switch output {
                case .gif:
                    written = try await RecorderGIFExporter.export(
                        asset: source,
                        timeRange: range,
                        size: size,
                        frameRate: rate,
                        destination: destination,
                        progress: { value in
                            Task { @MainActor in self.exportProgress = value }
                        },
                        isCancelled: { cancellation.isCancelled })
                case .video:
                    written = try await RecorderVideoExporter.export(
                        asset: source,
                        timeRange: range,
                        destination: destination,
                        progress: { value in
                            Task { @MainActor in self.exportProgress = value }
                        },
                        isCancelled: { cancellation.isCancelled })
                }
                // A cancelled export's late completion must not reopen the
                // window state.
                guard self.cancellation === cancellation else { return }
                self.isExporting = false
                self.exportProgress = 1
                self.cancellation = nil
                self.onExportFinished(written)
            } catch {
                guard self.cancellation === cancellation else { return }
                self.isExporting = false
                self.cancellation = nil
                // The export stages its file beside the chosen name and only
                // moves it into place once complete; a cancel leaves the
                // person's chosen file untouched.
                if isCancellation(error) { return }
                self.errorText = self.strings.exportFailed
            }
        }
    }

    private func isCancellation(_ error: Error) -> Bool {
        if let gif = error as? RecorderGIFExportError, case .cancelled = gif { return true }
        if let video = error as? RecorderVideoExportError, video == .cancelled { return true }
        return false
    }

    func cancelExport() {
        cancellation?.cancel()
        isExporting = false
        cancellation = nil
        exportProgress = 0
    }

    func stopPreview() {
        wantsPlayback = false
        player.pause()
        isPlaying = false
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        statusObservation?.invalidate()
        statusObservation = nil
    }
}

/// Owns the editor window and the temporary take's lifetime.
@MainActor
final class RecorderEditorController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let takeURL: URL
    private var onClose: (() -> Void)?

    private init(takeURL: URL, onClose: (() -> Void)?) {
        self.takeURL = takeURL
        self.onClose = onClose
    }

    static func present(takeURL: URL, pixelSize: CGSize,
                        onClose: (() -> Void)? = nil) -> RecorderEditorController {
        let controller = RecorderEditorController(takeURL: takeURL, onClose: onClose)
        controller.show(pixelSize: pixelSize)
        return controller
    }

    private func show(pixelSize: CGSize) {
        let strings = FeatureStrings.recorder(L10n.shared.language)
        let model = RecorderEditorModel(
            takeURL: takeURL,
            pixelSize: pixelSize,
            strings: strings,
            onExportFinished: { [weak self] url in
                QuickToolHUD.show(icon: "checkmark.circle.fill",
                                  message: String(format: strings.savedHUDFormat,
                                                  url.lastPathComponent))
                self?.close()
            },
            onClose: { [weak self] in self?.close() })

        let view = RecorderEditorView(model: model)
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = strings.editorTitle
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 760, height: 640))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window

        // Debug hook: export with the editor's current choices without a save
        // panel, so the exported file can be checked headlessly.
        if let path = ProcessInfo.processInfo.environment["NEXTCAP_RECORD_AUTOEXPORT"],
           !path.isEmpty {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                // The headless check follows the requested extension now that
                // the format is an editor choice rather than a session one.
                if path.lowercased().hasSuffix(".mp4") { model.output = .video }
                model.beginExport(to: URL(fileURLWithPath: path))
            }
        }
    }

    func close() {
        window?.close()
    }

    /// Deletes the temporary take even if the window is still up — quitting
    /// the app takes this path instead of a window close.
    func discardTake() {
        try? FileManager.default.removeItem(at: takeURL)
    }

    /// The take existed only for this window; closing ends it.
    func windowWillClose(_ notification: Notification) {
        (notification.object as? NSWindow)?.contentViewController = nil
        window = nil
        try? FileManager.default.removeItem(at: takeURL)
        let onClose = self.onClose
        self.onClose = nil
        onClose?()
    }
}
