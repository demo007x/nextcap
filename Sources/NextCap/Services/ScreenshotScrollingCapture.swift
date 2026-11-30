// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreGraphics

/// Watches a selected region while the person scrolls it, then joins only
/// overlaps that can be identified confidently. Pixel polling also handles
/// scrollbar drags and keyboard scrolling without global event permissions.
enum ScreenshotScrollingCapture {
    final class FinishSignal: @unchecked Sendable {
        private let lock = NSLock()
        private var requested = false

        func request() {
            lock.lock()
            requested = true
            lock.unlock()
        }

        var isRequested: Bool {
            lock.lock()
            defer { lock.unlock() }
            return requested
        }
    }

    enum Result {
        case success(ScreenshotSelectionController.Capture)
        case partial(ScreenshotSelectionController.Capture)
        case limited(ScreenshotSelectionController.Capture)
        case cancelled
        case failed
    }

    protocol AutomaticScroller {
        @MainActor func isCurrent() -> Bool
        @MainActor func scroll() -> Bool
    }

    enum AutoScrollAction: Equatable { case wait, scroll, finish, partial }

    /// The capture loop drives scrolling only after observing its previous
    /// attempt. No independent timer can keep scrolling after cancellation.
    struct AutoScrollState {
        private var waitingSince: TimeInterval?
        private var attemptedAt: TimeInterval?
        private var heightBeforeAttempt = 0
        private var attemptsWithoutProgress = 0

        mutating func next(now: TimeInterval, height: Int, settled: Bool,
                           unmatched: Bool = false) -> AutoScrollAction {
            if waitingSince == nil { waitingSince = now }
            if let attemptedAt {
                let elapsed = now - attemptedAt
                guard elapsed >= 0.55, settled || elapsed >= 1.5 else { return .wait }
                // Another step could move the last good frame entirely out of view.
                if unmatched { return .partial }
                attemptsWithoutProgress = height > heightBeforeAttempt ? 0 : attemptsWithoutProgress + 1
                if attemptsWithoutProgress >= 3 { return .finish }
            } else if !settled, now - (waitingSince ?? now) < 1.5 {
                return .wait
            }
            attemptedAt = now
            heightBeforeAttempt = height
            return .scroll
        }
    }

    private static let sampleInterval: TimeInterval = 0.09
    private static let settleInterval: TimeInterval = 0.22
    private static let finishGraceInterval: TimeInterval = 0.85

    static func capture(region: RecorderSupport.Region,
                        includePointer: Bool,
                        hideVorssaintWindows: Bool,
                        protectedWindowIDs: Set<CGWindowID>,
                        finishSignal: FinishSignal,
                        autoScroll: AutomaticScroller? = nil,
                        onProgress: @escaping @MainActor (Int) -> Void,
                        onPreview: (@MainActor (CGImage, Bool) -> Void)? = nil) async -> Result {
        do {
            try Task.checkCancellation()
            guard let source = await ScreenshotCaptureEngine.prepareDisplayRegion(
                displayID: region.displayID, pixelRect: region.pixelRect,
                includePointer: includePointer, hideVorssaintWindows: hideVorssaintWindows,
                protectedWindowIDs: protectedWindowIDs),
                  let firstFrame = await source.image(),
                  await autoScroll?.isCurrent() != false,
                  let first = contentFrame(firstFrame)
            else { return Task.isCancelled ? .cancelled : .failed }
            try Task.checkCancellation()
            guard let firstSample = sample(first) else { return .failed }

            let startedAt = ProcessInfo.processInfo.systemUptime
            var slices = [first]
            var previousSample = firstSample
            var lastObservedSample = firstSample
            var totalHeight = first.height
            var retainedPixels = first.width * first.height
            var contentSampleColumns: Range<Int>?
            var contentPixelColumns: Range<Int>?
            var fixedBottomPixels = 0
            var fixedTopPixels = 0
            var footerSlice: CGImage?
            var headerSlice: CGImage?
            var capturedDirection: ScreenshotSupport.ScrollingDirection?
            var hasUnmatchedContent = false
            var unmatchedSamples = 0
            var lastChangedAt = startedAt
            var lastCaptureAt = ProcessInfo.processInfo.systemUptime
            var scrollPending = false
            var finishRequestedAt: TimeInterval?
            var automatic = AutoScrollState()
            var lastPreviewAt = startedAt
            await onProgress(totalHeight)
            if let onPreview, let preview = previewThumbnail(slices: [first]) {
                await onPreview(preview, false)
            }

            while true {
                try Task.checkCancellation()

                let now = ProcessInfo.processInfo.systemUptime
                if finishSignal.isRequested, finishRequestedAt == nil {
                    finishRequestedAt = now
                    // Take one final frame even if no wheel event was delivered.
                    scrollPending = true
                }
                if let finishRequestedAt,
                   !scrollPending || now - finishRequestedAt >= finishGraceInterval {
                    return completedByUser(
                        slices: slices,
                        headerSlice: headerSlice,
                        footerSlice: footerSlice,
                        region: region,
                        hasUnmatchedContent: hasUnmatchedContent)
                }
                if now - startedAt
                    >= ScreenshotSupport.scrollingCaptureMaximumDuration
                    || slices.count >= ScreenshotSupport.scrollingCaptureMaximumFrames {
                    return completed(slices: slices,
                                     headerSlice: headerSlice,
                                     footerSlice: footerSlice,
                                     region: region,
                                     result: .limited)
                }

                // Observe pixels throughout the session. Wheel monitors miss
                // scrollbar drags, keyboard scrolling and some other apps.
                let sinceLastCapture = now - lastCaptureAt
                if sinceLastCapture < sampleInterval {
                    try await Task.sleep(nanoseconds: UInt64(
                        (sampleInterval - sinceLastCapture) * 1_000_000_000))
                    continue
                }

                guard let frame = await source.image(),
                      await autoScroll?.isCurrent() != false,
                      let current = contentFrame(frame),
                      let currentSample = sample(current)
                else {
                    return completed(slices: slices,
                                     headerSlice: headerSlice,
                                     footerSlice: footerSlice,
                                     region: region, result: .partial)
                }
                try Task.checkCancellation()
                lastCaptureAt = ProcessInfo.processInfo.systemUptime
                let frameIsStable = ScreenshotSupport.scrollingSamplesAreStable(
                    lastObservedSample,
                    currentSample,
                    contentColumns: contentSampleColumns)
                lastObservedSample = currentSample
                if !frameIsStable { lastChangedAt = lastCaptureAt }
                let transition = ScreenshotSupport.scrollingTransition(
                    previous: previousSample,
                    current: currentSample,
                    contentColumns: contentSampleColumns)

                switch transition {
                case .end:
                    hasUnmatchedContent = false
                    unmatchedSamples = 0

                case .advanced(let sampleOverlap, let direction, let matchedColumns):
                    // One session stitches one direction. A flip is the person
                    // backing up to re-read, not new pixels. Auto scrolling
                    // only ever goes forward, so a backward reading there is
                    // the content settling, never an upward capture.
                    if capturedDirection == nil,
                       direction == .forward || autoScroll == nil {
                        capturedDirection = direction
                    }
                    guard capturedDirection == direction else {
                        hasUnmatchedContent = autoScroll != nil
                        break
                    }
                    let overlap = Int((CGFloat(sampleOverlap) / CGFloat(currentSample.height)
                        * CGFloat(current.height)).rounded())
                    guard overlap > 0, overlap < current.height else { return .failed }
                    let establishingContent = contentSampleColumns == nil
                    if establishingContent {
                        // Matching may use only the narrow text at one edge of
                        // a Terminal. It is evidence of movement, not the bounds
                        // of the selected image; keep every selected column.
                        let pixelColumns = 0..<current.width
                        let fixedRows: Int
                        switch direction {
                        case .forward:
                            let rows = ScreenshotSupport.scrollingFixedBottomRows(
                                previous: previousSample,
                                current: currentSample,
                                overlap: sampleOverlap,
                                contentColumns: matchedColumns)
                            fixedRows = Int((CGFloat(rows) / CGFloat(currentSample.height)
                                * CGFloat(current.height)).rounded())
                            fixedBottomPixels = fixedRows
                        case .backward:
                            let rows = ScreenshotSupport.scrollingFixedTopRows(
                                previous: previousSample,
                                current: currentSample,
                                overlap: sampleOverlap,
                                contentColumns: matchedColumns)
                            fixedRows = Int((CGFloat(rows) / CGFloat(currentSample.height)
                                * CGFloat(current.height)).rounded())
                            fixedTopPixels = fixedRows
                        }
                        let croppedFirst: CGImage?
                        if direction == .forward {
                            croppedFirst = copiedStrip(from: first, columns: pixelColumns,
                                                       topCrop: 0, bottomCrop: fixedRows)
                        } else {
                            croppedFirst = copiedStrip(from: first, columns: pixelColumns,
                                                       topCrop: fixedRows, bottomCrop: 0)
                        }
                        guard let croppedFirst else { return .failed }
                        contentSampleColumns = matchedColumns
                        contentPixelColumns = pixelColumns
                        slices[0] = croppedFirst
                        retainedPixels = croppedFirst.width * croppedFirst.height
                        if fixedRows > 0 {
                            // A pinned footer (forward) or header (backward)
                            // stays out of the strips and joins the page once.
                            let edge: CGImage?
                            if direction == .forward {
                                edge = copiedStrip(from: current, columns: pixelColumns,
                                                   topCrop: current.height - fixedRows,
                                                   bottomCrop: 0)
                            } else {
                                edge = copiedStrip(from: current, columns: pixelColumns,
                                                   topCrop: 0, bottomCrop: current.height - fixedRows)
                            }
                            guard let edge else { return .failed }
                            if direction == .forward {
                                footerSlice = edge
                            } else {
                                headerSlice = edge
                            }
                            retainedPixels += edge.width * edge.height
                        }
                    }
                    guard let pixelColumns = contentPixelColumns else { return .failed }
                    let newContentRows: Range<Int>?
                    switch direction {
                    case .forward:
                        newContentRows = ScreenshotSupport.scrollingNewContentRows(
                            imageHeight: current.height,
                            overlap: overlap,
                            fixedBottomRows: fixedBottomPixels)
                    case .backward:
                        newContentRows = ScreenshotSupport.scrollingBackwardNewContentRows(
                            imageHeight: current.height,
                            overlap: overlap,
                            fixedTopRows: fixedTopPixels)
                    }
                    guard let newContentRows else { return .failed }
                    let stripHeight = newContentRows.count
                    let nextHeight = totalHeight + stripHeight
                    guard !pixelColumns.isEmpty,
                          nextHeight <= ScreenshotSupport.scrollingCaptureMaximumPixels
                            / pixelColumns.count
                    else {
                        return completed(slices: slices,
                                         headerSlice: headerSlice,
                                         footerSlice: footerSlice,
                                         region: region,
                                         result: .limited)
                    }
                    guard let strip = copiedStrip(from: current,
                                                  columns: pixelColumns,
                                                  topCrop: newContentRows.lowerBound,
                                                  bottomCrop: current.height
                                                    - newContentRows.upperBound)
                    else { return .failed }
                    let stripPixels = strip.width * strip.height
                    guard stripPixels <= ScreenshotSupport.scrollingCaptureMaximumRetainedPixels,
                          retainedPixels
                            <= ScreenshotSupport.scrollingCaptureMaximumRetainedPixels
                                - stripPixels else {
                        return completed(slices: slices,
                                         headerSlice: headerSlice,
                                         footerSlice: footerSlice,
                                         region: region,
                                         result: .limited)
                    }
                    if direction == .forward {
                        if fixedBottomPixels > 0, !establishingContent {
                            guard let footer = copiedStrip(
                                from: current,
                                columns: pixelColumns,
                                topCrop: current.height - fixedBottomPixels,
                                bottomCrop: 0)
                            else { return .failed }
                            footerSlice = footer
                        }
                        // Keep only new pixels. Retaining every full frame made a
                        // common Retina selection hit the memory guard after about
                        // eleven scrolls even though the final image was still safe.
                        slices.append(strip)
                    } else {
                        if fixedTopPixels > 0, !establishingContent {
                            guard let header = copiedStrip(
                                from: current,
                                columns: pixelColumns,
                                topCrop: 0,
                                bottomCrop: current.height - fixedTopPixels)
                            else { return .failed }
                            headerSlice = header
                        }
                        // An upward capture grows at the top: the strip is the
                        // band of older content that just slid in under the
                        // header, the mirror of a forward scroll's new rows.
                        slices.insert(strip, at: 0)
                    }
                    totalHeight = nextHeight
                    retainedPixels += stripPixels
                    previousSample = currentSample
                    hasUnmatchedContent = false
                    unmatchedSamples = 0
                    await onProgress(totalHeight)
                    if let onPreview, lastCaptureAt - lastPreviewAt >= 0.15,
                       let preview = previewThumbnail(slices: slices,
                                                      header: headerSlice,
                                                      footer: footerSlice) {
                        lastPreviewAt = lastCaptureAt
                        await onPreview(preview, capturedDirection == .backward)
                    }

                case .unmatched:
                    hasUnmatchedContent = true
                    unmatchedSamples += 1
                    // Pixels alone cannot bridge a stretch that scrolled past
                    // the viewport (a blank run on the page, or a fling). After
                    // two failed samples the anchor is stale for good — resync
                    // to what is on screen and keep stitching, so the rest of
                    // the page is not lost with it. The skipped stretch stays
                    // unmeasured, hence the partial flag.
                    if unmatchedSamples >= 2 {
                        previousSample = currentSample
                        unmatchedSamples = 0
                    }
                }

                scrollPending = !frameIsStable || lastCaptureAt - lastChangedAt < settleInterval
                if let autoScroll, !finishSignal.isRequested {
                    switch automatic.next(now: lastCaptureAt, height: totalHeight,
                                          settled: !scrollPending, unmatched: hasUnmatchedContent) {
                    case .wait:
                        break
                    case .finish:
                        return completed(slices: slices,
                                         headerSlice: headerSlice,
                                         footerSlice: footerSlice,
                                         region: region, result: .success)
                    case .partial:
                        return completed(slices: slices,
                                         headerSlice: headerSlice,
                                         footerSlice: footerSlice,
                                         region: region, result: .partial)
                    case .scroll:
                        // Finish and Cancel come from the main thread. Check there
                        // too, after the hop and immediately before posting.
                        let canContinue = await MainActor.run {
                            if Task.isCancelled || finishSignal.isRequested { return true }
                            return autoScroll.scroll()
                        }
                        guard canContinue else {
                            return completed(slices: slices,
                                             headerSlice: headerSlice,
                                             footerSlice: footerSlice,
                                             region: region, result: .partial)
                        }
                    }
                }
            }
        } catch is CancellationError {
            return .cancelled
        } catch {
            return .failed
        }
    }

    private static func completedByUser(slices: [CGImage],
                                        headerSlice: CGImage?,
                                        footerSlice: CGImage?,
                                        region: RecorderSupport.Region,
                                        hasUnmatchedContent: Bool) -> Result {
        guard hasUnmatchedContent else {
            return completed(slices: slices,
                             headerSlice: headerSlice,
                             footerSlice: footerSlice,
                             region: region,
                             result: .success)
        }
        return completed(slices: slices,
                         headerSlice: headerSlice,
                         footerSlice: footerSlice,
                         region: region,
                         result: .partial)
    }

    private enum CompletedResult {
        case success
        case partial
        case limited
    }

    private static func completed(slices: [CGImage],
                                  headerSlice: CGImage?,
                                  footerSlice: CGImage?,
                                  region: RecorderSupport.Region,
                                  result: CompletedResult) -> Result {
        guard !Task.isCancelled else { return .cancelled }
        var completedSlices = slices
        if let footerSlice { completedSlices.append(footerSlice) }
        if let headerSlice { completedSlices.insert(headerSlice, at: 0) }
        guard let image = stitch(completedSlices) else {
            return Task.isCancelled ? .cancelled : .failed
        }
        guard !Task.isCancelled else { return .cancelled }
        var capture = ScreenshotSelectionController.Capture(
            image: image,
            scale: region.scale,
            anchorRect: region.anchorRect)
        capture.isScrolling = true
        switch result {
        case .success: return .success(capture)
        case .partial: return .partial(capture)
        case .limited: return .limited(capture)
        }
    }

    /// ScreenCaptureKit can pad a region with a transparent edge row. Keeping
    /// that row in each appended strip produces a dark seam in image viewers.
    /// Remove only fully transparent outer rows/columns before matching, so the
    /// overlap and strip coordinates describe the same actual screen pixels.
    private static func contentFrame(_ image: CGImage) -> CGImage? {
        if [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) { return image }
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        var alpha = [UInt8](repeating: 0, count: width * height)
        let drawn = alpha.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
            else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var top = 0, bottom = height, left = 0, right = width
        while top < bottom && alpha[(top * width)..<((top + 1) * width)].allSatisfy({ $0 == 0 }) {
            top += 1
        }
        while bottom > top && alpha[((bottom - 1) * width)..<(bottom * width)].allSatisfy({ $0 == 0 }) {
            bottom -= 1
        }
        guard top < bottom else { return nil }
        while left < right && (top..<bottom).allSatisfy({ alpha[$0 * width + left] == 0 }) {
            left += 1
        }
        while right > left && (top..<bottom).allSatisfy({ alpha[$0 * width + right - 1] == 0 }) {
            right -= 1
        }
        guard left < right else { return nil }
        if top == 0 && bottom == height && left == 0 && right == width { return image }
        return image.cropping(to: CGRect(x: left, y: top, width: right - left, height: bottom - top))
    }

    private static func sample(_ image: CGImage) -> ScreenshotSupport.ScrollingSample? {
        // Keep native vertical rows for exact offsets and enough horizontal
        // detail to distinguish digits in a wide Terminal. A 32-column thumbnail
        // can make different digits look identical; the matcher selects a few
        // informative columns from this wider sample to bound its work.
        let width = min(256, image.width)
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(data: &pixels,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ScreenshotSupport.ScrollingSample(width: width,
                                                 height: height,
                                                 pixels: pixels)
    }

    /// A cropped CGImage may keep its full source storage alive. Drawing the
    /// new strip into its own bitmap makes the retained-pixel guard truthful.
    private static func copiedStrip(from image: CGImage,
                                    columns: Range<Int>,
                                    topCrop: Int,
                                    bottomCrop: Int) -> CGImage? {
        let height = image.height - topCrop - bottomCrop
        guard image.width > 0, height > 0,
              topCrop >= 0, bottomCrop >= 0,
              columns.lowerBound >= 0,
              columns.upperBound <= image.width,
              !columns.isEmpty,
              let source = image.cropping(to: CGRect(x: columns.lowerBound,
                                                     y: topCrop,
                                                     width: columns.count,
                                                     height: height)),
              let context = CGContext(data: nil,
                                      width: columns.count,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .none
        context.draw(source, in: CGRect(x: 0, y: 0,
                                       width: columns.count, height: height))
        return context.makeImage()
    }

    /// The page so far as one small image for the live preview, with the
    /// fixed header and footer drawn in their final places.
    private static func previewThumbnail(slices: [CGImage],
                                         header: CGImage? = nil,
                                         footer: CGImage? = nil) -> CGImage? {
        var ordered = slices
        if let header { ordered.insert(header, at: 0) }
        if let footer { ordered.append(footer) }
        guard let width = ordered.map(\.width).min(), width > 0 else { return nil }
        let height = ordered.reduce(0) { $0 + $1.height }
        guard height > 0 else { return nil }
        // The preview draws the page at its card's width, so the thumbnail
        // must cover that width at native detail; the caps only keep a very
        // long page from turning into a huge buffer.
        let shrink = min(1, 1200 / CGFloat(width), 1500 / CGFloat(height))
        let targetWidth = max(1, Int((CGFloat(width) * shrink).rounded()))
        let targetHeight = max(1, Int((CGFloat(height) * shrink).rounded()))
        guard let context = CGContext(data: nil,
                                      width: targetWidth,
                                      height: targetHeight,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        var destinationY = CGFloat(targetHeight)
        for slice in ordered {
            let sliceHeight = CGFloat(slice.height) * CGFloat(targetHeight) / CGFloat(height)
            destinationY -= sliceHeight
            context.draw(slice, in: CGRect(x: 0, y: destinationY,
                                           width: CGFloat(targetWidth), height: sliceHeight))
        }
        return context.makeImage()
    }

    private static func stitch(_ slices: [CGImage]) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        guard let first = slices.first else { return nil }
        guard slices.count > 1 else { return first }
        let width = slices.map(\.width).min() ?? first.width
        let height = slices.reduce(0) { $0 + $1.height }
        guard let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .none

        var destinationY = height
        for slice in slices {
            guard !Task.isCancelled else { return nil }
            destinationY -= slice.height
            guard let piece = slice.cropping(to: CGRect(x: 0,
                                                        y: 0,
                                                        width: width,
                                                        height: slice.height))
            else { return nil }
            context.draw(piece, in: CGRect(x: 0, y: destinationY,
                                           width: piece.width, height: piece.height))
        }
        guard !Task.isCancelled, destinationY == 0 else { return nil }
        return context.makeImage()
    }
}
