// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Standalone adaptation: the three helpers the offline OCR needs from the
// clipboard history and media tools, gathered in one place.

import AppKit
import Foundation

enum MediaSupport {
    /// Vision reads best in the language the interface is in, always with
    /// English as the fallback.
    static func recognitionLanguages(for languageRawValue: String) -> [String] {
        switch languageRawValue {
        case "pt-BR": return ["pt-BR", "en-US"]
        case "tr": return ["tr-TR", "en-US"]
        case "ru": return ["ru-RU", "en-US"]
        case "es": return ["es-ES", "en-US"]
        case "de": return ["de-DE", "en-US"]
        case "fr": return ["fr-FR", "en-US"]
        case "it": return ["it-IT", "en-US"]
        case "ja": return ["ja-JP", "en-US"]
        case "ko": return ["ko-KR", "en-US"]
        case "uk": return ["uk-UA", "en-US"]
        case "zh-Hans": return ["zh-Hans", "en-US"]
        case "zh-TW", "zh-HK": return ["zh-Hant", "en-US"]
        default: return ["en-US"]
        }
    }
}

enum ClipboardImageRecognition {
    /// Bound for decoding images off disk: past this many pixels, Vision
    /// output stops improving and memory cost keeps climbing.
    private static let maxPixels: Double = 24_000_000

    static func decodeMaxPixelSize(width: Int, height: Int) -> Int {
        let longest = max(width, height, 1)
        let pixels = Double(max(width, 1)) * Double(max(height, 1))
        guard pixels > Double(maxPixels) else { return longest }
        return max(1, Int(Double(longest) * (Double(maxPixels) / pixels).squareRoot()))
    }

    /// The same bound for a picture already in memory, like a capture in a
    /// screenshot preview: the size to scale it to, or nil to read it whole.
    static func scaledSize(width: Int, height: Int) -> (width: Int, height: Int)? {
        let longest = max(width, height, 1)
        let side = decodeMaxPixelSize(width: width, height: height)
        guard side < longest else { return nil }
        let shorter = max(1, Int(Double(min(width, height)) * Double(side) / Double(longest)))
        return width >= height ? (width: side, height: shorter) : (width: shorter, height: side)
    }
}

extension NSPasteboard.PasteboardType {
    /// The nspasteboard.org mark naming the app that wrote the pasteboard.
    static let source = NSPasteboard.PasteboardType("org.nspasteboard.source")
}

extension NSPasteboard {
    /// Marks this app as the pasteboard's current source, so clipboard tools
    /// elsewhere can skip echoing content back to whoever wrote it.
    func declareVorssaintSource() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        setString(bundleID, forType: .source)
    }
}

extension MediaSupport {
    static func sanitizedImageDimension(_ value: Int, fallback: Int, min: Int = 1, max: Int = 20_000) -> Int {
        let clean = value > 0 ? value : fallback
        return Swift.min(max, Swift.max(min, clean))
    }

    static func integralImageSize(width: CGFloat, height: CGFloat) -> CGSize {
        CGSize(width: max(1, width.rounded()),
               height: max(1, height.rounded()))
    }
}

enum MediaImageResizeKind: String, CaseIterable, Codable, Identifiable {
    case none, maxDimension, width, height, exact

    var id: String { rawValue }

    static func sanitized(_ value: String) -> MediaImageResizeKind {
        MediaImageResizeKind(rawValue: value) ?? .maxDimension
    }
}

enum MediaImageExactResizeMode: String, CaseIterable, Codable, Identifiable {
    case stretch, fit, fill

    var id: String { rawValue }

    static func sanitized(_ value: String) -> MediaImageExactResizeMode {
        MediaImageExactResizeMode(rawValue: value) ?? .stretch
    }
}

struct MediaImageResizeMode: Codable, Equatable {
    var kind: MediaImageResizeKind
    var maxDimension: Int
    var width: Int
    var height: Int
    var exactMode: MediaImageExactResizeMode

    init(kind: MediaImageResizeKind = .maxDimension,
         maxDimension: Int = 1600,
         width: Int = 1600,
         height: Int = 1200,
         exactMode: MediaImageExactResizeMode = .stretch) {
        self.kind = kind
        self.maxDimension = MediaSupport.sanitizedImageDimension(maxDimension, fallback: 1600)
        self.width = MediaSupport.sanitizedImageDimension(width, fallback: 1600)
        self.height = MediaSupport.sanitizedImageDimension(height, fallback: 1200)
        self.exactMode = exactMode
    }

    private enum CodingKeys: String, CodingKey {
        case kind, maxDimension, width, height, exactMode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kindRaw = try container.decodeIfPresent(String.self, forKey: .kind) ?? MediaImageResizeKind.maxDimension.rawValue
        let exactModeRaw = try container.decodeIfPresent(String.self, forKey: .exactMode) ?? MediaImageExactResizeMode.stretch.rawValue
        self.init(kind: MediaImageResizeKind.sanitized(kindRaw),
                  maxDimension: try container.decodeIfPresent(Int.self, forKey: .maxDimension) ?? 1600,
                  width: try container.decodeIfPresent(Int.self, forKey: .width) ?? 1600,
                  height: try container.decodeIfPresent(Int.self, forKey: .height) ?? 1200,
                  exactMode: MediaImageExactResizeMode.sanitized(exactModeRaw))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(maxDimension, forKey: .maxDimension)
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
        try container.encode(exactMode, forKey: .exactMode)
    }

    static let none = MediaImageResizeMode(kind: .none)

    static func maxDimension(_ value: Int) -> MediaImageResizeMode {
        MediaImageResizeMode(kind: .maxDimension, maxDimension: value)
    }

    static func width(_ value: Int) -> MediaImageResizeMode {
        MediaImageResizeMode(kind: .width, width: value)
    }

    static func height(_ value: Int) -> MediaImageResizeMode {
        MediaImageResizeMode(kind: .height, height: value)
    }

    static func exact(width: Int, height: Int,
                      mode: MediaImageExactResizeMode = .stretch) -> MediaImageResizeMode {
        MediaImageResizeMode(kind: .exact, width: width, height: height, exactMode: mode)
    }

    func targetSize(for source: CGSize) -> CGSize {
        let sourceWidth = max(1, abs(source.width))
        let sourceHeight = max(1, abs(source.height))
        switch kind {
        case .none:
            return CGSize(width: Int(sourceWidth.rounded()), height: Int(sourceHeight.rounded()))
        case .maxDimension:
            let maxSide = CGFloat(max(1, maxDimension))
            let scale = min(1, maxSide / max(sourceWidth, sourceHeight))
            return MediaSupport.integralImageSize(width: sourceWidth * scale, height: sourceHeight * scale)
        case .width:
            let outWidth = CGFloat(max(1, width))
            let outHeight = outWidth * sourceHeight / sourceWidth
            return MediaSupport.integralImageSize(width: outWidth, height: outHeight)
        case .height:
            let outHeight = CGFloat(max(1, height))
            let outWidth = outHeight * sourceWidth / sourceHeight
            return MediaSupport.integralImageSize(width: outWidth, height: outHeight)
        case .exact:
            return CGSize(width: max(1, width), height: max(1, height))
        }
    }
}
