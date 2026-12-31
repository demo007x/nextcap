// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import SwiftUI
import Vision

/// Everything the annotation editor can do to one capture: the mutable
/// document (image, annotations, undo history) and the export paths. The
/// SwiftUI editor view observes this model; geometry is in image pixels.
final class ScreenshotEditorModel: ObservableObject, BackdropEditing {
    /// In-place editing over the frozen region: the canvas has to be the
    /// bare capture exactly, so backdrop decoration is off and exports stay
    /// backdrop-free.
    var inlineMode = false
    @Published private(set) var baseImage: CGImage
    @Published var annotations: [ScreenshotSupport.Annotation] = []
    /// How dark a spotlight turns everything outside its regions,
    /// remembered between captures like the blur strength.
    @Published var spotlightDimStrength: CGFloat {
        didSet {
            UserDefaults.standard.set(Double(spotlightDimStrength),
                                      forKey: DefaultsKey.screenshotSpotlightDim)
            refreshDirtyState()
        }
    }
    @Published var expansionFill = ScreenshotCanvasSupport.Fill.white
    @Published private(set) var expansionDraft: CGRect?
    @Published private(set) var expansionRejected = false
    private var expansionHandle: ScreenshotSupport.Handle?
    private var expansionStartPoint: CGPoint?

    @Published var selectedID: UUID?
    @Published var editingTextID: UUID? {
        didSet {
            guard editingTextID != oldValue else { return }
            editingText = editingTextID.flatMap { id in
                annotations.first { $0.id == id }?.text
            } ?? ""
        }
    }
    @Published var editingText = ""
    @Published var tool: ScreenshotSupport.Tool {
        didSet {
            UserDefaults.standard.set(tool.rawValue, forKey: DefaultsKey.screenshotLastTool)
            if oldValue == .expandCanvas, tool != .expandCanvas { cancelCanvasExpansion() }
            if tool != oldValue {
                isPickingColor = false
                colorHoverPoint = nil
            }
            if tool != .select { clearTextSelection() }
            if tool != oldValue, tool != .select {
                selectedID = nil
                editingTextID = nil
            }
            if tool == .crop, oldValue != .crop {
                selectedID = nil
                cropDraft = CGRect(origin: .zero, size: imageSize)
            } else if oldValue == .crop {
                cropDraft = nil
                cropLoupePoint = nil
            }
        }
    }
    /// Words recognized in the capture and selectable with the select tool.
    @Published private(set) var textWords: [ScreenshotSupport.RecognizedWord] = []
    /// The recognized words joined into the runs text only blur areas cover,
    /// or nil until recognition has read all of the current capture.
    @Published private(set) var textRuns: [CGRect]?
    /// Runs a crop carried over to the capture it made. Recognition misses a
    /// line the crop cut through, so the cropped capture's runs keep these
    /// once it is read, and after an undo or redo back to it.
    private var carriedRuns: [ObjectIdentifier: [CGRect]] = [:]
    @Published private(set) var selectedWordIndexes: [Int] = []
    private var textSelectionAnchor: CGPoint?
    /// A QR code found in the capture, offered as a copy or open action.
    @Published private(set) var qrReading: BarcodeDetector.Reading?
    @Published var color: ScreenshotSupport.ColorID {
        didSet {
            UserDefaults.standard.set(color.rawValue, forKey: DefaultsKey.screenshotLastColor)
            applyStyleToSelection()
        }
    }
    /// The picked color in use; nil means the preset in `color` draws.
    @Published var customColor: ScreenshotSupport.RGB? {
        didSet { applyStyleToSelection() }
    }
    /// The last color the eyedropper took, kept so the color row's custom
    /// dot survives a switch back to a preset.
    @Published private(set) var lastCustomColor: ScreenshotSupport.RGB? {
        didSet {
            UserDefaults.standard.set(lastCustomColor?.hexString ?? "",
                                      forKey: DefaultsKey.screenshotLastCustomColor)
        }
    }
    @Published var isPickingColor = false
    /// Image pixel under the eyedropper; nil while the pointer is off canvas.
    @Published var colorHoverPoint: CGPoint?
    @Published private(set) var colorCopiedAt: Date?
    private var isSyncingControls = false
    @Published var stroke: ScreenshotSupport.StrokeID {
        didSet {
            UserDefaults.standard.set(stroke.rawValue, forKey: DefaultsKey.screenshotLastStroke)
            applyStyleToSelection()
        }
    }
    @Published var textSize: Int {
        didSet {
            UserDefaults.standard.set(textSize, forKey: DefaultsKey.screenshotLastTextSize)
            applyStyleToSelection()
        }
    }
    @Published var blurLevel: Int {
        didSet {
            UserDefaults.standard.set(blurLevel, forKey: DefaultsKey.screenshotLastBlurLevel)
            applyBlurToSelection()
        }
    }
    @Published var blurStyle: ScreenshotSupport.BlurStyleID {
        didSet {
            UserDefaults.standard.set(blurStyle.rawValue, forKey: DefaultsKey.screenshotLastBlurStyle)
            applyBlurToSelection()
        }
    }
    @Published var blurTextOnly: Bool {
        didSet {
            UserDefaults.standard.set(blurTextOnly, forKey: DefaultsKey.screenshotLastBlurTextOnly)
            applyBlurToSelection()
        }
    }
    @Published var arrowStyle: ScreenshotSupport.ArrowStyleID {
        didSet {
            UserDefaults.standard.set(arrowStyle.rawValue,
                                      forKey: DefaultsKey.screenshotLastArrowStyle)
            applyStyleToSelection()
        }
    }
    @Published var sticker: ScreenshotSupport.StickerID {
        didSet {
            UserDefaults.standard.set(sticker.rawValue,
                                      forKey: DefaultsKey.screenshotLastSticker)
        }
    }
    @Published var annotationShadowsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(annotationShadowsEnabled,
                                      forKey: DefaultsKey.screenshotAnnotationShadows)
            refreshDirtyState()
        }
    }
    /// The full backdrop configuration (kind, colors or image, margin and
    /// corner sliders), persisted as JSON and applied live on the canvas.
    @Published var backdropStyle: ScreenshotSupport.BackdropStyle {
        didSet {
            UserDefaults.standard.set(backdropStyle.encoded(),
                                      forKey: DefaultsKey.screenshotBackdropStyle)
            reloadBackdropImageIfNeeded()
            refreshDirtyState()
        }
    }
    /// Custom backdrops the user chose to keep.
    @Published private(set) var backdropPresets: [ScreenshotSupport.BackdropStyle] {
        didSet {
            UserDefaults.standard.set(
                ScreenshotSupport.encodedBackdropPresets(backdropPresets),
                forKey: DefaultsKey.screenshotBackdropPresets)
        }
    }
    /// Loaded image for an image-kind backdrop; nil when missing on disk,
    /// which quietly renders as no backdrop.
    @Published private(set) var backdropImage: CGImage?
    /// A mark of your own over the capture, persisted as JSON like the
    /// backdrop and applied live on the canvas.
    @Published var watermarkStyle: ScreenshotSupport.WatermarkStyle {
        didSet {
            UserDefaults.standard.set(watermarkStyle.encoded(),
                                      forKey: DefaultsKey.screenshotWatermarkStyle)
            reloadWatermarkImageIfNeeded()
            refreshDirtyState()
        }
    }
    /// Loaded picture for an image-kind watermark; nil when missing on disk,
    /// which quietly draws nothing.
    @Published private(set) var watermarkImage: CGImage?
    /// Watermarks the user chose to keep.
    @Published private(set) var watermarkPresets: [ScreenshotSupport.WatermarkStyle] {
        didSet {
            UserDefaults.standard.set(
                ScreenshotSupport.encodedWatermarkPresets(watermarkPresets),
                forKey: DefaultsKey.screenshotWatermarkPresets)
        }
    }
    @Published var cropDraft: CGRect?
    /// Exact image pixel under a crop resize grip. Nil while moving the
    /// whole crop so the loupe appears only when it adds precision.
    @Published private(set) var cropLoupePoint: CGPoint?
    /// Continuous zoom (view points per image pixel); nil fits the window.
    @Published var zoomOverride: CGFloat?
    /// What the view actually laid out last, so pinch and scroll zoom start
    /// from the visible scale even in fit mode. Plain var on purpose: the
    /// view writes it during layout.
    var currentDisplayZoom: CGFloat = 0.5
    // The toolbar commits the active caption before stepping through history.
    var canUndo: Bool {
        !undoStack.isEmpty || hasPendingTextChanges
    }

    var canRedo: Bool {
        !redoStack.isEmpty && !hasPendingTextChanges
    }
    /// True while there is work that never left the app: closing then asks.
    @Published private(set) var isDirty = false

    let scale: CGFloat
    /// Sampled mosaics of the base image, one per blur level in use.
    private(set) var pixelated: [Int: CGImage] = [:]
    /// Small soft blurs of the base image, one per blur level in use.
    private(set) var softBlurred: [Int: CGImage] = [:]
    private let eraseCache = ScreenshotRenderer.EraseCache()
    private let imageLayerCache = ScreenshotRenderer.ImageLayerCache()

    /// What blur areas paint from, shared by the canvas and the exporter.
    var blurSources: ScreenshotRenderer.BlurSources {
        ScreenshotRenderer.BlurSources(mosaics: pixelated,
                                       softBlurs: softBlurred,
                                       image: baseImage,
                                       eraseCache: eraseCache,
                                       textRuns: textRuns,
                                       imageLayerCache: imageLayerCache)
    }

    private var undoStack: [(image: CGImage, annotations: [ScreenshotSupport.Annotation])] = []
    private var redoStack: [(image: CGImage, annotations: [ScreenshotSupport.Annotation])] = []
    private static let undoLimit = 60
    /// Undo also stops by memory, so a few full captures on a 5K or 6K
    /// display cannot pile up into gigabytes of history.
    private static let undoByteBudget = 256 << 20
    /// A mark costs far less than a frame, but a long session adds up and
    /// should not be free. An estimate, not a measurement.
    private static let undoAnnotationBytes = 512
    private weak var cleanImage: CGImage?
    private var cleanAnnotations: [ScreenshotSupport.SavedAnnotation] = []
    private var cleanBackdropStyle = ScreenshotSupport.BackdropStyle()
    private var cleanWatermarkStyle = ScreenshotSupport.WatermarkStyle()
    private var cleanAnnotationShadowsEnabled = false
    private var cleanSpotlightDimStrength: CGFloat = 0.5

    // Gesture state, in image pixels.
    private var dragStart: CGPoint = .zero
    /// The shape a drag is drawing, until it lands.
    @Published private(set) var draftID: UUID?
    private var moveOrigin: CGRect = .zero
    private var movePoints: [CGPoint] = []
    private var activeHandle: ScreenshotSupport.Handle?
    private var cropResizeOrigin: CGRect?
    private var cropMoveOrigin: CGRect?
    private var cropSelectionOrigin: CGRect?
    private var dragRegistered = false
    private var editingSelectedAnnotation = false
    private var newTextID: UUID?
    /// System uptime of the last press, drag or release in the editor window.
    /// Nothing on screen reads it, so it is not published.
    private(set) var lastPointerActivityUptime: TimeInterval = -.infinity

    func notePointerActivity() {
        lastPointerActivityUptime = ProcessInfo.processInfo.systemUptime
    }

    var imageSize: CGSize {
        CGSize(width: baseImage.width, height: baseImage.height)
    }

    /// Natural on-screen size in points (pixels over capture scale).
    var pointSize: CGSize {
        CGSize(width: CGFloat(baseImage.width) / scale, height: CGFloat(baseImage.height) / scale)
    }

    init(image: CGImage, scale: CGFloat) {
        baseImage = image
        self.scale = scale
        let defaults = UserDefaults.standard
        tool = ScreenshotSupport.Tool.startingTool(
            remembered: defaults.string(forKey: DefaultsKey.screenshotLastTool))
        color = ScreenshotSupport.ColorID.sanitized(
            defaults.string(forKey: DefaultsKey.screenshotLastColor))
        customColor = nil
        lastCustomColor = ScreenshotSupport.RGB(
            hex: defaults.string(forKey: DefaultsKey.screenshotLastCustomColor))
        stroke = ScreenshotSupport.StrokeID.sanitized(
            defaults.string(forKey: DefaultsKey.screenshotLastStroke))
        textSize = ScreenshotSupport.sanitizedTextSize(
            defaults.integer(forKey: DefaultsKey.screenshotLastTextSize))
        blurLevel = ScreenshotSupport.BlurStrength.startingLevel(
            remembered: defaults.integer(forKey: DefaultsKey.screenshotLastBlurLevel))
        blurStyle = ScreenshotSupport.BlurStyleID.sanitized(
            defaults.string(forKey: DefaultsKey.screenshotLastBlurStyle))
        blurTextOnly = defaults.bool(forKey: DefaultsKey.screenshotLastBlurTextOnly)
        spotlightDimStrength = ScreenshotSupport.sanitizedSpotlightDim(
            CGFloat(defaults.double(forKey: DefaultsKey.screenshotSpotlightDim)))
        arrowStyle = ScreenshotSupport.ArrowStyleID.sanitized(
            defaults.string(forKey: DefaultsKey.screenshotLastArrowStyle))
        sticker = ScreenshotSupport.StickerID.sanitized(
            defaults.string(forKey: DefaultsKey.screenshotLastSticker))
        annotationShadowsEnabled = defaults.bool(
            forKey: DefaultsKey.screenshotAnnotationShadows)
        let rawStyle = defaults.string(forKey: DefaultsKey.screenshotBackdropStyle) ?? ""
        backdropStyle = ScreenshotSupport.BackdropStyle.decoded(rawStyle)
        backdropPresets = ScreenshotSupport.decodedBackdropPresets(
            defaults.string(forKey: DefaultsKey.screenshotBackdropPresets))
        watermarkStyle = ScreenshotSupport.WatermarkStyle.decoded(
            defaults.string(forKey: DefaultsKey.screenshotWatermarkStyle))
        watermarkPresets = ScreenshotSupport.decodedWatermarkPresets(
            defaults.string(forKey: DefaultsKey.screenshotWatermarkPresets))
        pixelated = [:]
        reloadBackdropImageIfNeeded()
        reloadWatermarkImageIfNeeded()
        recordCleanState()
    }

    /// Backdrop margin in image pixels for the current settings; zero while
    /// the backdrop is off. The live canvas and the exporter share this.
    var backdropPaddingPixels: CGFloat {
        showsBackdrop
            ? ScreenshotSupport.backdropPadding(for: imageSize,
                                                factor: CGFloat(backdropStyle.padding))
            : 0
    }

    /// Corner rounding of the capture card in image pixels.
    var cardCornerPixels: CGFloat {
        ScreenshotSupport.cardCornerRadius(for: imageSize,
                                           factor: CGFloat(backdropStyle.cornerRadius))
    }

    /// The card's outline, which its shadow follows: a window's own rounded
    /// corners when they are rounder than the user's, as the exporter draws.
    var cardOutlineCornerPixels: CGFloat {
        max(cardCornerPixels, baseImageCornerPixels)
    }

    /// Read once per picture: a crop or a canvas change makes a new one.
    private var measuredBaseImageCorner: (image: CGImage, radius: CGFloat)?

    private var baseImageCornerPixels: CGFloat {
        if let measured = measuredBaseImageCorner, measured.image === baseImage { return measured.radius }
        let radius = ScreenshotSupport.transparentCornerRadius(of: baseImage)
        measuredBaseImageCorner = (baseImage, radius)
        return radius
    }

    /// True when something actually paints behind the capture (an image
    /// backdrop whose file vanished counts as nothing).
    var showsBackdrop: Bool {
        if inlineMode { return false }
        if case .none = backdropFill { return false }
        return true
    }

    /// The style resolved into what the renderer paints, shared by the live
    /// canvas and the exporter.
    var backdropFill: ScreenshotRenderer.BackdropFill {
        let style = backdropStyle.sanitized()
        switch style.kind {
        case .none:
            return .none
        case .preset:
            guard let id = style.presetID,
                  let preset = ScreenshotSupport.BackdropID(rawValue: id)
            else { return .none }
            return .colors(preset.stops)
        case .solid, .gradient:
            let colors = (style.colors ?? []).map {
                (red: $0[0], green: $0[1], blue: $0[2])
            }
            return colors.isEmpty ? .none : .colors(colors)
        case .image:
            guard let backdropImage else { return .none }
            return .image(backdropImage)
        }
    }

    private func reloadBackdropImageIfNeeded() {
        guard backdropStyle.kind == .image, let path = backdropStyle.imagePath else {
            backdropImage = nil
            return
        }
        if backdropImage != nil, loadedBackdropPath == path { return }
        loadedBackdropPath = path
        backdropImage = Self.loadImageFile(path)
    }

    private var loadedBackdropPath: String?

    /// True when a mark actually draws: text with something typed, or a
    /// picture that loaded.
    var showsWatermark: Bool {
        switch watermarkStyle.sanitized().kind {
        case .none: return false
        case .text: return true
        case .image: return watermarkImage != nil
        }
    }

    private func reloadWatermarkImageIfNeeded() {
        guard watermarkStyle.kind == .image, let path = watermarkStyle.imagePath else {
            watermarkImage = nil
            return
        }
        if watermarkImage != nil, loadedWatermarkPath == path { return }
        loadedWatermarkPath = path
        watermarkImage = Self.loadImageFile(path)
    }

    private var loadedWatermarkPath: String?

    /// Loads and caps a backdrop or watermark picture; wallpapers can be 6K
    /// and neither needs more than the export canvas.
    private static func loadImageFile(_ path: String) -> CGImage? {
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: - Backdrop presets

    /// Keeps the current custom backdrop (colors or image) in the presets
    /// row; duplicates are ignored.
    func saveCurrentBackdropAsPreset() {
        let style = backdropStyle.sanitized()
        guard style.kind != .none, style.kind != .preset else { return }
        var snapshot = style
        // A preset is the look, not this capture's sliders.
        snapshot.padding = 0.5
        snapshot.cornerRadius = 0.1
        snapshot.blur = 0
        guard !backdropPresets.contains(where: {
            var candidate = $0
            candidate.padding = 0.5
            candidate.cornerRadius = 0.1
            candidate.blur = 0
            return candidate == snapshot
        }) else { return }
        backdropPresets = Array((backdropPresets + [snapshot])
            .suffix(ScreenshotSupport.backdropPresetLimit))
    }

    func removeBackdropPreset(at index: Int) {
        guard backdropPresets.indices.contains(index) else { return }
        backdropPresets.remove(at: index)
    }

    // MARK: - Watermark presets

    /// Keeps the current mark, placement and all, in the presets row;
    /// duplicates are ignored.
    func saveCurrentWatermarkAsPreset() {
        let style = watermarkStyle.sanitized()
        guard style.kind != .none, !watermarkPresets.contains(style) else { return }
        watermarkPresets = Array((watermarkPresets + [style])
            .suffix(ScreenshotSupport.backdropPresetLimit))
    }

    func removeWatermarkPreset(at index: Int) {
        guard watermarkPresets.indices.contains(index) else { return }
        watermarkPresets.remove(at: index)
    }

    // MARK: - Selectable text on the canvas

    var selectedText: String {
        ScreenshotSupport.joinedWords(textWords, selected: selectedWordIndexes)
    }

    func clearTextSelection() {
        textSelectionAnchor = nil
        if !selectedWordIndexes.isEmpty { selectedWordIndexes = [] }
    }

    func wordIndex(at point: CGPoint) -> Int? {
        textWords.firstIndex { $0.rect.insetBy(dx: -2 * scale, dy: -2 * scale).contains(point) }
    }

    /// Whether a select-tool drag starting here would act on a mark or
    /// recognized text. Empty canvas has nothing to select, so the editor
    /// pans there instead of swallowing the drag.
    func hasSelectionTarget(at point: CGPoint) -> Bool {
        hasMark(at: point) || wordIndex(at: point) != nil
    }

    /// Whether a mark sits under the point. Text is not a mark: it must not
    /// veto panning once the canvas is zoomed past its viewport.
    func hasMark(at point: CGPoint) -> Bool {
        selectedAnnotationOwns(point) || hitTest(point) != nil
    }

    /// Word-level recognition of the base capture, off the main thread; the
    /// boxes land in image pixels with their line index.
    func recognizeText() {
        let image = baseImage
        let width = CGFloat(image.width)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let tiles = ScreenshotSupport.recognitionTiles(width: image.width, height: image.height)
            // One read per band, nil for a band recognition failed on. A band
            // left out or failed keeps text only areas covering all of
            // themselves, because its text is unknown.
            var reads: [[ScreenshotSupport.BandWord]?] = []
            var lineOffset = 0
            for band in tiles {
                guard let current = self, image === current.baseImage else { return }
                let tileY = band.rect.minY
                let currentHeight = band.rect.height
                guard let tile = image.cropping(to: band.rect) else { break }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.automaticallyDetectsLanguage = true
                let handler = VNImageRequestHandler(cgImage: tile, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    reads.append(nil)
                    continue
                }
                func imageRect(_ box: CGRect) -> CGRect {
                    CGRect(x: box.minX * width,
                           y: tileY + (1 - box.maxY) * currentHeight,
                           width: box.width * width,
                           height: box.height * currentHeight)
                }
                let observations = request.results ?? []
                var read: [ScreenshotSupport.BandWord] = []
                for (line, observation) in observations.enumerated() {
                    let lineBox = imageRect(observation.boundingBox)
                    // A line read without any text is still text to cover.
                    guard let candidate = observation.topCandidates(1).first else {
                        read.append(ScreenshotSupport.BandWord(text: "", rect: nil, lineBox: lineBox,
                                                               line: lineOffset + line))
                        continue
                    }
                    let text = candidate.string
                    var searchStart = text.startIndex
                    for raw in text.split(separator: " ") {
                        let word = String(raw)
                        guard let range = text.range(of: word,
                                                   range: searchStart..<text.endIndex)
                        else { continue }
                        searchStart = range.upperBound
                        let box = try? candidate.boundingBox(for: range)?.boundingBox
                        read.append(ScreenshotSupport.BandWord(
                            text: word,
                            rect: box.map(imageRect),
                            lineBox: lineBox,
                            line: lineOffset + line))
                    }
                }
                reads.append(read)
                lineOffset += observations.count
            }
            let merged = ScreenshotSupport.mergedRecognition(reads, tiles: tiles)
            DispatchQueue.main.async { [weak self] in
                guard let self, image === self.baseImage else { return }
                self.textWords = merged.words
                self.textRuns = merged.runs.map { $0 + (self.carriedRuns[ObjectIdentifier(image)] ?? []) }
            }
        }
    }

    /// Scans the capture for a QR code off the main thread; the result drives
    /// the copy or open action in the toolbar. Re-run whenever the base image
    /// changes (crop, undo) so a cropped out code stops being offered.
    func recognizeQRCodes() {
        let image = baseImage
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let current = self, image === current.baseImage else { return }
            let reading = BarcodeDetector.read(image)
            DispatchQueue.main.async { [weak self] in
                guard let self, image === self.baseImage else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    self.qrReading = reading
                }
            }
        }
    }

    // MARK: - Zoom

    static let zoomRange: ClosedRange<CGFloat> = 0.05...3

    /// Multiplies the current zoom (pinch and ⌃ scroll).
    func adjustZoom(by factor: CGFloat) {
        let current = zoomOverride ?? currentDisplayZoom
        zoomOverride = min(max(current * factor, Self.zoomRange.lowerBound),
                           Self.zoomRange.upperBound)
    }

    /// The step buttons and ⌘ plus/minus: whole percentage points of the
    /// physical scale, so the label beside them moves by exactly that much.
    func stepZoom(byPoints points: CGFloat) {
        let current = zoomOverride ?? currentDisplayZoom
        setZoom(current + points / 100 / scale)
    }

    /// Absolute zoom for pinch gestures anchored at the gesture's start.
    func setZoom(_ zoom: CGFloat) {
        zoomOverride = min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
    }

    /// 拖动边框期间画布不画已拍的像素：遮罩洞里的冻结画面透出来，屏幕上就是
    /// 选框在动、内容不动。标注照常画，松手后再换上新取景。
    @Published var hidesPixels = false

    /// 边框落定后的新取景：像素换成新位置的裁切。画在框里的标注留下来——拖动
    /// 时它们就跟着框走，屏幕上看不出跳变；撤销历史绑在旧像素上，跨取景撤销
    /// 没有意义，连同按旧坐标算出来的模糊缓存、识别结果一起清掉。
    func reframeInline(to image: CGImage) {
        baseImage = image
        reflowTexts()
        pixelated = [:]
        softBlurred = [:]
        textRuns = nil
        textWords = []
        selectedWordIndexes = []
        textSelectionAnchor = nil
        qrReading = nil
        cropDraft = nil
        cropLoupePoint = nil
        undoStack.removeAll()
        redoStack.removeAll()
        refreshDirtyState()
    }

    /// 拖边改选区期间实时换上的取景：像素换成新裁切，标注随裁切原点平移并按
    /// 新画布宽度重排。撤销历史、模糊缓存与识别结果留到松手由 `reframeInline`
    /// 清理——拖动过程中每帧清一次既卡又会把一次调整拆成多步撤销。
    func previewInlineResize(to image: CGImage,
                             annotations shifted: [ScreenshotSupport.Annotation]) {
        baseImage = image
        annotations = shifted
        reflowTexts()
    }

    /// 从贴纸菜单直接新增一个贴纸：落在当前可见区域中心，按阶梯避开已有贴纸；
    /// 新贴纸立即成为选中项，接着就能直接拖动微调，工具栏也记住这次选的图案。
    @discardableResult
    func insertSticker(_ sticker: ScreenshotSupport.StickerID,
                       atVisibleCenter visibleCenter: CGPoint) -> UUID {
        registerUndo()
        self.sticker = sticker
        let bounds = CGRect(origin: .zero, size: imageSize)
        let side = ScreenshotSupport.stickerSide(for: imageSize, scale: scale)
        let center = ScreenshotSupport.stickerInsertionCenter(
            preferred: visibleCenter,
            side: side,
            scale: scale,
            within: bounds,
            avoiding: annotations.filter { $0.tool == .sticker }.map(\.rect))
        let annotation = ScreenshotSupport.Annotation(
            tool: .sticker,
            rect: ScreenshotSupport.stickerRect(centeredAt: center,
                                                 side: side,
                                                 within: bounds),
            text: sticker.rawValue,
            color: color,
            customColor: customColor,
            stroke: stroke)
        annotations.append(annotation)
        selectedID = annotation.id
        return annotation.id
    }

    func pasteImage(_ image: CGImage) -> Bool {
        guard ScreenshotCanvasSupport.validSize(CGSize(width: image.width, height: image.height))
        else { return false }
        let annotation = ScreenshotSupport.Annotation(
            tool: .image,
            rect: ScreenshotCanvasSupport.fittedImageRect(image, canvas: imageSize),
            imageAsset: ScreenshotSupport.ImageAsset(image: image))
        registerUndo()
        clearTextSelection()
        tool = .select
        annotations.append(annotation)
        selectedID = annotation.id
        return true
    }

    func commitCanvasExpansion(to rect: CGRect) -> Bool {
        let oldSize = CGSize(width: baseImage.width, height: baseImage.height)
        guard rect != CGRect(origin: .zero, size: oldSize),
              let expanded = ScreenshotCanvasSupport.expandedImage(baseImage, to: rect, fill: expansionFill)
        else { return false }
        registerUndo()
        let oldBounds = CGRect(origin: .zero, size: oldSize)
        annotations = annotations.compactMap { annotation in
            var moved = annotation
            // A spotlight region lights only its part on the image. Past the
            // old edge it would land in the new margin and light it, or start
            // dimming the canvas while lighting nothing of the content.
            if moved.tool == .spotlight {
                let lit = moved.rect.standardized.intersection(oldBounds)
                guard !lit.isEmpty else { return nil }
                moved.rect = lit
            }
            moved.rect = moved.rect.offsetBy(dx: -rect.minX, dy: -rect.minY)
            moved.points = moved.points.map { CGPoint(x: $0.x - rect.minX, y: $0.y - rect.minY) }
            if moved.tool == .counter || moved.tool == .pixelate {
                moved.renderReferenceSize = moved.renderReferenceSize ?? oldSize
            }
            return moved
        }
        let previousRuns = textRuns
        baseImage = expanded
        reflowTexts()
        if let previousRuns {
            carriedRuns[ObjectIdentifier(expanded)] =
                previousRuns.map { $0.offsetBy(dx: -rect.minX, dy: -rect.minY) }
        }
        pixelated = [:]
        softBlurred = [:]
        textRuns = nil
        textWords = []
        clearTextSelection()
        selectedID = nil
        editingTextID = nil
        cropDraft = nil
        pruneCarriedRuns()
        ensureBlurSamplesForAnnotations()
        recognizeText()
        recognizeQRCodes()
        return true
    }

    // MARK: - Undo

    private func registerUndo(excluding draftID: UUID? = nil) {
        let previous = draftID.map { id in annotations.filter { $0.id != id } } ?? annotations
        undoStack.append((baseImage, previous))
        redoStack.removeAll()
        trimHistory(afterUndo: false)
        isDirty = true
    }

    /// Both directions share one budget. Drop the most distant step first,
    /// preserving the immediate reverse operation even for an oversized image.
    private func trimHistory(afterUndo: Bool) {
        var references = [ObjectIdentifier: Int]()
        var bytes = 0
        func count(_ image: CGImage, by delta: Int) {
            let id = ObjectIdentifier(image)
            let previous = references[id, default: 0]
            let next = previous + delta
            references[id] = next
            if previous == 0 { bytes += image.bytesPerRow * image.height }
            if next == 0 { bytes -= image.bytesPerRow * image.height }
        }
        func count(_ state: (image: CGImage, annotations: [ScreenshotSupport.Annotation]), by delta: Int) {
            count(state.image, by: delta)
            bytes += delta * state.annotations.count * Self.undoAnnotationBytes
            for annotation in state.annotations {
                if let image = annotation.imageAsset?.image { count(image, by: delta) }
            }
        }
        for state in undoStack { count(state, by: 1) }
        for state in redoStack { count(state, by: 1) }
        while undoStack.count + redoStack.count > 1,
              undoStack.count + redoStack.count > Self.undoLimit || bytes > Self.undoByteBudget {
            if undoStack.count > redoStack.count || (undoStack.count == redoStack.count && afterUndo) {
                count(undoStack.removeFirst(), by: -1)
            } else {
                count(redoStack.removeFirst(), by: -1)
            }
        }
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append((baseImage, annotations))
        trimHistory(afterUndo: true)
        restore(last)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append((baseImage, annotations))
        trimHistory(afterUndo: false)
        restore(next)
    }

    /// Keeps carried runs only for captures the editor can still show.
    private func pruneCarriedRuns() {
        let live = Set([ObjectIdentifier(baseImage)] + (undoStack + redoStack).map { ObjectIdentifier($0.image) })
        carriedRuns = carriedRuns.filter { live.contains($0.key) }
    }

    private func restore(_ state: (image: CGImage, annotations: [ScreenshotSupport.Annotation])) {
        cancelCanvasExpansion()
        if state.image !== baseImage {
            baseImage = state.image
            pixelated = [:]
            softBlurred = [:]
            // The runs belong to the other image. Text only areas cover all
            // of themselves until this one is read.
            textRuns = nil
            clearTextSelection()
            recognizeText()
            recognizeQRCodes()
        }
        annotations = state.annotations
        ensureBlurSamplesForAnnotations()
        selectedID = nil
        editingTextID = nil
        newTextID = nil
        cropDraft = nil
        refreshDirtyState()
    }

    func markExported() {
        recordCleanState()
    }

    private func recordCleanState() {
        cleanImage = baseImage
        cleanAnnotations = annotations.map(ScreenshotSupport.SavedAnnotation.init)
        cleanBackdropStyle = backdropStyle.sanitized()
        cleanWatermarkStyle = watermarkStyle.sanitized()
        cleanAnnotationShadowsEnabled = annotationShadowsEnabled
        cleanSpotlightDimStrength = spotlightDimStrength
        isDirty = false
    }

    private func refreshDirtyState() {
        isDirty = baseImage !== cleanImage
            || annotations.map(ScreenshotSupport.SavedAnnotation.init) != cleanAnnotations
            || backdropStyle.sanitized() != cleanBackdropStyle
            || watermarkStyle.sanitized() != cleanWatermarkStyle
            || annotationShadowsEnabled != cleanAnnotationShadowsEnabled
            // Without a region the dim changes nothing in the output.
            || (spotlightDimStrength != cleanSpotlightDimStrength
                && annotations.contains { $0.tool == .spotlight })
    }

    // MARK: - Selection styling

    /// Applies color, thickness, text size, or arrow style changes to the
    /// selected annotation.
    private func applyStyleToSelection() {
        guard !isSyncingControls else { return }
        guard let selectedID,
              let index = annotations.firstIndex(where: { $0.id == selectedID })
        else { return }
        guard annotations[index].tool != .image else { return }
        let arrowStyleChanged = annotations[index].tool == .arrow
            && annotations[index].arrowStyle != arrowStyle
        let textSizeChanged = annotations[index].tool == .text
            && annotations[index].textSize != textSize
        // Marks without a thickness control keep theirs, so picking one never
        // records an edit nobody made.
        let usesStroke = ScreenshotSupport.selectionStyle(for: annotations[index]).stroke != nil
        let strokeChanged = usesStroke && annotations[index].stroke != stroke
        guard annotations[index].color != color
                || annotations[index].customColor != customColor
                || strokeChanged
                || arrowStyleChanged
                || textSizeChanged
        else { return }
        if selectedID != newTextID { registerUndo() }
        annotations[index].color = color
        annotations[index].customColor = customColor
        if usesStroke { annotations[index].stroke = stroke }
        if annotations[index].tool == .arrow {
            if arrowStyleChanged, arrowStyle == .scribbly {
                annotations[index].scribbleSeed = ScreenshotSupport.randomScribbleSeed()
            }
            annotations[index].arrowStyle = arrowStyle
        }
        if annotations[index].tool == .text {
            annotations[index].textSize = textSize
            reflowText(at: index)
        }
    }

    private func applyBlurToSelection() {
        guard let selectedID,
              let index = annotations.firstIndex(where: { $0.id == selectedID }),
              annotations[index].tool == .pixelate
        else { return }
        let mark = annotations[index]
        guard mark.blurLevel != blurLevel
                || mark.blurStyle != blurStyle
                || mark.blurTextOnly != blurTextOnly
        else { return }
        // The sample must exist before the mark points at it, or the redraw
        // would show the area uncovered. Without one the area keeps its look.
        guard ensureBlurSample(blurStyle, level: blurLevel) else {
            self.selectedID = nil
            syncControls(to: mark)
            self.selectedID = selectedID
            return
        }
        registerUndo()
        annotations[index].blurLevel = blurLevel
        annotations[index].blurStyle = blurStyle
        annotations[index].blurTextOnly = blurTextOnly
        ensureBlurSamplesForAnnotations()
    }

    /// Copies only the controls that have meaning for the picked annotation.
    /// Unused values remain available as defaults for the next new mark.
    private func syncControls(to annotation: ScreenshotSupport.Annotation) {
        let style = ScreenshotSupport.selectionStyle(for: annotation)
        // These assignments drive their own didSets; suppressing them keeps
        // the picked mark's style from being written back as an edit.
        isSyncingControls = true
        defer { isSyncingControls = false }
        if let color = style.color {
            self.color = color
            self.customColor = style.customColor
        }
        if let stroke = style.stroke { self.stroke = stroke }
        if let textSize = style.textSize { self.textSize = textSize }
        if let blurLevel = style.blurLevel { self.blurLevel = blurLevel }
        if let blurStyle = style.blurStyle { self.blurStyle = blurStyle }
        if let blurTextOnly = style.blurTextOnly { self.blurTextOnly = blurTextOnly }
        if let arrowStyle = style.arrowStyle { self.arrowStyle = arrowStyle }
        if annotation.tool == .sticker {
            sticker = ScreenshotSupport.StickerID.sanitized(annotation.text)
        }
    }

    // MARK: - Eyedropper

    func beginColorPicking() {
        isPickingColor = true
        colorHoverPoint = nil
        colorCopiedAt = nil
        NSCursor.crosshair.set()
    }

    func cancelColorPicking() {
        isPickingColor = false
        colorHoverPoint = nil
        NSCursor.arrow.set()
    }

    /// The capture's color at an image pixel, converted to sRGB; nil off the
    /// image or when the pixel cannot be read.
    func sampledColor(at point: CGPoint) -> ScreenshotSupport.RGB? {
        let x = Int(point.x)
        let y = Int(point.y)
        guard x >= 0, y >= 0, x < baseImage.width, y < baseImage.height,
              let sampled = QuickToolsSupport.sampledColor(in: baseImage, x: x, y: y),
              let srgb = sampled.usingColorSpace(.sRGB)
        else { return nil }
        return ScreenshotSupport.RGB(red: Double(srgb.redComponent),
                                     green: Double(srgb.greenComponent),
                                     blue: Double(srgb.blueComponent))
    }

    /// Commits the pixel under the pointer. The mode stays on so the next
    /// press can try another pixel without reaching for the button again.
    func applyPickedColor(at point: CGPoint) {
        guard let picked = sampledColor(at: point) else { return }
        lastCustomColor = picked
        customColor = picked
    }

    func copyHoveredColor(asRGB: Bool = false) -> Bool {
        guard isPickingColor,
              let point = colorHoverPoint,
              let picked = sampledColor(at: point)
        else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(asRGB ? picked.cssText : picked.hexString, forType: .string)
        colorCopiedAt = Date()
        return true
    }

    // MARK: - Gestures (image-pixel coordinates)

    func beginDrag(at point: CGPoint) {
        dragStart = point
        dragRegistered = false
        editingSelectedAnnotation = false
        // A spotlight region claims only its handles and edge, so a drag
        // inside the one just drawn lights another region.
        if tool != .select, tool != .crop, tool != .expandCanvas,
           selectedAnnotationOwns(point, includingInterior: tool != .spotlight) {
            editingSelectedAnnotation = true
            beginSelectDrag(at: point)
            return
        }
        if tool != .select, tool != .crop, tool != .expandCanvas {
            selectedID = nil
        }
        switch tool {
        case .select:
            beginSelectDrag(at: point)
        case .crop:
            let bounds = CGRect(origin: .zero, size: imageSize)
            if let draft = cropDraft,
               let handle = ScreenshotSupport.handle(at: point, rect: draft,
                                                     tolerance: 14 * scale) {
                activeHandle = handle
                cropResizeOrigin = draft
                cropLoupePoint = handle.position(in: draft)
            } else if let draft = cropDraft,
                      ScreenshotSupport.startsNewCropSelection(
                        at: point, draft: draft, within: bounds) {
                cropSelectionOrigin = draft
            } else if let draft = cropDraft, draft.contains(point) {
                cropMoveOrigin = draft
            }
        case .arrow, .line:
            let annotation = ScreenshotSupport.Annotation(
                tool: tool, points: [point, point], color: color, customColor: customColor,
                stroke: stroke,
                arrowStyle: arrowStyle)
            annotations.append(annotation)
            draftID = annotation.id
        case .freehand:
            let annotation = ScreenshotSupport.Annotation(
                tool: tool, points: [point], color: color, customColor: customColor,
                stroke: stroke)
            annotations.append(annotation)
            draftID = annotation.id
        case .rect, .ellipse, .highlight, .pixelate, .redact, .spotlight:
            if tool == .pixelate { ensureBlurSample(blurStyle, level: blurLevel) }
            let annotation = ScreenshotSupport.Annotation(
                tool: tool, rect: CGRect(origin: point, size: .zero),
                color: color, customColor: customColor, stroke: stroke, blurLevel: blurLevel,
                blurStyle: blurStyle, blurTextOnly: blurTextOnly)
            annotations.append(annotation)
            draftID = annotation.id
        case .expandCanvas:
            expansionRejected = false
            expansionDraft = CGRect(origin: .zero, size: imageSize)
            expansionHandle = ScreenshotCanvasSupport.expansionHandle(at: point,
                rect: CGRect(origin: .zero, size: imageSize),
                tolerance: ScreenshotCanvasSupport.expansionGripReach / max(currentDisplayZoom, 0.001))
            expansionStartPoint = expansionHandle == nil ? nil : point
        case .text, .sticker, .counter, .image:
            break
        }
    }

    private func beginSelectDrag(at point: CGPoint) {
        if let selectedID,
           let selected = annotations.first(where: { $0.id == selectedID }) {
            let tolerance = 12 * scale
            if selected.tool.resizesWithHandles,
               let handle = selected.tool == .image
                    ? ScreenshotCanvasSupport.imageHandle(at: point, rect: selected.rect, tolerance: tolerance)
                    : ScreenshotSupport.handle(at: point, rect: selected.rect, tolerance: tolerance) {
                activeHandle = handle
                moveOrigin = selected.rect
                return
            }
            if selected.points.count >= 2 {
                if hypot(point.x - selected.points[0].x, point.y - selected.points[0].y) < tolerance {
                    activeHandle = .topLeft
                    movePoints = selected.points
                    return
                }
                if hypot(point.x - selected.points[1].x, point.y - selected.points[1].y) < tolerance {
                    activeHandle = .bottomRight
                    movePoints = selected.points
                    return
                }
            }
        }
        let hitID = hitTest(point)
        self.selectedID = nil
        if let hitID, let hit = annotations.first(where: { $0.id == hitID }) {
            syncControls(to: hit)
            self.selectedID = hitID
            moveOrigin = hit.rect
            movePoints = hit.points
            clearTextSelection()
        } else if let word = wordIndex(at: point) {
            // A drag over recognized text selects intersecting words.
            textSelectionAnchor = point
            selectedWordIndexes = [word]
        }
    }

    func continueDrag(to point: CGPoint) {
        if editingSelectedAnnotation {
            continueSelectDrag(to: point)
            return
        }
        switch tool {
        case .select:
            continueSelectDrag(to: point)
        case .crop:
            let bounds = CGRect(origin: .zero, size: imageSize)
            if let handle = activeHandle, let origin = cropResizeOrigin {
                let rect = ScreenshotSupport.resizedRect(origin, dragging: handle, to: point)
                let snapped = ScreenshotSupport.pixelSnappedCropRect(rect, within: bounds)
                cropDraft = snapped
                cropLoupePoint = handle.position(in: snapped)
            } else if cropSelectionOrigin != nil {
                cropDraft = ScreenshotSupport.pixelSnappedCropRect(
                    ScreenshotSupport.selectionRect(from: dragStart, to: point),
                    within: bounds)
            } else if let origin = cropMoveOrigin {
                let delta = CGPoint(x: point.x - dragStart.x, y: point.y - dragStart.y)
                cropDraft = ScreenshotSupport.pixelSnappedCropRect(
                    ScreenshotSupport.movedRect(origin, by: delta, within: bounds),
                    within: bounds)
            }
        case .arrow, .line:
            updateDraft { $0.points = [dragStart, point] }
        case .freehand:
            updateDraft { $0.points.append(point) }
        case .rect, .ellipse, .highlight, .pixelate, .redact, .spotlight:
            updateDraft { $0.rect = ScreenshotSupport.selectionRect(from: dragStart, to: point) }
        case .expandCanvas:
            if let handle = expansionHandle, let start = expansionStartPoint {
                let anchor = handle.position(in: CGRect(origin: .zero, size: imageSize))
                let target = CGPoint(x: anchor.x + point.x - start.x, y: anchor.y + point.y - start.y)
                expansionDraft = ScreenshotCanvasSupport.expandedRect(size: imageSize, handle: handle, point: target)
                expansionRejected = expansionDraft == nil
            }
        case .text, .sticker, .counter, .image:
            break
        }
    }

    private func continueSelectDrag(to point: CGPoint) {
        if let anchor = textSelectionAnchor {
            selectedWordIndexes = ScreenshotSupport.wordSelection(
                anchor: anchor, current: point, boxes: textWords.map(\.rect))
            return
        }
        guard let selectedID,
              let index = annotations.firstIndex(where: { $0.id == selectedID })
        else { return }
        if !dragRegistered {
            registerUndo()
            dragRegistered = true
        }
        if let handle = activeHandle {
            if annotations[index].points.count >= 2 {
                var points = movePoints
                if handle == .topLeft { points[0] = point } else { points[1] = point }
                annotations[index].points = points
            } else {
                annotations[index].rect = annotations[index].tool == .image
                    ? ScreenshotCanvasSupport.resizedImageRect(moveOrigin, handle: handle, point: point)
                    : ScreenshotSupport.resizedRect(moveOrigin, dragging: handle, to: point)
            }
            return
        }
        let delta = CGPoint(x: point.x - dragStart.x, y: point.y - dragStart.y)
        if annotations[index].tool == .image {
            // Whole pixels, so the moved layer still exports pixel for pixel.
            annotations[index].rect = CGRect(origin: CGPoint(x: (moveOrigin.minX + delta.x).rounded(),
                                                             y: (moveOrigin.minY + delta.y).rounded()),
                                             size: moveOrigin.size)
        } else if annotations[index].points.isEmpty {
            annotations[index].rect = moveOrigin.offsetBy(dx: delta.x, dy: delta.y)
            reflowText(at: index)
        } else {
            annotations[index].points = movePoints.map {
                CGPoint(x: $0.x + delta.x, y: $0.y + delta.y)
            }
        }
    }

    /// `isTap` is decided by the view in screen points, so a click stays a
    /// click at any zoom level; deciding it here in image pixels made taps
    /// on zoomed-out Retina captures read as drags (the text tool bug).
    func endDrag(at point: CGPoint, isTap: Bool) {
        defer {
            draftID = nil
            activeHandle = nil
            cropResizeOrigin = nil
            cropMoveOrigin = nil
            cropSelectionOrigin = nil
            cropLoupePoint = nil
            dragRegistered = false
            editingSelectedAnnotation = false
        }
        if editingSelectedAnnotation {
            finishSelectDrag(at: point, isTap: isTap)
            return
        }
        switch tool {
        case .text:
            guard isTap else { return }
            if selectExistingAnnotation(at: point) { return }
            // A tap hugging the right edge keeps room to write before the
            // lines have to turn over; it starts a little left instead of
            // becoming a one-character column.
            var origin = point
            let minimumWrap = 120 * scale
            if origin.x > imageSize.width - minimumWrap {
                origin.x = max(0, imageSize.width - minimumWrap)
            }
            let wrap = ScreenshotSupport.textWrapWidth(originX: origin.x,
                                                       imageWidth: imageSize.width,
                                                       scale: scale)
            var annotation = ScreenshotSupport.Annotation(
                tool: .text, color: color, customColor: customColor, stroke: stroke,
                textSize: textSize)
            annotation.rect = ScreenshotRenderer.textBounds("", at: origin, textSize: textSize,
                                                            scale: scale, wrapWidth: wrap)
            annotations.append(annotation)
            newTextID = annotation.id
            selectedID = annotation.id
            editingTextID = annotation.id
        case .sticker:
            guard isTap else { return }
            if selectExistingAnnotation(at: point) { return }
            registerUndo()
            let bounds = CGRect(origin: .zero, size: imageSize)
            let side = ScreenshotSupport.stickerSide(for: imageSize, scale: scale)
            let annotation = ScreenshotSupport.Annotation(
                tool: .sticker,
                rect: ScreenshotSupport.stickerRect(centeredAt: point,
                                                     side: side,
                                                     within: bounds),
                text: sticker.rawValue,
                color: color,
                customColor: customColor,
                stroke: stroke)
            annotations.append(annotation)
            selectedID = annotation.id
        case .counter:
            guard isTap else { return }
            if selectExistingAnnotation(at: point) { return }
            registerUndo()
            let annotation = ScreenshotSupport.Annotation(
                tool: .counter,
                rect: CGRect(x: point.x, y: point.y, width: 0, height: 0),
                color: color, customColor: customColor, stroke: stroke, number: 1)
            annotations.append(annotation)
            annotations = ScreenshotSupport.renumberingCounters(annotations)
            selectedID = annotation.id
        case .arrow, .line, .rect, .ellipse, .highlight, .pixelate, .redact, .spotlight, .freehand:
            if let draftID { finishDrawing(draftID, isTap: isTap) }
            if isTap { _ = selectExistingAnnotation(at: point) }
        case .expandCanvas:
            if expansionRejected {
                NSSound.beep()
            } else if let draft = expansionDraft, draft.size != imageSize {
                if !commitCanvasExpansion(to: draft) { NSSound.beep() }
            }
            cancelCanvasExpansion()
        case .image:
            break
        case .select:
            finishSelectDrag(at: point, isTap: isTap)
        case .crop:
            if isTap, let origin = cropSelectionOrigin {
                cropDraft = origin
            }
        }
    }

    /// A click only selects. It must leave both directions of history intact.
    private func finishDrawing(_ id: UUID, isTap: Bool) {
        if isTap {
            annotations.removeAll { $0.id == id }
        } else {
            registerUndo(excluding: id)
            selectedID = id
        }
    }

    /// The visible selection remains directly editable after creation. A new
    /// tool or a gesture outside it ends that priority and creates normally.
    /// Without the interior, an area mark answers only at its handles and edge.
    func selectedAnnotationOwns(_ point: CGPoint, includingInterior: Bool = true) -> Bool {
        guard let selectedID,
              let selected = annotations.first(where: { $0.id == selectedID })
        else { return false }
        let tolerance = 12 * scale
        if selected.tool.resizesWithHandles,
           (selected.tool == .image
                ? ScreenshotCanvasSupport.imageHandle(at: point, rect: selected.rect, tolerance: tolerance)
                : ScreenshotSupport.handle(at: point, rect: selected.rect, tolerance: tolerance)) != nil {
            return true
        }
        if selected.points.prefix(2).contains(where: {
            hypot(point.x - $0.x, point.y - $0.y) < tolerance
        }) {
            return true
        }
        return hitTest(point, includeShapeInteriors: includingInterior) == selectedID
    }

    private func finishSelectDrag(at point: CGPoint, isTap: Bool) {
        textSelectionAnchor = nil
        guard isTap, !dragRegistered else { return }
        let hitID = hitTest(point)
        self.selectedID = nil
        if let hitID, let hit = annotations.first(where: { $0.id == hitID }) {
            syncControls(to: hit)
            self.selectedID = hitID
            editingTextID = hit.tool == .text ? hitID : nil
            clearTextSelection()
        } else if let word = wordIndex(at: point) {
            selectedWordIndexes = [word]
        } else {
            clearTextSelection()
        }
    }

    /// A click on an existing mark always means "edit this", even while a
    /// creation tool is active. Real drags still create with the active tool.
    /// Sticker selection updates the style picker without mutating the mark;
    /// text enters its inline editor immediately.
    @discardableResult
    private func selectExistingAnnotation(at point: CGPoint) -> Bool {
        guard let hitID = hitTest(point, includeShapeInteriors: false),
              let hit = annotations.first(where: { $0.id == hitID })
        else {
            selectedID = nil
            return false
        }
        self.selectedID = nil
        syncControls(to: hit)
        selectedID = hitID
        editingTextID = hit.tool == .text ? hitID : nil
        clearTextSelection()
        tool = .select
        return true
    }

    private func updateDraft(_ mutate: (inout ScreenshotSupport.Annotation) -> Void) {
        guard let draftID,
              let index = annotations.firstIndex(where: { $0.id == draftID })
        else { return }
        mutate(&annotations[index])
    }

    /// `includeShapeInteriors: false` is the creation-tap variant: area
    /// shapes (boxes, ellipses, highlights, censors) only answer near their
    /// edge, so their inside stays free for placing a new text, sticker or
    /// counter — the tap that used to create one there must keep doing so.
    func hitTest(_ point: CGPoint, includeShapeInteriors: Bool = true) -> UUID? {
        let tolerance = 10 * scale
        for annotation in annotations.reversed() {
            switch annotation.tool {
            case .arrow, .line:
                guard annotation.points.count >= 2 else { continue }
                if ScreenshotSupport.distance(from: point,
                                              toSegment: annotation.points[0],
                                              annotation.points[1])
                    <= tolerance + annotation.stroke.width * scale / 2 {
                    return annotation.id
                }
            case .freehand:
                for pathPoint in annotation.points
                where hypot(point.x - pathPoint.x, point.y - pathPoint.y) <= tolerance {
                    return annotation.id
                }
            case .counter:
                let radius = ScreenshotSupport.counterDiameter(for: annotation.renderReferenceSize ?? imageSize, scale: 1) / 2
                if hypot(point.x - annotation.rect.midX, point.y - annotation.rect.midY)
                    <= radius + 4 * scale {
                    return annotation.id
                }
        case .rect, .ellipse, .highlight, .pixelate, .redact, .spotlight:
                let outer = annotation.rect.insetBy(dx: -tolerance / 2, dy: -tolerance / 2)
                guard outer.contains(point) else { continue }
                if includeShapeInteriors {
                    return annotation.id
                }
                // Edge ring only: a shape too small to have a meaningful
                // interior stays fully tappable.
                let inner = annotation.rect.insetBy(dx: tolerance, dy: tolerance)
                if inner.isEmpty || inner.width <= 0 || inner.height <= 0
                    || !inner.contains(point) {
                    return annotation.id
                }
            case .image:
                if includeShapeInteriors,
                   annotation.rect.insetBy(dx: -tolerance / 2, dy: -tolerance / 2).contains(point) {
                    return annotation.id
                }
            case .text, .sticker:
                if annotation.rect.insetBy(dx: -tolerance / 2, dy: -tolerance / 2)
                    .contains(point) {
                    return annotation.id
                }
            case .select, .crop, .expandCanvas:
                continue
            }
        }
        return nil
    }

    func cancelCanvasExpansion() {
        expansionDraft = nil
        expansionHandle = nil
        expansionStartPoint = nil
        expansionRejected = false
    }

    /// Escape backs out of Expand canvas the way it backs out of crop: a drag
    /// in progress is dropped first, then the tool itself is left, so the
    /// editor only closes once there is nothing left to leave.
    func leaveCanvasExpansion() {
        if expansionDraft != nil || expansionRejected {
            cancelCanvasExpansion()
        } else {
            tool = .select
        }
    }

    // MARK: - Edits

    func deleteSelected() {
        guard let selectedID else { return }
        guard annotations.contains(where: { $0.id == selectedID }) else { return }
        registerUndo()
        annotations.removeAll { $0.id == selectedID }
        annotations = ScreenshotSupport.renumberingCounters(annotations)
        self.selectedID = nil
        editingTextID = nil
        if newTextID == selectedID { newTextID = nil }
    }

    /// Moves the selected annotation one step through the drawing order, so a
    /// box drawn last can sit behind text written first. Counters are numbered
    /// by their place in the array, so moving one past another renumbers both,
    /// the same way deleting one already does.
    func moveSelected(_ move: ScreenshotSupport.LayerMove) {
        guard let selectedID else { return }
        let reordered = ScreenshotSupport.reordering(annotations, moving: selectedID, move)
        guard reordered.map(\.id) != annotations.map(\.id) else { return }
        registerUndo()
        annotations = ScreenshotSupport.renumberingCounters(reordered)
    }

    private var trimmedEditingText: String {
        editingText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasPendingTextChanges: Bool {
        guard let editingTextID,
              let annotation = annotations.first(where: { $0.id == editingTextID }) else { return false }
        return trimmedEditingText != annotation.text
    }

    func commitText(_ id: UUID) {
        guard editingTextID == id,
              let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = trimmedEditingText
        editingTextID = nil
        let isNew = newTextID == id
        if isNew, trimmed.isEmpty {
            annotations.remove(at: index)
            if selectedID == id { selectedID = nil }
            newTextID = nil
            refreshDirtyState()
            return
        }
        guard annotations[index].text != trimmed else {
            newTextID = nil
            return
        }
        registerUndo(excluding: isNew ? id : nil)
        guard !trimmed.isEmpty else {
            annotations.remove(at: index)
            if selectedID == id { selectedID = nil }
            return
        }
        annotations[index].text = trimmed
        reflowText(at: index)
        newTextID = nil
    }

    /// 文字按当前位置到截图右边缘的距离折行；编辑态用同一公式，移动、裁切、
    /// 扩图后都要走这里，避免提交后的渲染和输入框各用一套宽度导致溢出。
    private func reflowText(at index: Int) {
        guard annotations.indices.contains(index), annotations[index].tool == .text else { return }
        let wrap = ScreenshotSupport.textWrapWidth(originX: annotations[index].rect.minX,
                                                   imageWidth: imageSize.width,
                                                   scale: scale)
        annotations[index].rect = ScreenshotRenderer.textBounds(
            annotations[index].text,
            at: annotations[index].rect.origin,
            textSize: annotations[index].textSize,
            scale: scale,
            wrapWidth: wrap)
    }

    private func reflowTexts() {
        for index in annotations.indices where annotations[index].tool == .text {
            reflowText(at: index)
        }
    }

    func applyCrop() {
        guard let draft = cropDraft else {
            tool = .select
            return
        }
        let cropRect = ScreenshotSupport.pixelSnappedCropRect(
            draft,
            within: CGRect(origin: .zero, size: imageSize))
        guard cropRect != CGRect(origin: .zero, size: imageSize),
              cropRect.width >= 8, cropRect.height >= 8,
              let crop = baseImage.cropping(to: cropRect)
        else {
            tool = .select
            return
        }
        // The crop keeps its own pixels, so the frame it came from can go.
        let cropped = ScreenshotSupport.independentImage(crop) ?? crop
        registerUndo()
        let previousImage = baseImage
        baseImage = cropped
        pixelated = [:]
        softBlurred = [:]
        clearTextSelection()
        let croppedBounds = CGRect(origin: .zero, size: CGSize(width: cropped.width,
                                                               height: cropped.height))
        textWords = textWords.compactMap { word in
            let moved = word.rect.offsetBy(dx: -cropRect.minX, dy: -cropRect.minY)
            guard moved.intersects(croppedBounds) else { return nil }
            return ScreenshotSupport.RecognizedWord(text: word.text, rect: moved, line: word.line)
        }
        // Moved runs still cover the cropped capture's text, including what
        // the words alone miss, and stay once it is read again. If the old
        // one was never read, text only areas keep waiting for recognition.
        let previousCarried = carriedRuns[ObjectIdentifier(previousImage)]
        textRuns = ScreenshotSupport.croppedRuns(textRuns, by: cropRect)
        if let carried = textRuns ?? ScreenshotSupport.croppedRuns(previousCarried, by: cropRect), !carried.isEmpty {
            carriedRuns[ObjectIdentifier(cropped)] = carried
        }
        pruneCarriedRuns()
        annotations = annotations.map { annotation in
            var moved = annotation
            moved.rect = annotation.rect.offsetBy(dx: -cropRect.minX, dy: -cropRect.minY)
            moved.points = annotation.points.map {
                CGPoint(x: $0.x - cropRect.minX, y: $0.y - cropRect.minY)
            }
            return moved
        }
        reflowTexts()
        ensureBlurSamplesForAnnotations()
        cropDraft = nil
        selectedID = nil
        tool = .select
        recognizeText()
        recognizeQRCodes()
    }

    // MARK: - Output

    func exportImage(withBackdrop: Bool = true) -> ScreenshotRenderer.Export? {
        ensureBlurSamplesForAnnotations()
        let downscale = UserDefaults.standard.bool(forKey: DefaultsKey.screenshotDownscale)
        // In place the capture leaves exactly as it came: without the
        // backdrop, and without the corner rounding that belongs to it.
        var style = inlineMode ? ScreenshotSupport.BackdropStyle() : backdropStyle.sanitized()
        let fill: ScreenshotRenderer.BackdropFill = (withBackdrop && !inlineMode) ? backdropFill : .none
        var bare = false
        if case .none = fill {
            // Corner rounding belongs to the backdrop card; a capture with
            // nothing behind it keeps its own square corners.
            bare = true
            style.cornerRadius = 0
        }
        // With nothing to paint over it and nothing behind it, the picture is
        // handed over as it is: the same pixels in the same color space,
        // rather than a copy that has been through the renderer.
        if bare, annotations.isEmpty, !showsWatermark, !downscale {
            return ScreenshotRenderer.Export(image: baseImage, scale: scale)
        }
        return ScreenshotRenderer.renderExport(
            baseImage: baseImage,
            annotations: annotations,
            blurSources: blurSources,
            scale: scale,
            annotationShadowsEnabled: annotationShadowsEnabled,
            watermark: watermarkStyle,
            watermarkImage: watermarkImage,
            style: style,
            fill: fill,
            downscaleTo1x: downscale,
            spotlightDimStrength: spotlightDimStrength)
    }

    /// Makes the sample a blur area of this style and level paints from, and
    /// says whether it is there. Erasing reads the capture and needs none.
    @discardableResult
    private func ensureBlurSample(_ style: ScreenshotSupport.BlurStyleID, level: Int) -> Bool {
        switch style {
        case .pixelate:
            if pixelated[level] == nil {
                pixelated[level] = ScreenshotRenderer.pixelatedImage(from: baseImage, level: level)
            }
            return pixelated[level] != nil
        case .blur:
            if softBlurred[level] == nil {
                softBlurred[level] = ScreenshotRenderer.softBlurredImage(from: baseImage, level: level)
            }
            return softBlurred[level] != nil
        case .erase:
            return true
        }
    }

    /// Keeps a sample for each style and level in use and drops the rest.
    private func ensureBlurSamplesForAnnotations() {
        let mosaicLevels = ScreenshotSupport.mosaicLevels(for: annotations)
        let softBlurLevels = ScreenshotSupport.softBlurLevels(for: annotations)
        pixelated = pixelated.filter { mosaicLevels.contains($0.key) }
        softBlurred = softBlurred.filter { softBlurLevels.contains($0.key) }
        for level in mosaicLevels { ensureBlurSample(.pixelate, level: level) }
        for level in softBlurLevels { ensureBlurSample(.blur, level: level) }
    }
}

// MARK: - Window controller

/// Hosts one editor window per capture and owns everything with a side
/// effect: clipboard, files, pins, text recognition and the close-confirm.
final class ScreenshotEditorController: NSObject, NSWindowDelegate, ObservableObject {
    let model: ScreenshotEditorModel
    let sourceFormat: MediaImageFormat
    var window: NSWindow? {
        didSet { onWindowChanged?() }
    }
    /// 自测观察点：窗口出现/消失回调。
    var onWindowChanged: (() -> Void)?
    /// Cocoa-global rect of the region the inline editor is pinned over.
    private(set) var inlineRegion: CGRect?
    /// The region when a border drag began. Change events carry a total
    /// translation, so measuring from here keeps rounding out of the loop.
    private var inlineMoveStartRegion: CGRect?
    /// Window origin minus region origin, fixed at presentation: the window is
    /// wider/taller than the canvas (strip slot, screen clamping), so this is
    /// what turns a window position back into the region it shows.
    private var windowOriginOffsetFromRegion: CGSize?
    /// True from the rim's mouse-down to its mouse-up.
    private var isMovingInlineRegion = false
    /// 拖边调整选区的起点快照与冻结画面来源，松手即清。
    private var inlineResizeSession: InlineResizeSession?
    private var isResizingInlineRegion = false
    /// 拖边期间接管拖动与松手的本地事件监视器（视图重建也不中断）。
    private var inlineResizeMonitor: Any?
    /// The display the pinned region sits on, for a scrolling-capture re-run.
    private(set) var inlineDisplayID: CGDirectDisplayID?
    /// The frozen display image the selection dim showed, painted under the
    /// in-place mask so the hand-off from the selection panels swaps no
    /// pixels around the region. nil for synthetic captures.
    private(set) var backdropImage: CGImage?
    /// Whether the inline tool strip sits above the region (no room below).
    /// When `stripInside` it names the inner edge instead: true = the strip
    /// hugs the region's top edge, false = its bottom edge.
    @Published private(set) var toolbarAbove = false
    /// Neither side of the region has room for the strip's pills (a near or
    /// exactly full-screen region): the strip then lands INSIDE the region,
    /// hugging the edge with more space, over the canvas. The window stays
    /// exactly the region, so nothing escapes the screen and the drag handle
    /// can move the strip out of the way.
    @Published private(set) var stripInside = false
    /// The canvas's leading inset inside the window: zero while the window
    /// centers on the region, positive once the screen edge clamps it. The
    /// canvas must land on the region's pixels whatever the window does.
    @Published private(set) var canvasLeadingInset: CGFloat = 0
    /// Width of the in-place window; the strip lays its pills out against it.
    @Published private(set) var inlineWindowWidth: CGFloat = ScreenshotEditorController.inlineStripTargetWidth
    /// On-screen size of the editable region (Cocoa points). View draws the
    /// canvas at this size; resize and move keep it in step with `inlineRegion`.
    @Published private(set) var inlineCanvasSize: CGSize = .zero
    /// A scrolling result card owns a detached stage, not the captured pixels:
    /// the edges stay fixed instead of re-cropping a region.
    private(set) var isDetachedCard = false
    /// The borderless pinned surface cannot host the discard-confirmation
    /// alert, so close requests pass straight through.
    private(set) var isInline = false
    /// 松手立起编辑面但还没出图：这个状态下复制 / 保存 / 贴图 / 分享才算一次截屏。
    private var isAwaitingCapture = false
    /// 松手那一刻这张图的原始描述，登记时用它保持合成标记与来源格式。
    private var pendingCapture: ScreenshotSelectionController.Capture?
    /// 自测观察点：就地工具条各部分的实测位置，窗口内容坐标（原点在左上角）。
    struct InlineLayoutProbe {
        var canvas: CGRect?
        var primaryPill: CGRect?
        var cancelButton: CGRect?
        var confirmButton: CGRect?
        var scrollingButton: CGRect?
        var recordingButton: CGRect?
        var dragHandle: CGRect?
        var chipRow: CGRect?
        var chipCount = 0
        var chipFrames: [Int: CGRect] = [:]
    }
    var inlineLayoutProbe = InlineLayoutProbe()
    /// The selection's dim, kept alive while the capture is edited in place:
    /// one panel per screen with a hole over the region.
    private var maskPanels: [NSPanel] = []
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var pointerMonitor: Any?
    private var middleDragMonitor: Any?
    private var pickCancelMonitor: Any?
    private var middleDragLast: CGPoint?
    /// The canvas viewport's scroll position; the pan gestures and the
    /// AppKit scroll view they move share it.
    let canvasScroll = CanvasScrollController()

    var protectedWindowIDs: Set<CGWindowID> {
        var ids: Set<CGWindowID> = []
        if let window, window.isVisible, window.windowNumber > 0 {
            ids.insert(CGWindowID(window.windowNumber))
        }
        for panel in maskPanels where panel.isVisible && panel.windowNumber > 0 {
            ids.insert(CGWindowID(panel.windowNumber))
        }
        return ids
    }
    private var strings: ScreenshotFeatureStrings {
        FeatureStrings.screenshot(L10n.shared.language)
    }

    init(capture: ScreenshotSelectionController.Capture) {
        model = ScreenshotEditorModel(image: capture.image, scale: capture.scale)
        sourceFormat = capture.sourceFormat
        backdropImage = capture.backdropImage
        super.init()
    }

    /// Room the in-place tool strip reserves under (or above) the region.
    static let inlineStripHeight: CGFloat = 150
    /// The in-place dim shares the selection's black (see
    /// `ScreenshotSupport.selectionDimBlack`): the region pops against it and
    /// the screen around it reads as one mask, with no shift at hand-off from
    /// the selection panels.
    static let inlineMaskAlpha: CGFloat = ScreenshotSupport.selectionDimBlack
    /// The in-place surfaces ride just under the pop-up level (101): high
    /// enough that the mask keeps covering the menu bar and the Dock — the
    /// selection dim covers them, and a lower mask would flash them bright
    /// at the hand-off from the selection panels — but low enough that the
    /// strip's own menus and popovers (101+) still open above it.
    static let inlineEditorLevel = ScreenshotSupport.captureControlsLevel
    static let inlineMaskLevel = ScreenshotSupport.captureMaskLevel
    /// Narrow regions still carry a readable tool strip.
    static let inlineMinWindowWidth: CGFloat = 480

    /// The strip's window takes this width when the region is narrower, so
    /// the pills never wrap and no tool hides in the overflow. A screen
    /// narrower than this still clamps the window.
    static let inlineStripTargetWidth: CGFloat = 900

    /// What the strip's pills actually need: the primary pill, the chip row
    /// and the gap between them. The side is chosen by this, not by the whole
    /// 150pt slot — the slot's spare tail may overflow off the screen
    /// harmlessly, while the pills themselves must stay on it.
    static let inlineStripContentHeight: CGFloat = 112

    /// The pinned surface sits at the status-bar level: above the Dock and
    /// the menu bar, so while a capture is pinned nothing outside it — the
    /// Dock, the menu bar, a status item — takes a click; escape or ✕ ends
    /// the pin and hands the screen back. Below the pop-up level (101), so
    /// menus and popovers still open above it. (The editing-time mask rides
    /// higher — see `inlineMaskLevel`.)
    static let inlineSurfaceLevel = NSWindow.Level.statusBar

    /// The strip's free side for a region, given the space on each edge:
    /// below first, then above, else inside at the roomier edge. Pure so the
    /// self-test can pin the decision.
    static func stripPlacement(spaceBelow: CGFloat, spaceAbove: CGFloat)
        -> (inside: Bool, above: Bool) {
        if spaceBelow >= inlineStripContentHeight { return (false, false) }
        if spaceAbove >= inlineStripContentHeight { return (false, true) }
        return (true, spaceAbove > spaceBelow)
    }

    /// Pins the editor over the captured region: borderless and transparent,
    /// the canvas lands exactly on the frozen pixels and the tool strip
    /// floats just outside them, the way modern capture tools annotate.
    func showInline(in anchorRect: CGRect) {
        presentInline(canvas: anchorRect, source: anchorRect)
    }

    /// A scrolling capture's result: the stitched page itself in a card
    /// beside the region the person chose. The selection is finished, so its
    /// mask goes with it — no bright hole stays behind — and the strip rides
    /// with the card.
    func showResultCard(in region: CGRect) {
        let screen = NSScreen.screens.first { $0.frame.intersects(region) } ?? NSScreen.main
        let visible = screen?.frame ?? NSScreen.pointerVisibleFrame
        let card = ScreenshotSupport.resultCardFrame(imageSize: model.pointSize,
                                                     visibleFrame: visible)
        // The card gives the page its working width; whatever runs past the
        // card's height scrolls inside it.
        model.zoomOverride = card.width / max(1, CGFloat(model.imageSize.width))
        presentInline(canvas: card, source: region, detached: true)
    }

    /// Where the in-place window sits for a canvas region: window frame
    /// (Cocoa), pill-slot placement and the canvas's leading inset. Shared by
    /// the first presentation and every live resize step, so the strip can
    /// flip sides or tuck inside when the region reaches a screen edge.
    private struct InlineWindowLayout {
        let frame: CGRect
        let width: CGFloat
        let stripInside: Bool
        let toolbarAbove: Bool
        let canvasLeadingInset: CGFloat
    }

    private func inlineWindowLayout(for canvas: CGRect, screenFrame: CGRect,
                                    detached: Bool) -> InlineWindowLayout {
        let strip = Self.inlineStripHeight
        // The strip must never wrap, so the window takes the width the pills
        // need instead of the canvas's; the canvas is pinned inside the wider
        // window and the strip floats out over the dim on either side, where
        // nothing is clickable anyway. A result card is narrower than the
        // strip's target, so it takes the narrow-window layout instead.
        let targetWidth = detached ? Self.inlineMinWindowWidth : Self.inlineStripTargetWidth
        let width = min(max(canvas.width, targetWidth), screenFrame.width)
        // Side by the pills' real height: below first, then above, else
        // inside the canvas at its roomier edge.
        let spaceBelow = canvas.minY - screenFrame.minY
        let spaceAbove = screenFrame.maxY - canvas.maxY
        let placement = Self.stripPlacement(spaceBelow: spaceBelow, spaceAbove: spaceAbove)
        let height = placement.inside ? canvas.height : canvas.height + strip
        // Center the window on the canvas; a canvas near the screen edge
        // clamps the window, so the canvas carries its leading inset inside
        // the window instead of sitting centered.
        let x = min(max(canvas.midX - width / 2, screenFrame.minX),
                    max(screenFrame.maxX - width, screenFrame.minX))
        // Window coordinates run bottom-up from the primary screen's
        // bottom edge, so the canvas's TOP edge is its maxY. Inside mode
        // pins the window to the canvas itself; outside modes let the
        // slot's spare tail overflow off-screen — the pills stay on it.
        let top = placement.inside
            ? canvas.maxY
            : (placement.above ? canvas.maxY + strip : canvas.maxY)
        return InlineWindowLayout(
            frame: CGRect(x: x, y: top - height, width: width, height: height),
            width: width,
            stripInside: placement.inside,
            toolbarAbove: placement.above,
            canvasLeadingInset: canvas.minX - x)
    }

    /// Shared by the in-place presentations: `canvas` is where the capture is
    /// drawn, `source` the region a re-run of the scrolling capture would use.
    /// `detached` marks a result card: it owns the screen on its own, so the
    /// selection's dim (and its bright hole) does not come along.
    private func presentInline(canvas: CGRect, source: CGRect, detached: Bool = false) {
        model.inlineMode = true
        isDetachedCard = detached
        let screen = NSScreen.screens.first { $0.frame.intersects(canvas) } ?? NSScreen.main
        let screenFrame = screen?.frame ?? NSScreen.pointerVisibleFrame
        inlineDisplayID = screen?.displayID
        let layout = inlineWindowLayout(for: canvas, screenFrame: screenFrame, detached: detached)
        stripInside = layout.stripInside
        toolbarAbove = layout.toolbarAbove
        canvasLeadingInset = layout.canvasLeadingInset
        inlineWindowWidth = layout.width
        inlineCanvasSize = detached ? canvas.size : source.size

        let content = ScreenshotEditorView(model: model, controller: self,
                                           inlineRegionSize: canvas.size,
                                           inlineDetached: detached)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The pinned window's geometry comes from the canvas alone; the
        // hosted content must not drive the window's size or position.
        let host = NSHostingController(rootView: content)
        host.sizingOptions = []
        let window = InlineEditorWindow(contentViewController: host)
        window.styleMask = [.borderless, .fullSizeContentView]
        // The canvas shows the frozen pixels themselves; the window surface
        // outside it must disappear entirely.
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        // The strip is light whatever the system appearance, so the menus and
        // popovers it opens are light as well, and the capture itself is only
        // pixels: nothing here needs the dark theme the full editor keeps.
        window.appearance = NSAppearance(named: .aqua)
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.level = Self.inlineEditorLevel
        window.setFrame(layout.frame, display: false)
        inlineRegion = source
        isInline = true
        syncCanvasPixels()
        // The editing surface keeps the capture's dim, so a scrolling result
        // is edited under the same darkened screen the session used. The
        // selection itself is over: the mask has no bright hole left behind.
        installInlineMask(over: detached ? nil : source)
        // The window is the truth for where the card is. Any move - ours, the
        // system's, or a future path - re-cuts the mask hole through
        // `windowDidMove`, so the dim can never be left behind.
        windowOriginOffsetFromRegion = CGSize(width: layout.frame.minX - source.minX,
                                              height: layout.frame.minY - source.minY)
        // 窗口在 finishShowing 里成为可见；先把 SwiftUI 首帧排版并提交，
        // 让它上屏即是画布本体——否则头几帧是一块透明窗口，框选面板一撤
        // 就透出未压暗的桌面（与遮罩同一瞬间的闪）。
        host.view.layoutSubtreeIfNeeded()
        CATransaction.flush()
        window.animationBehavior = .none
        finishShowing(window: window, revealsBeforeActivation: true)
    }

    /// 拖边改选区时重排窗口、工具条与画布：先记下新的窗口相对选区偏移，
    /// 再改窗口 frame，`windowDidMove` 回算出的选区才等于新选区而不会把它改回去。
    private func applyInlineLayout(for region: CGRect, screen: NSScreen) {
        guard let window else { return }
        let layout = inlineWindowLayout(for: region, screenFrame: screen.frame, detached: false)
        windowOriginOffsetFromRegion = CGSize(width: layout.frame.minX - region.minX,
                                              height: layout.frame.minY - region.minY)
        inlineWindowWidth = layout.width
        stripInside = layout.stripInside
        toolbarAbove = layout.toolbarAbove
        canvasLeadingInset = layout.canvasLeadingInset
        window.setFrame(layout.frame, display: true)
    }

    /// Re-runs the pinned region as a scrolling capture. The session's mask
    /// goes up first, painting the same frozen still this editor's mask was
    /// showing; the editor's windows leave in the same call, and the capture
    /// filter already excludes them (they are protected for the whole run),
    /// so the masked screen never touches the live desktop in between.
    func startScrollingCapture() {
        guard let region = inlineRecorderRegion(),
              ScreenshotService.shared.receiveUnifiedScrollingRegion(region,
                                                                    backdrop: backdropImage)
        else { return }
        discardAndClose()
    }

    /// The same region as a screen recording: its own pixels again, the
    /// countdown, then the pill takes over. The recorder's guide goes up
    /// first, painting the frozen still this editor's mask was showing, and
    /// the editor's windows leave in the same call — the same hand-off rule
    /// as the release. A start that is refused keeps the editor up: closing it
    /// anyway would take the frame away and leave nothing behind.
    @MainActor
    func startRecordingCapture() {
        guard let region = inlineRecorderRegion(),
              ScreenRecorderService.shared.record(region,
                                                 audioOptions: RecorderSelectionAudioOptions(),
                                                 backdrop: backdropImage)
        else { return }
        discardAndClose()
    }

    /// The pinned selection as the recorder family sees it: whole display
    /// pixels, snapped even, anchored at the same Cocoa rectangle.
    private func inlineRecorderRegion() -> RecorderSupport.Region? {
        guard isInline, let region = inlineRegion, let displayID = inlineDisplayID,
              let screen = NSScreen.screens.first(where: { $0.displayID == displayID })
        else { return nil }
        let scale = screen.backingScaleFactor > 0 ? screen.backingScaleFactor : 1
        let displayPixels = CGRect(origin: .zero,
                                   size: CGSize(width: screen.frame.width * scale,
                                                height: screen.frame.height * scale))
        let pixelRect = RecorderSupport.snappedPixelRect(
            ScreenshotSupport.imagePixelRect(
                fromView: ScreenshotSupport.flippedViewRect(fromCocoa: region,
                                                            screenFrame: screen.frame),
                viewSize: screen.frame.size,
                imageSize: displayPixels.size),
            in: displayPixels)
        return RecorderSupport.Region(displayID: displayID,
                                      windowID: nil,
                                      pixelRect: pixelRect,
                                      anchorRect: region,
                                      scale: scale)
    }

    // MARK: Moving the region

    /// 松手时还没有出图：编辑面照常画出刚拍的画面并保持可编辑，只是先不登记成
    /// 一次截屏；第一次真正输出这张图时才登记（`commitPendingCaptureIfNeeded`）。
    func beginPendingCapture(_ capture: ScreenshotSelectionController.Capture) {
        isAwaitingCapture = true
        pendingCapture = capture
        syncCanvasPixels()
    }

    /// 画布该不该留空：只在就地编辑、有冻结帧、而且正在拖框/拖边时留空。松手后
    /// 必须照常画像素——整块透明的画布会把点击漏给下面的遮罩面板，编辑随之全失效；
    /// 整窗编辑器没有遮罩垫底，关掉冻结时也没有静止画面可以透出来，照旧画像素。
    private func syncCanvasPixels() {
        model.hidesPixels = ScreenshotSupport.inlineCanvasStaysBlank(
            hasFrozenBackdrop: backdropImage != nil,
            isInline: isInline,
            movingFrame: isMovingInlineRegion || isResizingInlineRegion)
    }

    /// 待确认的图终于出了：登记成一次截屏——最近捕获、图库与菜单栏提示都在这一刻。
    /// 登记用的仍是松手那一刻的原始描述（调试/自测的合成标记、来源格式都跟着）。
    private func commitPendingCaptureIfNeeded() {
        guard let pending = pendingCapture else { return }
        pendingCapture = nil
        isAwaitingCapture = false
        syncCanvasPixels()
        ScreenshotService.shared.registerDeferredCapture(
            ScreenshotSelectionController.Capture(
                image: model.baseImage,
                scale: pending.scale,
                anchorRect: inlineRegion ?? pending.anchorRect,
                backdropImage: pending.backdropImage,
                sourceFormat: pending.sourceFormat,
                synthetic: pending.synthetic,
                isScrolling: pending.isScrolling))
    }

    /// Dragging the border slides the frame over the frozen screen: the window
    /// and the mask's hole move, the pixels stay where they are — the mask's
    /// still shows through the hole while the canvas stops painting, so the
    /// screen reads as a frame sliding rather than a picture being carried.
    /// On release the canvas re-crops to where the frame landed.
    @discardableResult
    func beginInlineRegionMove() -> Bool {
        guard isInline, !isDetachedCard, !isResizingInlineRegion, let inlineRegion else {
            return false
        }
        inlineMoveStartRegion = inlineRegion
        isMovingInlineRegion = true
        syncCanvasPixels()
        return true
    }

    func moveInlineRegion(by translation: CGSize) {
        guard let start = inlineMoveStartRegion, let window, let screen = inlineScreen()
        else { return }
        let maxX = max(screen.frame.minX, screen.frame.maxX - start.width)
        let maxY = max(screen.frame.minY, screen.frame.maxY - start.height)
        let raw = CGRect(x: min(max(start.minX + translation.width, screen.frame.minX), maxX),
                         y: min(max(start.minY + translation.height, screen.frame.minY), maxY),
                         width: start.width, height: start.height)
        // 选框落在物理像素上：窗口、遮罩洞与松手后的裁切共用同一格，裁出来
        // 的像素尺寸才和框分毫不差，不会多出一像素把画面缩放软掉。
        let scale = screen.backingScaleFactor > 0 ? screen.backingScaleFactor : 1
        let moved = CGRect(
            x: screen.frame.minX + ((raw.minX - screen.frame.minX) * scale).rounded() / scale,
            y: screen.frame.minY + ((raw.minY - screen.frame.minY) * scale).rounded() / scale,
            width: start.width, height: start.height)
        let current = inlineRegion ?? start
        guard moved != current else { return }
        inlineRegion = moved
        window.setFrameOrigin(CGPoint(x: window.frame.origin.x + moved.minX - current.minX,
                                      y: window.frame.origin.y + moved.minY - current.minY))
        updateInlineMaskHole(moved)
    }

    func endInlineRegionMove() {
        guard isMovingInlineRegion else { return }
        defer {
            isMovingInlineRegion = false
            syncCanvasPixels()
        }
        guard let start = inlineMoveStartRegion else { return }
        inlineMoveStartRegion = nil
        guard let region = inlineRegion, region != start else { return }
        // 事件可能被合并：松手前再对一次洞，免得最后一帧的窗口位移没有
        // 对应的遮罩更新，松手后留下旧洞口的亮块。
        updateInlineMaskHole(region)
        reframeInlineCapture(region)
    }

    /// 边框落定后按新位置从冻结帧重新取景：这一步只换下画布要画的像素，屏幕上
    /// 一直显示的就是这块冻结画面，所以看不见任何裁切动作。
    private func reframeInlineCapture(_ region: CGRect) {
        guard let backdrop = backdropImage, let screen = inlineScreen() else { return }
        let clamped = ScreenshotSupport.snappedImagePixelRect(
            fromCocoa: region,
            container: screen.frame,
            imageSize: CGSize(width: backdrop.width, height: backdrop.height))
        guard !clamped.isEmpty, let crop = backdrop.cropping(to: clamped) else { return }
        model.reframeInline(to: crop)
    }

    // MARK: Resizing the region

    /// 拖边时从哪里重新取景：有冻结帧就从整屏冻结画面取（四边都能扩）；没有
    /// 冻结帧时只有松手那张图，只能在原图范围内收。
    private struct InlineResizeSession {
        let startRegion: CGRect
        let startImage: CGImage
        let source: CGImage
        let bounds: CGRect
        let pixelRect: (CGRect) -> CGRect
        let startPixelRect: CGRect
        let startAnnotations: [ScreenshotSupport.Annotation]
    }

    /// 拖边起点快照：起点选区、原图、取景来源与映射、起点像素框和标注。
    private func makeInlineResizeSession(region: CGRect,
                                         screen: NSScreen) -> InlineResizeSession? {
        guard region.width > 0, region.height > 0 else { return nil }
        let startImage = model.baseImage
        let session: InlineResizeSession
        if let backdrop = backdropImage {
            let screenFrame = screen.frame
            let imageSize = CGSize(width: backdrop.width, height: backdrop.height)
            guard let startPixels = optionalSnappedPixels(region, container: screenFrame,
                                                          imageSize: imageSize,
                                                          source: backdrop) else { return nil }
            session = InlineResizeSession(
                startRegion: region, startImage: startImage, source: backdrop,
                bounds: screenFrame,
                pixelRect: { rect in
                    ScreenshotSupport.snappedImagePixelRect(fromCocoa: rect,
                                                            container: screenFrame,
                                                            imageSize: imageSize)
                },
                startPixelRect: startPixels,
                startAnnotations: model.annotations)
        } else {
            let imageSize = CGSize(width: startImage.width, height: startImage.height)
            guard let startPixels = optionalSnappedPixels(region, container: region,
                                                          imageSize: imageSize,
                                                          source: startImage) else { return nil }
            session = InlineResizeSession(
                startRegion: region, startImage: startImage, source: startImage,
                bounds: region,
                pixelRect: { rect in
                    ScreenshotSupport.snappedImagePixelRect(fromCocoa: rect,
                                                            container: region,
                                                            imageSize: imageSize)
                },
                startPixelRect: startPixels,
                startAnnotations: model.annotations)
        }
        return session
    }

    private func optionalSnappedPixels(_ region: CGRect, container: CGRect,
                                       imageSize: CGSize, source: CGImage) -> CGRect? {
        let rect = ScreenshotSupport.snappedImagePixelRect(fromCocoa: region,
                                                           container: container,
                                                           imageSize: imageSize)
        guard !rect.isEmpty, rect.width >= 1, rect.height >= 1,
              source.cropping(to: rect) != nil else { return nil }
        return rect
    }

    /// 就地选框边缘的命中结果：悬停光标、光标区域与游标图都走这一份。
    func inlineResizeEdges(at point: CGPoint) -> ScreenshotSupport.InlineResizeEdges {
        guard isInline, !isDetachedCard, let region = inlineRegion else { return [] }
        return ScreenshotSupport.inlineResizeEdges(at: point, region: region,
                                                   rimWidth: ScreenshotSupport.inlineRimWidth)
    }

    /// 抓住选框的一条边或一个角开始二次调整大小。拖边期间用本地事件监视器守候
    /// 拖动与松手：窗口和工具条随新选区改位改形，SwiftUI 可能重建边缘视图，普通
    /// 视图事件会跟着中断。
    @discardableResult
    func beginInlineRegionResize(edges: ScreenshotSupport.InlineResizeEdges,
                                 at start: CGPoint) -> Bool {
        guard isInline, !isDetachedCard, !isMovingInlineRegion, !isResizingInlineRegion,
              !edges.isEmpty,
              let region = inlineRegion, let screen = inlineScreen(),
              let session = makeInlineResizeSession(region: region, screen: screen)
        else { return false }
        inlineResizeSession = session
        isResizingInlineRegion = true
        syncCanvasPixels()
        inlineResizeMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, self.isResizingInlineRegion else { return event }
            let now = NSEvent.mouseLocation
            self.resizeInlineRegion(
                by: CGSize(width: now.x - start.x, height: now.y - start.y),
                edges: edges)
            if event.type == .leftMouseUp { self.endInlineRegionResize() }
            return nil
        }
        return true
    }

    /// 拖边中的一帧：选框按被抓的边伸缩并夹在屏幕内、对齐物理像素，画布实时
    /// 换成新裁切，标注反向平移贴在原内容上，窗口、工具条与遮罩洞同步跟上。
    /// 画布本身仍不画像素（`hidesPixels`），遮罩洞里透出的冻结画面始终是那
    /// 一张，屏幕上看到的是边框在动而不是画面被裁。
    func resizeInlineRegion(by translation: CGSize,
                            edges: ScreenshotSupport.InlineResizeEdges) {
        guard isResizingInlineRegion, let session = inlineResizeSession,
              let screen = inlineScreen() else { return }
        let scale = screen.backingScaleFactor > 0 ? screen.backingScaleFactor : 1
        let raw = ScreenshotSupport.resizedInlineRegion(
            from: session.startRegion,
            translation: translation,
            edges: edges,
            within: session.bounds,
            minimumSize: ScreenshotSupport.inlineResizeMinimumSize)
        let region = ScreenshotSupport.snappedToPixels(raw, screenFrame: screen.frame, scale: scale)
        guard region != inlineRegion else { return }
        let pixelRect = session.pixelRect(region)
        let bounds = CGRect(origin: .zero,
                            size: CGSize(width: session.source.width,
                                         height: session.source.height))
        let clamped = pixelRect.intersection(bounds)
        guard !clamped.isEmpty, clamped.width >= 1, clamped.height >= 1,
              let crop = session.source.cropping(to: clamped) else { return }
        let shift = CGPoint(x: session.startPixelRect.minX - clamped.minX,
                            y: session.startPixelRect.minY - clamped.minY)
        let shifted = ScreenshotSupport.shifting(session.startAnnotations, by: shift)
        inlineRegion = region
        inlineCanvasSize = region.size
        applyInlineLayout(for: region, screen: screen)
        updateInlineMaskHole(region)
        model.previewInlineResize(to: crop, annotations: shifted)
    }

    /// 松手落定：撤销历史、缓存与识别结果绑在旧像素上，跨尺寸撤销没有意义，
    /// 统一由 `reframeInline` 清掉；选区被拖回原点时把预览原样还回去。
    func endInlineRegionResize() {
        guard isResizingInlineRegion else { return }
        if let monitor = inlineResizeMonitor {
            NSEvent.removeMonitor(monitor)
            inlineResizeMonitor = nil
        }
        let session = inlineResizeSession
        inlineResizeSession = nil
        isResizingInlineRegion = false
        defer { syncCanvasPixels() }
        InlineResizeCursor.cursor(for: inlineResizeEdges(at: NSEvent.mouseLocation)).set()
        guard let session, let region = inlineRegion else { return }
        guard region != session.startRegion else {
            model.previewInlineResize(to: session.startImage,
                                      annotations: session.startAnnotations)
            return
        }
        updateInlineMaskHole(region)
        let pixelRect = session.pixelRect(region)
        let bounds = CGRect(origin: .zero,
                            size: CGSize(width: session.source.width,
                                         height: session.source.height))
        let clamped = pixelRect.intersection(bounds)
        guard !clamped.isEmpty, clamped.width >= 1, clamped.height >= 1,
              let crop = session.source.cropping(to: clamped) else { return }
        model.reframeInline(to: crop)
    }

    private func inlineScreen() -> NSScreen? {
        if let displayID = inlineDisplayID,
           let screen = NSScreen.screens.first(where: { $0.displayID == displayID }) {
            return screen
        }
        return NSScreen.screens.first { $0.frame.intersects(inlineRegion ?? .zero) } ?? NSScreen.main
    }

    /// Same hole the mask was built with, recomputed for every display, so
    /// the dim's cutout tracks the frame while it slides. The panel is
    /// displayed on the spot: the editor window has already moved, and a
    /// deferred redraw left the old cutout on screen for a frame — the frame
    /// the user read as a shadow behind the selection.
    private func updateInlineMaskHole(_ region: CGRect) {
        for panel in maskPanels {
            guard let view = panel.contentView as? InlineMaskContentView else { continue }
            let frame = panel.frame
            let hole: CGRect
            if frame.intersects(region) {
                hole = CGRect(x: region.minX - frame.minX,
                              y: frame.height - (region.minY - frame.minY) - region.height,
                              width: region.width, height: region.height)
            } else {
                hole = .zero
            }
            guard view.hole != hole else { continue }
            view.setHole(hole)
            if panel.isVisible { panel.displayIfNeeded() }
        }
    }

    /// The classic floating editor window.
    func show() {
        let screen = NSScreen.pointerVisibleFrame
        let minimumSize = ScreenshotSupport.editorMinimumContentSize(visibleSize: screen.size)
        // The hosting view rewrites the window's size limits on its first
        // layout pass, so a contentMinSize set on the window is silently
        // lost. Declare the minimum on the hosted view and track just that:
        // the hosting controller then maintains contentMinSize itself.
        let content = ScreenshotEditorView(model: model, controller: self)
            .frame(minWidth: minimumSize.width, minHeight: minimumSize.height)
        let host = NSHostingController(rootView: content)
        host.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: host)
        // One continuous surface: the canvas fills the window and the
        // controls float over it, so the editor reads as a single object.
        window.title = strings.editorTitle
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // The editor follows the system appearance: the stage, materials and
        // menu popovers lighten or darken together.
        // Content drags edit annotations. Only the title strip moves the window.
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]

        // Chrome must equal the view's designed margins exactly (rail 64 +
        // sides, action band above, style band below), so a fresh window
        // opens with zero leftover stage around the capture.
        let contentSize = ScreenshotSupport.editorContentSize(
            imagePointSize: model.pointSize,
            visibleSize: screen.size)
        window.setContentSize(contentSize)
        window.center()

        finishShowing(window: window)
    }

    /// Re-dims every screen the way the selection did (black at the same
    /// alpha) over the same frozen still, with a hole exactly over the
    /// region: the frozen moment keeps running behind the strip. The panels
    /// swallow clicks outside the region and leave with the editor.
    private func installInlineMask(over region: CGRect?) {
        // A second presentation must not stack another dim: panels left by an
        // earlier editor would keep their own stale hole through every move.
        retireInlineMask()
        for screen in NSScreen.screens where screen.frame.width > 0 {
            let panel = InlineMaskPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false)
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.level = Self.inlineMaskLevel
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            // The hole in the content view's top-down coordinates
            // (InlineMaskContentView is flipped); y measures from the
            // screen's top edge to the region's top edge. No region means a
            // plain dim for a result card: the selection is over.
            let hole: CGRect
            if let region {
                hole = CGRect(x: region.minX - screen.frame.minX,
                              y: screen.frame.height - (region.minY - screen.frame.minY) - region.height,
                              width: region.width, height: region.height)
            } else {
                hole = .zero
            }
            // The captured display's mask paints the same frozen still the
            // selection dim showed, so the hand-off swaps no pixels around
            // the region. Other displays have no frozen still of their own
            // here; their masks dim the live screen as before.
            let backdrop = screen.displayID == inlineDisplayID ? backdropImage : nil
            panel.contentView = InlineMaskContentView(hole: hole, backdrop: backdrop)
            // 在窗口上屏之前把背衬填好：遮罩以 clear 底色出现，内容没画完的
            // 头几帧会透出未压暗的实时桌面——框选面板撤走的同一瞬间，读作
            // 松手时整屏闪一下。与框选面板出现前的同一道防御（见
            // ScreenshotSelectionController 的 present）。
            panel.contentView?.layoutSubtreeIfNeeded()
            // 在窗口上屏之前把背衬填好：遮罩以 clear 底色出现，内容没画完的
            // 头几帧会透出未压暗的实时桌面——框选面板撤走的同一瞬间，读作
            // 松手时整屏闪一下。与框选面板出现前的同一道防御（见
            // ScreenshotSelectionController 的 present）。
            panel.display()
            panel.animationBehavior = .none
            maskPanels.append(panel)
            panel.orderFrontRegardless()
        }
    }

    private func retireInlineMask() {
        for panel in maskPanels {
            // Instant, not a fade: a leaving dim behind another one reads as
            // a whole-screen dark flash.
            panel.alphaValue = 0
            panel.orderOut(nil)
        }
        maskPanels.removeAll()
    }

    /// Everything both presentations share once the window exists.
    private func finishShowing(window: NSWindow, revealsBeforeActivation: Bool = false) {
        self.window = window
        installKeyMonitor()
        if revealsBeforeActivation {
            // The strip is already painted: put it up first and take the
            // ~100ms activation afterwards, so coming forward does not delay
            // the reveal.
            window.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKey()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
        // Let the window appear before starting competing Vision workloads.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window?.isVisible == true else { return }
            self.model.recognizeText()
            self.model.recognizeQRCodes()
        }
    }

    func close() {
        window?.close()
    }

    /// Closes without the discard confirmation used by the titlebar button.
    func discardAndClose() {
        window?.close()
    }

    // MARK: Keyboard

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window,
                  ScreenshotSupport.editorOwnsKeyEvent(
                    eventWindowNumber: event.windowNumber,
                    editorWindowNumber: window.windowNumber,
                    editorIsKey: window.isKeyWindow)
            else { return event }
            // The recorder owns every key, including editor commands.
            if ShortcutCapture.isCapturing { return event }
            // While a text field edits, every key belongs to it.
            if window.firstResponder is NSText || self.model.editingTextID != nil {
                return event
            }
            return self.handleKey(event) ? nil : event
        }
        // A stroke, a slider or the drag-out handle can draw a select-to-copy
        // utility's posted ⌘C; see `ScreenshotSupport.editorIgnoresPostedCopy`.
        pointerMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            if let self, let window = self.window, event.windowNumber == window.windowNumber {
                self.model.notePointerActivity()
            }
            return event
        }
        // Right-click leaves the eyedropper instead of opening a menu.
        pickCancelMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            guard let self, let window = self.window,
                  event.windowNumber == window.windowNumber,
                  self.model.isPickingColor
            else { return event }
            self.model.cancelColorPicking()
            return nil
        }
        // Middle-drag pans the canvas like space-drag does: the SwiftUI
        // gesture only ever sees the primary button.
        middleDragMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.otherMouseDown, .otherMouseDragged, .otherMouseUp]) { [weak self] event in
            guard let self, let window = self.window,
                  event.windowNumber == window.windowNumber else { return event }
            switch event.type {
            case .otherMouseDown:
                self.middleDragLast = event.locationInWindow
                NSCursor.closedHand.set()
                return nil
            case .otherMouseDragged:
                if let last = self.middleDragLast {
                    self.canvasScroll.scroll(by: CGSize(width: last.x - event.locationInWindow.x,
                                                        height: event.locationInWindow.y - last.y))
                    self.middleDragLast = event.locationInWindow
                }
                return nil
            default:
                self.middleDragLast = nil
                NSCursor.arrow.set()
                return nil
            }
        }
        // Control-scroll adjusts canvas zoom.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, let window = self.window,
                  ScreenshotSupport.editorOwnsKeyEvent(
                    eventWindowNumber: event.windowNumber,
                    editorWindowNumber: window.windowNumber,
                    editorIsKey: window.isKeyWindow),
                  event.modifierFlags.contains(.control)
            else { return event }
            let delta = event.scrollingDeltaY
            guard delta != 0 else { return nil }
            // Compound growth, not a per-event multiplier: the system smooths
            // one wheel notch into a stream of events, and `1 + k·delta` on
            // each of them compounded into a runaway. An exponential per
            // event equals one exponential of the gesture's total, and the
            // per-event cap keeps a single coarse step civil.
            let sensitivity: CGFloat = event.hasPreciseScrollingDeltas ? 0.0015 : 0.06
            let exponent = min(max(delta * sensitivity, -0.25), 0.25)
            self.model.adjustZoom(by: CGFloat(exp(Double(exponent))))
            return nil
        }
    }

    /// Reads and decodes the clipboard image on the shared pasteboard lane,
    /// as opening the clipboard image in the editor does: the read can race
    /// with the clipboard history poll, data another app only promised can
    /// keep it waiting, and a large photo copied in Finder takes a while to
    /// decode. The paste lands only while this editor is still open.
    private func pasteImageFromClipboard() {
        GeneralPasteboardAccess.shared.async({
            autoreleasepool {
                ScreenshotService.clipboardImage(from: .general)
                    .flatMap { ScreenshotService.imageCapture(from: $0) }
            }
        }) { [weak self] capture in
            guard let self, self.window != nil else { return }
            guard let capture, self.model.pasteImage(capture.image) else {
                NSSound.beep()
                return
            }
        }
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = Int(event.keyCode)
        if ScreenshotSupport.editorIgnoresRepeatedOutputKey(
            keyCode: key, command: flags.contains(.command), isRepeat: event.isARepeat) {
            return true
        }

        let orderRaw = UserDefaults.standard.string(forKey: DefaultsKey.screenshotToolOrder)
        let bindingsRaw = UserDefaults.standard.string(forKey: DefaultsKey.screenshotToolShortcuts)
        let enabled = UserDefaults.standard.bool(forKey: DefaultsKey.screenshotToolShortcutsEnabled)
        let number = event.characters?.first.flatMap { Int(String($0)) }
        if let tool = ScreenshotSupport.Tool.shortcutTool(
            keyCode: Int64(key), modifiers: GlobalShortcutModifiers(eventFlags: flags),
            number: number, orderRaw: orderRaw, bindingsRaw: bindingsRaw, enabled: enabled,
            capsLockOn: flags.contains(.capsLock)) {
            model.tool = tool
            return true
        }

        if flags.contains(.command) {
            switch key {
            case kVK_ANSI_C:
                // Text selected on the canvas copies as text and keeps the
                // editor open; otherwise the capture leaves as an image.
                if !model.selectedWordIndexes.isEmpty {
                    copySelectedText()
                } else if !ScreenshotSupport.editorIgnoresPostedCopy(
                    sourceProcessID: event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) ?? 0,
                    ownProcessID: Int64(getpid()),
                    now: ProcessInfo.processInfo.systemUptime,
                    lastPointerActivity: model.lastPointerActivityUptime) {
                    copyToClipboard()
                }
                return true
            case kVK_ANSI_V: pasteImageFromClipboard(); return true
            case kVK_ANSI_S:
                if flags.contains(.shift) { saveAs() } else { save() }
                return true
            case kVK_ANSI_Z:
                if flags.contains(.shift) { model.redo() } else { model.undo() }
                return true
            case kVK_ANSI_P: pin(); return true
            case kVK_Delete, kVK_ForwardDelete:
                discardAndClose()
                return true
            case kVK_ANSI_0: model.zoomOverride = nil; return true
            case kVK_ANSI_1: model.zoomOverride = 1 / model.scale; return true
            case kVK_ANSI_Equal: model.stepZoom(byPoints: 5); return true
            case kVK_ANSI_Minus: model.stepZoom(byPoints: -5); return true
            default:
                return false
            }
        }
        guard flags.isDisjoint(with: [.command, .control, .option]) else { return false }

        switch key {
        case kVK_ANSI_C:
            return model.copyHoveredColor(asRGB: flags.contains(.shift))
        case kVK_Delete, kVK_ForwardDelete:
            model.deleteSelected()
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if model.tool == .crop, model.cropDraft != nil {
                model.applyCrop()
            } else {
                copyToClipboard()
            }
            return true
        case kVK_Escape:
            if model.isPickingColor {
                model.cancelColorPicking()
            } else if model.tool == .expandCanvas {
                model.leaveCanvasExpansion()
            } else if model.tool == .crop, model.cropDraft != nil {
                model.tool = .select
            } else if !model.selectedWordIndexes.isEmpty {
                model.clearTextSelection()
            } else if model.selectedID != nil {
                model.selectedID = nil
            } else if isInline {
                // The pinned surface has no dialog host: Escape discards
                // outright, exactly what the ✕ does.
                discardAndClose()
            } else {
                window?.performClose(nil)
            }
            return true
        default:
            return false
        }
    }

    // MARK: Export actions

    /// The edited image as it would be saved, in a temporary file for the
    /// system share sheet.
    func shareFile() -> URL? {
        guard let export = model.exportImage() else { return nil }
        commitPendingCaptureIfNeeded()
        return ScreenshotService.temporaryExportFile(image: export.image, scale: export.scale,
                                                     strings: strings, preferredFormat: sourceFormat)
    }

    /// Every final output closes the editor: the capture leaves the app
    /// and the window's job is done, so nothing lingers to tidy up.
    /// Returns false on every failure path — nil render, refused write —
    /// so callers can surface the failure instead of a dead-looking button.
    @discardableResult
    func copyToClipboard() -> Bool {
        guard let export = model.exportImage() else {
            NSSound.beep()
            return false
        }
        commitPendingCaptureIfNeeded()
        guard Self.copyImage(export, fileNamePrefix: strings.fileNamePrefix) else {
            NSSound.beep()
            return false
        }
        model.markExported()
        QuickToolHUD.show(icon: "camera.viewfinder", message: strings.copiedHUD)
        window?.close()
        return true
    }

    @discardableResult
    static func copyImage(_ export: ScreenshotRenderer.Export, fileNamePrefix: String) -> Bool {
        guard let data = ScreenshotRenderer.pngData(from: export.image, scale: export.scale)
        else { return false }
        let payload = clipboardPayload(from: export, png: data)
        if UserDefaults.standard.bool(forKey: DefaultsKey.screenshotCopyImageOnly) {
            return copyClipboardPayload(payload)
        }
        guard let folder = ScreenshotSupport.copiedFilesDirectory() else { return false }
        let name = ScreenshotSupport.fileName(prefix: fileNamePrefix, date: Date())
        guard let url = try? ScreenshotSupport.copiedFile(data: data, name: name,
                                                         directory: folder) else {
            return false
        }
        guard copyFile(url, payload: payload, imageOnly: false) else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        ScreenshotSupport.pruneCopiedFiles(in: folder, preserving: url)
        return true
    }

    @discardableResult
    static func copyFile(_ url: URL?, payload: ClipboardPayload,
                         imageOnly: Bool = UserDefaults.standard.bool(
                            forKey: DefaultsKey.screenshotCopyImageOnly)) -> Bool {
        // Chromium treats a file URL as a file even when the same item has
        // PNG/TIFF data. Keep the file representation for apps that need it,
        // and let image-only copies reach image paste targets instead.
        if imageOnly { return copyClipboardPayload(payload) }
        guard let url else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        guard item.setString(url.absoluteString, forType: .fileURL) else { return false }
        if let png = payload.png {
            item.setData(png, forType: .png)
        }
        if let tiff = payload.tiff {
            item.setData(tiff, forType: .tiff)
        }
        guard pasteboard.writeObjects([item]) else { return false }
        pasteboard.declareNextCapSource()
        return true
    }

    struct ClipboardPayload: Sendable {
        let png: Data?
        let tiff: Data?
    }

    static func clipboardPayload(from export: ScreenshotRenderer.Export) -> ClipboardPayload {
        clipboardPayload(from: export,
                         png: ScreenshotRenderer.pngData(from: export.image, scale: export.scale))
    }

    static func clipboardPayload(from export: ScreenshotRenderer.Export,
                                 png: Data?) -> ClipboardPayload {
        ClipboardPayload(png: png,
                         tiff: ScreenshotRenderer.tiffData(from: export.image, scale: export.scale))
    }

    @discardableResult
    static func copyClipboardPayload(_ payload: ClipboardPayload) -> Bool {
        guard payload.png != nil || payload.tiff != nil else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        if let png = payload.png {
            item.setData(png, forType: .png)
        }
        if let tiff = payload.tiff {
            item.setData(tiff, forType: .tiff)
        }
        guard pasteboard.writeObjects([item]) else { return false }
        pasteboard.declareNextCapSource()
        return true
    }

    func save() {
        guard let export = model.exportImage(),
              let file = ScreenshotImageFile.encode(export, preferredFormat: sourceFormat)
        else { return }
        commitPendingCaptureIfNeeded()
        let (url, consumedNumber) = ScreenshotService.saveDestination(
            strings: strings, fileExtension: file.format.fileExtension)
        do {
            try file.data.write(to: url, options: .atomic)
            ScreenshotSupport.markAsScreenCapture(url)
            model.markExported()
            QuickToolHUD.show(icon: "camera.viewfinder",
                              message: String(format: strings.savedHUDFormat,
                                              url.deletingLastPathComponent().lastPathComponent))
            window?.close()
        } catch {
            if let consumedNumber {
                ScreenshotService.rewindNumberSequence(toReuse: consumedNumber)
            }
            NSSound.beep()
        }
    }

    func saveAs() {
        guard let window, let export = model.exportImage(),
              let file = ScreenshotImageFile.encode(export, preferredFormat: sourceFormat) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [file.format.contentType]
        panel.nameFieldStringValue = ScreenshotSupport.fileName(
            prefix: strings.fileNamePrefix, date: Date(), fileExtension: file.format.fileExtension)
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                try file.data.write(to: url, options: .atomic)
                self.commitPendingCaptureIfNeeded()
                self.model.markExported()
                self.window?.close()
            } catch {
                NSSound.beep()
            }
        }
    }

    /// The edited image goes to the shelf as a file named like a saved
    /// capture, and the editor closes as it does after Save.
    func addToShelf() {
        guard let export = model.exportImage(),
              let file = ScreenshotImageFile.encode(export, preferredFormat: sourceFormat)
        else { return }
        commitPendingCaptureIfNeeded()
        let name = ScreenshotSupport.fileName(prefix: strings.fileNamePrefix, date: Date(),
                                             fileExtension: file.format.fileExtension)
        guard ShelfService.shared.shelveGeneratedFile(file.data, named: name) != nil else {
            NSSound.beep()
            return
        }
        model.markExported()
        QuickToolHUD.show(icon: "tray.full", message: L10n.shared.s.shelfName)
        window?.close()
    }

    /// Pinning snapshots the current export and leaves the editor open.
    func pin() {
        guard let export = model.exportImage(withBackdrop: false) else { return }
        commitPendingCaptureIfNeeded()
        ScreenshotPinController.shared.pin(image: export.image, scale: export.scale)
        // The pin belongs to the capture act: left at its own level it would
        // land under the in-place mask and wait there, unreachable, for the
        // editor to close.
        if isInline, let pin = ScreenshotPinController.shared.pinnedWindows.last {
            pin.level = Self.inlineSurfaceLevel
            pin.orderFrontRegardless()
        }
        model.markExported()
    }

    /// Copies the words selected on the canvas as plain text.
    func copySelectedText() {
        let text = model.selectedText
        guard !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.declareNextCapSource()
        pasteboard.setString(text, forType: .string)
        QuickToolHUD.show(icon: "text.viewfinder", message: L10n.shared.s.ocrCopied)
    }

    /// Shows the detected code's content in the shared result panel; the
    /// editor stays open behind it so the capture can still be worked on.
    func showQRResult() {
        guard let reading = model.qrReading else { return }
        QRResultController.shared.show(reading: reading)
    }

    // MARK: NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if isInline { return true }
        guard model.isDirty || model.hasPendingTextChanges else { return true }
        let alert = NSAlert()
        alert.messageText = strings.discardTitle
        alert.informativeText = strings.discardMessage
        alert.addButton(withTitle: strings.discardConfirm)
        alert.addButton(withTitle: strings.cancel)
        alert.alertStyle = .warning
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// The pinned card and its mask are one object: wherever the window really
    /// is, the hole is cut there. Reading the window instead of trusting a
    /// bookkeeping rect means no move path can leave the dim behind.
    func windowDidMove(_ notification: Notification) {
        guard isInline, let window, let offset = windowOriginOffsetFromRegion,
              let size = inlineRegion?.size else { return }
        let region = CGRect(x: window.frame.minX - offset.width,
                            y: window.frame.minY - offset.height,
                            width: size.width, height: size.height)
        guard region != inlineRegion else { return }
        inlineRegion = region
        updateInlineMaskHole(region)
    }

    func windowWillClose(_ notification: Notification) {
        retireInlineMask()
        if let pointerMonitor {
            NSEvent.removeMonitor(pointerMonitor)
            self.pointerMonitor = nil
        }
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
        if let middleDragMonitor {
            NSEvent.removeMonitor(middleDragMonitor)
            self.middleDragMonitor = nil
        }
        if let pickCancelMonitor {
            NSEvent.removeMonitor(pickCancelMonitor)
            self.pickCancelMonitor = nil
        }
        if let inlineResizeMonitor {
            NSEvent.removeMonitor(inlineResizeMonitor)
            self.inlineResizeMonitor = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        window?.delegate = nil
        window = nil
        ScreenshotService.shared.editorDidClose(self)
    }
}


/// Borderless windows cannot become key by default, but in-place editing
/// needs text entry and keyboard shortcuts in the pinned surface.
final class InlineEditorWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// The dim that stays around the region while it is edited in place. Never
/// key: clicks land on its dimmed area and stop there, keeping the editor
/// as the key window.
private final class InlineMaskPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// One screen's dim with the region cut out, drawn the same way the
/// selection draws its dim (even-odd around a rounded hole). Flipped so the
/// hole — computed against the screen's top edge like every other capture
/// rectangle — draws where it was cut, not mirrored across the screen's
/// horizontal midline (a region-sized undimmed block away from the region).
private final class InlineMaskContentView: NSView {
    override var isFlipped: Bool { true }
    private let dim: InlineMaskDimView
    var hole: CGRect {
        get { dim.hole }
        set { dim.hole = newValue }
    }

    init(hole: CGRect, backdrop: CGImage?) {
        dim = InlineMaskDimView(hole: hole)
        super.init(frame: .zero)
        // 冻结帧单独垫在底层：拖动选区边框时每帧都要改洞，洞若和整张
        // 5K 冻结图画在同一视图里，每帧都得把图重画一遍，掉帧到肉眼可见。
        // 现在改洞只重画一条路径。
        if let backdrop {
            let imageView = NSImageView(frame: .zero)
            imageView.image = NSImage(cgImage: backdrop, size: .zero)
            imageView.imageScaling = .scaleAxesIndependently
            imageView.autoresizingMask = [.width, .height]
            addSubview(imageView)
        }
        dim.autoresizingMask = [.width, .height]
        addSubview(dim)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func setHole(_ rect: CGRect) {
        dim.hole = rect
    }
}

/// Only the dim, drawn as one even-odd path with the region cut out. The
/// frozen still beneath it is a separate, static view.
private final class InlineMaskDimView: NSView {
    override var isFlipped: Bool { true }
    var hole: CGRect {
        didSet {
            guard hole != oldValue else { return }
            needsDisplay = true
        }
    }

    init(hole: CGRect) {
        self.hole = hole
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let alpha = ScreenshotEditorController.inlineMaskAlpha
        let radius = ScreenshotSupport.CaptureRegionChrome.cornerRadius
        context.setFillColor(CGColor(gray: 0, alpha: alpha))
        context.beginPath()
        context.addRect(bounds)
        context.addPath(CGPath(roundedRect: hole,
                               cornerWidth: radius,
                               cornerHeight: radius,
                               transform: nil))
        context.fillPath(using: .evenOdd)
    }
}
