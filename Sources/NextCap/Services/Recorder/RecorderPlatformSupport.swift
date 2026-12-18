// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// The recorder pieces the capture engine and the writer share: the stream's
// start/stop gate, the encoder budget, and the rule for which of this app's
// own windows stay out of the picture.

import CoreGraphics
import Foundation

/// Samples are accepted between `beginStart` and `stop`; only a started
/// stream reports running. Shared by the engine's threads, so callers hold
/// their own lock around it.
struct RecorderCaptureLifecycle {
    private enum State: Equatable {
        case idle
        case starting
        case running
        case stopped
    }

    private var state: State = .idle

    var acceptsSamples: Bool { state == .starting || state == .running }
    var isRunning: Bool { state == .running }

    mutating func beginStart() -> Bool {
        guard state == .idle else { return false }
        state = .starting
        return true
    }

    mutating func didStart() -> Bool {
        guard state == .starting else { return false }
        state = .running
        return true
    }

    mutating func stop() {
        state = .stopped
    }
}

extension RecorderSupport {
    /// 窗口完整落在这一块屏幕里，才按它的矩形去裁显示器画面（这样盖在上面的
    /// 浮层也会入镜）；跨屏或有一半在屏外时裁切会丢内容，只能退回只取该窗口。
    static func windowFitsDisplay(window: CGRect, display: CGRect) -> Bool {
        display.contains(window)
    }
    /// Every window of ours stays in the recording except the chrome the
    /// recorder puts on screen itself — the region outline and the pill.
    static func exceptedOwnWindowIDs(ownWindowIDs: Set<CGWindowID>,
                                     protectedWindowIDs: Set<CGWindowID>) -> Set<CGWindowID> {
        ownWindowIDs.subtracting(protectedWindowIDs)
    }

    /// The take is the master the GIF is sampled from, so it is encoded at a
    /// high preset whatever size the export ends up being.
    static let takeBitsPerPixel = 0.09
    static let takeKeyframeSeconds = 2.0

    static func averageBitRate(width: Int, height: Int, frameRate: Int) -> Int {
        let pixels = Double(max(1, width)) * Double(max(1, height))
        let raw = pixels * Double(max(1, frameRate)) * takeBitsPerPixel
        return Int(min(max(raw, 800_000), 60_000_000).rounded())
    }
}

/// Removes pauses from the recording's clock without stopping and rebuilding
/// the capture stream. Samples inside a pause are discarded; everything after
/// it moves back by exactly the time that was left out.
struct RecorderPauseTimeline {
    private struct Interval {
        let start: Double
        let end: Double
    }

    private var intervals: [Interval] = []
    private var pauseStart: Double?

    var isPaused: Bool { pauseStart != nil }

    @discardableResult
    mutating func pause(at time: Double) -> Bool {
        guard time.isFinite, pauseStart == nil else { return false }
        pauseStart = time
        return true
    }

    @discardableResult
    mutating func resume(at time: Double) -> Bool {
        guard time.isFinite, let start = pauseStart else { return false }
        intervals.append(Interval(start: start, end: max(start, time)))
        pauseStart = nil
        return true
    }

    /// Time on the finished recording. While a pause is open this stays fixed
    /// at the instant the pause began.
    func elapsed(since origin: Double, at time: Double) -> Double {
        guard origin.isFinite, time.isFinite, time > origin else { return 0 }
        return max(0, time - origin - excludedDuration(from: origin, to: time))
    }

    /// Maps a captured sample onto the compact recording timeline. A buffer
    /// that crosses a pause boundary is dropped whole, avoiding overlap with
    /// the first buffer after the recording resumes.
    func sampleTime(start: Double, duration: Double, since origin: Double) -> Double? {
        guard start.isFinite, duration.isFinite, origin.isFinite, start >= origin else { return nil }
        let end = start + max(0, duration)
        guard !overlapsPause(from: start, to: end) else { return nil }
        return elapsed(since: origin, at: start)
    }

    private func excludedDuration(from lower: Double, to upper: Double) -> Double {
        let closed = intervals.reduce(0.0) { total, interval in
            total + max(0, min(upper, interval.end) - max(lower, interval.start))
        }
        guard let pauseStart else { return closed }
        return closed + max(0, upper - max(lower, pauseStart))
    }

    private func overlapsPause(from start: Double, to end: Double) -> Bool {
        let isInstant = end <= start
        let overlaps: (Double, Double) -> Bool = { pauseStart, pauseEnd in
            if isInstant { return start >= pauseStart && start < pauseEnd }
            return start < pauseEnd && end > pauseStart
        }
        if intervals.contains(where: { overlaps($0.start, $0.end) }) { return true }
        guard let pauseStart else { return false }
        return isInstant ? start >= pauseStart : end > pauseStart
    }
}

/// One origin and pause state for the writer and the elapsed display, alive
/// only for one recording.
final class RecorderPauseClock {
    private let lock = NSLock()
    private var timeline = RecorderPauseTimeline()
    private var origin: Double?

    var isPaused: Bool { lock.withLock { timeline.isPaused } }

    @discardableResult
    func begin(at time: Double) -> Bool {
        lock.withLock {
            guard origin == nil, time.isFinite else { return false }
            origin = time
            return true
        }
    }

    @discardableResult
    func pause(at time: Double) -> Bool {
        lock.withLock { origin != nil && timeline.pause(at: time) }
    }

    @discardableResult
    func resume(at time: Double) -> Bool {
        lock.withLock { timeline.resume(at: time) }
    }

    func elapsed(at time: Double) -> Double {
        lock.withLock {
            guard let origin else { return 0 }
            return timeline.elapsed(since: origin, at: time)
        }
    }

    func sampleTime(start: Double, duration: Double) -> Double? {
        lock.withLock {
            guard let origin else { return nil }
            return timeline.sampleTime(start: start, duration: duration, since: origin)
        }
    }
}
