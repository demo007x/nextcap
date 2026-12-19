// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// The recording session: the region the person picked is recorded to a
// temporary take, with a floating pill timing it and one stop control. The
// take then opens in the preview editor, and is deleted when that closes.

import AppKit
import AVFoundation
import Combine
import os.log

/// The stream callback and the writer run on the capture queue; this small
/// object is what that queue talks to, so the main-actor service never
/// handles a sample buffer.
private final class RecorderTakeSession: NSObject, RecorderCaptureEngineDelegate {
    let writer: RecorderWriter
    let engine = RecorderCaptureEngine()
    var onFailure: (@Sendable (RecorderFailure) -> Void)?

    init(writer: RecorderWriter) {
        self.writer = writer
        super.init()
        engine.delegate = self
    }

    func captureEngine(_ engine: RecorderCaptureEngine, didOutput sampleBuffer: CMSampleBuffer) {
        writer.append(sampleBuffer)
    }

    func captureEngine(_ engine: RecorderCaptureEngine, didStopWith failure: RecorderFailure) {
        onFailure?(failure)
    }
}

@MainActor
final class ScreenRecorderService: ObservableObject {
    static let shared = ScreenRecorderService()

    /// Long enough for a walkthrough, short enough that a GIF stays shareable.
    static let maximumDuration: Double = 60
    private static let takeFrameRate = 30

    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "NextCap",
                                    category: "recorder")
    private var starting = false
    private var indicator: RecorderIndicator?
    private var clickHighlight: RecorderClickHighlight?
    private var pendingRegion: RecorderSupport.Region?
    private var countdownTimer: Timer?
    private var countdownRemaining = 0
    private var session: RecorderTakeSession?
    private var takeURL: URL?
    private var takePixelSize: CGSize = .zero
    private var activeRegion: RecorderSupport.Region?
    private var selectionAudio: RecorderSelectionAudioOptions?
    /// The still the selection dim showed, kept for restart and for the
    /// guide's mask.
    private var selectionBackdrop: CGImage?
    private var ticker: Timer?
    private var escapes: [Any] = []
    private var editor: RecorderEditorController?

    private init() {}

    var hasActiveCapture: Bool {
        isRecording || starting || editor != nil
    }

    private var strings: RecorderFeatureStrings {
        FeatureStrings.recorder(L10n.shared.language)
    }

    // MARK: - Entry

    /// The menu item and the optional shortcut share this toggle: one press
    /// starts the picker, the next stops the take. The export format is chosen
    /// later in the editor; the take is the same movie either way.
    func toggle() {
        if isRecording || starting {
            stop()
            return
        }
        guard editor == nil else { return }
        ScreenCaptureService.shared.capture(initial: .recording)
    }

    /// Called by the chooser before it opens and once more on confirm.
    func prepareForSelection() -> Bool {
        guard AppFeature.screenRecorder.isAvailable, !isRecording, !starting else { return false }
        guard Permissions.shared.screenRecording else {
            Permissions.shared.requestScreenRecording()
            return false
        }
        return hasRoomForTake()
    }

    /// Neither output carries sound, so the audio options are ignored.
    ///
    /// The selection hands the dim over to the region guide inside the same
    /// call that ends it, then a countdown runs before any pixels are taken:
    /// a breath to put the window where it belongs. Esc (or the recording's
    /// own stop) cancels while it counts.
    @discardableResult
    func record(_ region: RecorderSupport.Region,
                audioOptions: RecorderSelectionAudioOptions,
                backdrop: CGImage? = nil) -> Bool {
        guard prepareForSelection() else { return false }
        starting = true
        pendingRegion = region
        activeRegion = region
        selectionAudio = audioOptions
        // A restart re-shows the guide; the same frozen still keeps the
        // masked area continuous across it too.
        selectionBackdrop = backdrop
        let indicator = RecorderIndicator(
            onPause: { [weak self] in self?.togglePause() },
            onRestart: { [weak self] in self?.restart() },
            onStop: { [weak self] in self?.stop() },
            onDiscard: { [weak self] in self?.discard() })
        indicator.showRegionGuide(for: region, backdrop: backdrop)
        self.indicator = indicator
        installEscapeHandlers()
        startCountdown()
        return true
    }

    private func startCountdown() {
        countdownRemaining = ScreenshotSupport.sanitizedDelay(
            UserDefaults.standard.integer(forKey: DefaultsKey.recorderCountdown))
        tickCountdown()
    }

    private func tickCountdown() {
        guard starting, countdownRemaining > 0 else {
            beginTake()
            return
        }
        QuickToolHUD.showCountdown(countdownRemaining)
        countdownRemaining -= 1
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.tickCountdown() }
        }
    }

    private func beginTake() {
        guard starting, let region = pendingRegion else { return }
        countdownTimer = nil
        // A take left behind by a crash has no owner; clear the folder before
        // the next one lands in it.
        sweepTakeFiles()
        let url = makeTakeURL()
        takeURL = url
        takePixelSize = region.pixelSize
        // The pill appears with the first captured frame, so its timer starts
        // at 0:00 even though the region guide was already up for the count.
        indicator?.show(for: region,
                        tooltip: strings.indicatorTooltip,
                        pauseTooltip: strings.pauseButton,
                        resumeTooltip: strings.resumeButton,
                        restartTooltip: strings.startButton,
                        stopTooltip: strings.stopButton,
                        discardTooltip: strings.discardButton)
        // 点击反馈要在录制流启动前就上屏：SCK 启动时才把本应用的普通窗口列进
        // 保留名单，之后再创建的窗口不会出现在画面里。
        let highlight = RecorderClickHighlight()
        highlight.show(over: region) { [weak self] in
            guard let self else { return false }
            return self.isRecording && !self.isPaused
        }
        clickHighlight = highlight
        RecorderWriter.prepare(url: url, pixelSize: region.pixelSize,
                               frameRate: Self.takeFrameRate) { [weak self] writer in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.startRecording(region: region, writer: writer)
            }
        }
    }

    private func startRecording(region: RecorderSupport.Region, writer: RecorderWriter?) async {
        guard starting, let writer else {
            discardStart()
            return
        }
        guard writer.start() else {
            writer.cancel()
            failStart()
            return
        }
        let session = RecorderTakeSession(writer: writer)
        session.onFailure = { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        let started = await session.engine.start(
            region: region,
            frameRate: Self.takeFrameRate,
            excludedWindowNumbers: indicator?.excludedWindowNumbers ?? [],
            willStartCapture: { writer.beginSession(at: $0) },
            isCancelled: { false })
        if let failure = started {
            Self.log.error("engine start failed: \(String(describing: failure), privacy: .public)")
            writer.cancel()
            failStart()
            return
        }
        self.session = session
        starting = false
        pendingRegion = nil
        isPaused = false
        isRecording = true
        Self.log.info("recording started px=\(region.pixelRect.width)x\(region.pixelRect.height)")
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard isRecording, let session else { return }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        // The take's own clock already has every pause cut out of it.
        let elapsed = session.writer.clock.elapsed(at: now.seconds)
        indicator?.update(elapsed: Self.time(elapsed))
        if elapsed >= Self.maximumDuration { stop() }
    }

    /// Pause keeps the stream running and drops its samples, so resuming is
    /// instant and the file carries only recorded time.
    func togglePause() {
        guard isRecording, let writer = session?.writer else { return }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        if writer.clock.isPaused {
            writer.resume(at: now)
            isPaused = false
            tick()
        } else {
            writer.pause(at: now)
            isPaused = true
        }
        indicator?.update(paused: writer.clock.isPaused)
    }

    // MARK: - Ending a take

    /// Stop keeps the pixels and opens the editor.
    func stop() {
        endTake(keepingTake: true)
    }

    /// The pill's trash: end the recording and throw the pixels away.
    func discard() {
        endTake(keepingTake: false)
    }

    /// Start over on the same region: the current pixels are dropped and the
    /// countdown runs again.
    func restart() {
        guard isRecording, let region = activeRegion else { return }
        let audio = selectionAudio ?? RecorderSelectionAudioOptions()
        endTake(keepingTake: false) { [weak self] in
            self?.record(region, audioOptions: audio, backdrop: self?.selectionBackdrop)
        }
    }

    private func endTake(keepingTake: Bool, then next: (() -> Void)? = nil) {
        guard isRecording else {
            if starting { discardStart() }
            return
        }
        isRecording = false
        isPaused = false
        ticker?.invalidate()
        ticker = nil
        countdownTimer?.invalidate()
        countdownTimer = nil
        pendingRegion = nil
        activeRegion = nil
        removeEscapeHandlers()
        indicator?.hide()
        indicator = nil
        clickHighlight?.hide()
        clickHighlight = nil
        let session = self.session
        self.session = nil
        let url = takeURL
        let pixelSize = takePixelSize
        takeURL = nil
        Task {
            await session?.engine.stop()
            if keepingTake {
                let end = CMClockGetTime(CMClockGetHostTimeClock())
                let finished = await session?.writer.finish(at: end) ?? false
                await MainActor.run {
                    self.finishTake(finished: finished, url: url, pixelSize: pixelSize)
                    next?()
                }
            } else {
                session?.writer.cancel()
                if let url { try? FileManager.default.removeItem(at: url) }
                await MainActor.run { next?() }
            }
        }
    }

    private func finishTake(finished: Bool, url: URL?, pixelSize: CGSize) {
        Self.log.info("take finished=\(finished) url=\(url?.lastPathComponent ?? "nil", privacy: .public)")
        guard finished, let url else {
            if let url { try? FileManager.default.removeItem(at: url) }
            QuickToolHUD.show(icon: "record.circle", message: strings.recordFailed)
            return
        }
        editor = RecorderEditorController.present(takeURL: url, pixelSize: pixelSize) { [weak self] in
            self?.editor = nil
        }
    }

    /// The recording never started: undo the indicator and the temp file.
    private func failStart() {
        starting = false
        pendingRegion = nil
        countdownTimer?.invalidate()
        countdownTimer = nil
        indicator?.hide()
        indicator = nil
        clickHighlight?.hide()
        clickHighlight = nil
        if let url = takeURL { try? FileManager.default.removeItem(at: url) }
        takeURL = nil
        QuickToolHUD.show(icon: "record.circle", message: strings.recordFailed)
    }

    /// The chooser was dismissed between picking a region and pixels arriving.
    private func discardStart() {
        guard starting else { return }
        starting = false
        pendingRegion = nil
        activeRegion = nil
        countdownTimer?.invalidate()
        countdownTimer = nil
        removeEscapeHandlers()
        indicator?.hide()
        indicator = nil
        clickHighlight?.hide()
        clickHighlight = nil
        if let url = takeURL { try? FileManager.default.removeItem(at: url) }
        takeURL = nil
    }

    /// Quitting mid-take discards it: there is nothing left to edit once the
    /// process goes away, and an orphaned file would sit in the temp folder.
    func suspend() {
        selectionBackdrop = nil
        editor?.discardTake()
        editor = nil
        guard isRecording else {
            discardStart()
            return
        }
        isRecording = false
        isPaused = false
        ticker?.invalidate()
        ticker = nil
        countdownTimer?.invalidate()
        countdownTimer = nil
        pendingRegion = nil
        activeRegion = nil
        removeEscapeHandlers()
        indicator?.hide()
        indicator = nil
        clickHighlight?.hide()
        clickHighlight = nil
        let session = self.session
        self.session = nil
        let url = takeURL
        takeURL = nil
        Task {
            await session?.engine.stop()
            session?.writer.cancel()
            if let url { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// A take left behind by a crash or a forced quit has no window that owns
    /// it anymore; launch clears the folder before anything new lands there.
    func pruneAbandonedTakes() {
        guard !isRecording, editor == nil, takeURL == nil else { return }
        sweepTakeFiles()
    }

    /// Removes every take file in the recordings folder. Only called when no
    /// take is in flight: at launch, and before a new one starts.
    private func sweepTakeFiles() {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("NextCap Recordings", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil) else { return }
        for url in files where url.pathExtension.lowercased() == "mov" {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Helpers

    private func installEscapeHandlers() {
        removeEscapeHandlers()
        let escape: (NSEvent) -> Bool = { event in
            guard event.keyCode == 53 else { return false }
            Task { @MainActor in ScreenRecorderService.shared.stop() }
            return true
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            escape(event) ? nil : event
        }) {
            escapes.append(local)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { event in
            _ = escape(event)
        }) {
            escapes.append(global)
        }
    }

    private func removeEscapeHandlers() {
        escapes.forEach { NSEvent.removeMonitor($0) }
        escapes = []
    }

    private func makeTakeURL() -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("NextCap Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return folder.appendingPathComponent(UUID().uuidString + ".mov")
    }

    private func hasRoomForTake() -> Bool {
        let values = try? FileManager.default.temporaryDirectory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let capacity = values?.volumeAvailableCapacityForImportantUsage,
           capacity < 200_000_000 {
            QuickToolHUD.show(icon: "internaldrive", message: strings.noSpaceMessage)
            return false
        }
        return true
    }

    private static func time(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
