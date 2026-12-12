// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Standalone adaptation: minimal stand-ins for the host app services the
// screenshot feature talked to. Everything here is inert unless the capture
// workflow itself needs it.

import AppKit
import ApplicationServices
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Feature catalog reduced to the capture-related entries the screenshot
/// workflow checks. The screenshot family and the recorder are installed here.
enum AppFeature: String {
    case screenshot
    case screenRecorder
    case screenOCR
    case colorPicker
    case shelf
    case notch

    var isAvailable: Bool {
        switch self {
        case .screenshot, .screenRecorder: return true
        default: return false
        }
    }

    /// The feature hub stored an availability mark per feature; screenshot and
    /// recording are the two available in this build.
    func isAvailable(in defaults: UserDefaults) -> Bool {
        isAvailable
    }

    /// Feature-hub availability defaults key. The standalone build keeps the
    /// key shape so stored preferences stay compatible.
    var availabilityKey: String { DefaultsKey.featureAvailable(rawValue) }

    var settingsDestination: FeatureSettingsDestination {
        FeatureSettingsDestination(.screenshot)
    }
}

/// Observable availability face used by a few views. Standalone builds keep
/// everything available, so this mirrors `AppFeature.isAvailable`.
final class FeatureRuntime: ObservableObject {
    static let shared = FeatureRuntime()

    func isAvailable(_ feature: AppFeature) -> Bool {
        feature.isAvailable
    }
}

/// Image formats the screenshot pipeline can emit or import.
enum MediaImageFormat: String, CaseIterable, Codable, Identifiable {
    case jpeg, heic, png, pdf

    var id: String { rawValue }

    var contentType: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .png: return .png
        case .pdf: return .pdf
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .png: return "png"
        case .pdf: return "pdf"
        }
    }
}

/// Settings navigation target. Standalone has a single settings page, so the
/// value is inert; it exists so the capture tools can name where their
/// preferences live.
enum SettingsPage: Hashable {
    case features
    case screenshot
}

enum SettingsSectionAnchor: Hashable {
    case screenshot
    case screenshotScrolling
    case screenRecorder
    case screenOCR
    case colorPicker
}

struct FeatureSettingsDestination: Hashable {
    let page: SettingsPage
    let sectionAnchor: SettingsSectionAnchor?

    init(_ page: SettingsPage, sectionAnchor: SettingsSectionAnchor? = nil) {
        self.page = page
        self.sectionAnchor = sectionAnchor
    }

    var hasValidSectionAnchor: Bool { true }
}

/// Assistive Control must not dismiss capture surfaces just for appearing.
enum AssistiveKeyboard {
    static let bundleID = "com.apple.inputmethod.AssistiveControl"
}

/// The original app's delegate owned a shared popover the recent-captures
/// window closed before opening files. There is no popover here.
final class HostAppDelegate {
    func closePopover() {}
}

func appDelegate() -> HostAppDelegate? { nil }

/// Group tag the shortcut role machinery reports. One group is enough here.
enum FeatureGroup {
    case tools
}

/// The notch feature does not exist in this standalone build; its hooks only
/// ever exclude notch windows from captures.
enum NotchSupport {
    static func isEnabled() -> Bool { false }
    static func routesCaptureControls() -> Bool { false }
    static func routes(_ route: NotchRoute) -> Bool { false }
}

final class NotchService: ObservableObject {
    static let shared = NotchService()
    var protectedWindowIDs: Set<CGWindowID> { [] }
    var acceptsSystemFeedback: Bool { false }
    var captureVisibleWindowIDs: Set<CGWindowID> { [] }
    func presentCaptureControls(_ options: ScreenCaptureSelectionOptions,
                                onCancel: @escaping () -> Void = {}) {}
    func endCaptureControls() {}
    // Capture presentation in the notch. Without a notch the offer is
    // refused, so callers take their own fallback surface.
    func presentCapture(id: UUID, content: AnyView, actions: AnyView, height: CGFloat,
                        takeFocus: Bool, closeOnCollapse: Bool,
                        fallback: @escaping () -> Void,
                        close: @escaping () -> Void,
                        dismiss: @escaping () -> Void,
                        hover: @escaping (Bool) -> Void) -> Bool {
        fallback()
        return false
    }
    func removeCapture(id: UUID) {}
    func updateCaptureHeight(id: UUID, height: CGFloat) {}
    var presentationWindow: NSPanel? { nil }
    func isCaptureVisible(id: UUID) -> Bool { false }
    /// Runs an action after the notch settles; without a notch, inline.
    func perform(_ action: @escaping () -> Void) {
        DispatchQueue.main.async(execute: action)
    }
    func reactMascot(_ reaction: NotchMascotReaction, patience: TimeInterval = 0, after delay: TimeInterval = 0) {}
}

/// Which surfaces the notch offers to host. Standalone never routes.
enum NotchRoute {
    case capture
}

/// The file shelf does not exist here; shelve requests report failure so the
/// screenshot workflow falls back to its own save paths.
final class ShelfService: ObservableObject {
    static let shared = ShelfService()

    func shelveGeneratedFile(_ data: Data, named name: String) -> UUID? { nil }
    func removeItem(_ id: UUID) {}
}

/// Radial menu does not exist; no extra shortcuts occupy combinations.
enum RadialMenuSupport {
    static func profileShortcuts() -> [GlobalShortcut] { [] }
}

/// System shortcut takeover (e.g. claiming ⌘⇧3 from macOS) is out of scope;
/// claims and releases are accepted and dropped.
enum SystemShortcutTakeover {
    static func claim(_ storageKey: String, shortcut: GlobalShortcut) {}
    static func release(_ storageKey: String) {}
    static func setTakeOver(_ storageKey: String, _ enabled: Bool) {}
    /// No system shortcut is ever claimed, so nothing is taken over and any
    /// conflict is the plain macOS one the system-shortcut check already saw.
    static func isTakenOver(_ storageKey: String) -> Bool { false }
    static func conflictsWithMacOS(_ shortcut: GlobalShortcut, for role: GlobalShortcutRole? = nil) -> Bool {
        shortcut.conflictsWithSystemShortcut(for: role)
    }
}

/// Mascot reactions exist only in the notch feature; values are inert.
enum NotchMascotReaction {
    case flash, celebrate, wakeUp
}

/// The notch's toolbar button look, reused by the embedded preview actions.
/// Without the notch's vibrancy context this is a plain rounded style.
struct NotchButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 8
    var prominent: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(prominent ? Color.white.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: cornerRadius))
    }
}

/// The super key feature does not exist in this build; the shortcut editor
/// only reads the current source for an alternative-combination hint.
final class SuperKeyService: ObservableObject {
    static let shared = SuperKeyService()
    @Published var source: SuperKeySource = .capsLock
}

/// Symbolic hotkeys of the switcher the system-collision check compared
/// against. Standalone keeps the ids so the collision logic still compiles.
enum SwitcherNativeSymbolicHotKey: Int {
    case commandTab = 52
    case commandShiftTab = 53
    case nextWindow = 54
    case previousWindow = 55

    static var ids: [Int] { [52, 53, 54, 55] }
    var rawValueType: Int { rawValue }
}

/// Region description shared with the recorder module in the original app.
/// Captures and the scrolling workflow pass these around.
struct RecorderSupport {
    struct Region: Equatable {
        let displayID: CGDirectDisplayID
        /// Set only when a window was clicked, so the stream can follow that
        /// window's own buffer instead of a slice of the display.
        let windowID: CGWindowID?
        /// Top-left origin, in the display's pixels, already even on both axes.
        let pixelRect: CGRect
        /// The same area in Cocoa global points, for anchoring panels to it.
        let anchorRect: CGRect
        /// Pixels per point of the source display.
        let scale: CGFloat

        var pixelSize: CGSize { pixelRect.size }
    }

    /// The picked rectangle in whole, even pixels, kept inside the display it
    /// came from. Shrinks rather than shifts when it would overflow, so the
    /// area never silently covers something the person did not choose.
    static func snappedPixelRect(_ rect: CGRect, in bounds: CGRect) -> CGRect {
        guard rect.width.isFinite, rect.height.isFinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite
        else { return CGRect(origin: bounds.origin, size: evenSize(bounds.size)) }

        let clamped = rect.intersection(bounds).isNull ? bounds : rect.intersection(bounds)
        var origin = CGPoint(x: clamped.origin.x.rounded(.down),
                             y: clamped.origin.y.rounded(.down))
        var size = evenSize(clamped.size)
        if origin.x + size.width > bounds.maxX {
            origin.x = max(bounds.minX, (bounds.maxX - size.width).rounded(.down))
        }
        if origin.y + size.height > bounds.maxY {
            origin.y = max(bounds.minY, (bounds.maxY - size.height).rounded(.down))
        }
        size = evenSize(CGSize(width: min(size.width, bounds.maxX - origin.x),
                               height: min(size.height, bounds.maxY - origin.y)))
        return CGRect(origin: origin, size: size)
    }

    static func evenSize(_ size: CGSize) -> CGSize {
        CGSize(width: evenSide(size.width), height: evenSide(size.height))
    }

    private static func evenSide(_ value: CGFloat) -> CGFloat {
        let rounded = value.rounded(.awayFromZero)
        return rounded.truncatingRemainder(dividingBy: 2) == 0 ? rounded : rounded - 1
    }
}

/// Audio options belong to the recorder's chooser; the tracks persist their
/// toggles so the chooser keeps its shape even though recording is absent.
final class RecorderSelectionAudioOptions: ObservableObject {
    @Published var systemAudio: Bool {
        didSet { UserDefaults.standard.set(systemAudio, forKey: DefaultsKey.recorderSystemAudio) }
    }
    @Published var microphone: Bool {
        didSet { UserDefaults.standard.set(microphone, forKey: DefaultsKey.recorderMicrophone) }
    }

    init(defaults: UserDefaults = .standard) {
        systemAudio = defaults.bool(forKey: DefaultsKey.recorderSystemAudio)
        microphone = defaults.bool(forKey: DefaultsKey.recorderMicrophone)
    }
}

/// Screen Recording TCC permission, checked and requested on first capture.
final class Permissions: ObservableObject {
    static let shared = Permissions()

    @Published private(set) var screenRecording: Bool = CGPreflightScreenCaptureAccess()
    /// Accessibility is only needed to confirm attached-window capture
    /// groups; without it the engine falls back to geometry. This is the AX
    /// trust the engine actually checks, not Input Monitoring.
    @Published private(set) var accessibility = AXIsProcessTrusted()

    func refresh() {
        screenRecording = CGPreflightScreenCaptureAccess()
        accessibility = AXIsProcessTrusted()
        microphone = Permissions.currentMicrophone
    }

    /// Used to confirm attached-window capture groups; prompts once, then
    /// falls back to the settings pane when macOS no longer shows a prompt.
    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refresh()
        if !accessibility { openAccessibilitySettings() }
    }

    enum MicrophonePermissionState: Equatable {
        case granted, denied, undetermined, unknown
    }

    private static var currentMicrophone: MicrophonePermissionState {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
    }

    @Published private(set) var microphone: MicrophonePermissionState = Permissions.currentMicrophone

    func requestMicrophone() {
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async {
                self?.refresh()
                if !granted { self?.openMicrophoneSettings() }
            }
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    /// The settings page registers its visibility so permission polling only
    /// runs while a row is on screen; polling is cheap enough to skip here.
    func setActivePermissionSurface(_ id: UUID, visible: Bool) {}

    /// Opens the System Settings pane when the preflight says no.
    func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Localized-string facade reduced to the screenshot strings.
enum FeatureStrings {
    /// The screenshot strings carry their own facade extension.
    static func clipboard(_ language: AppLanguage) -> ClipboardFeatureStrings {
        ClipboardFeatureStrings(language: language)
    }
}

/// Reduced clipboard strings: only the movement labels the screenshot UI
/// reuses are carried over.
struct ClipboardFeatureStrings {
    let moveUp: String
    let moveDown: String

    init(language: AppLanguage) {
        switch language {
        case .zhHans:
            moveUp = "上移"
            moveDown = "下移"
        default:
            moveUp = String(localized: "Move Up", table: "NextCap")
            moveDown = String(localized: "Move Down", table: "NextCap")
        }
    }
}

/// Sources the shortcut recorder can name as a super key. Only labels are
/// used here; the mapping itself is not part of this build.
enum SuperKeySource: String, CaseIterable, Identifiable {
    case capsLock, rightCommand, rightOption, rightControl, rightShift

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> SuperKeySource {
        raw.flatMap(SuperKeySource.init(rawValue:)) ?? .capsLock
    }

    var symbol: String? {
        switch self {
        case .capsLock: return nil
        case .rightCommand: return "⌘"
        case .rightOption: return "⌥"
        case .rightControl: return "⌃"
        case .rightShift: return "⇧"
        }
    }
}

/// Refusal reasons the super key strings can name. Never produced here.
enum SuperKeyMappingFailure: Equatable, CaseIterable {
    case foreignMapping
    case systemRefused
    case keyboardTapRefused
}

/// On-screen window reduction used by pointer lookups. Copied from the
/// mouse-exceptions feature it originally lived in.
enum MouseAppExceptionSupport {
    struct Window: Equatable {
        let frame: CGRect
        let layer: Int
        let alpha: Double
        let processID: Int32
        let number: CGWindowID

        init(frame: CGRect, layer: Int, alpha: Double = 1, processID: Int32, number: CGWindowID = 0) {
            self.frame = frame
            self.layer = layer
            self.alpha = alpha
            self.processID = processID
            self.number = number
        }
    }

    static func windows(from descriptions: [[String: Any]]) -> [Window] {
        descriptions.compactMap { info in
            guard let raw = info[kCGWindowBounds as String] as? [String: Any],
                  let x = (raw["X"] as? NSNumber)?.doubleValue,
                  let y = (raw["Y"] as? NSNumber)?.doubleValue,
                  let width = (raw["Width"] as? NSNumber)?.doubleValue,
                  let height = (raw["Height"] as? NSNumber)?.doubleValue,
                  let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            else { return nil }
            return Window(frame: CGRect(x: x, y: y, width: width, height: height),
                          layer: layer,
                          alpha: (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1,
                          processID: pid,
                          number: (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0)
        }
    }
}

/// Carbon modifier decoding used when reading macOS symbolic hotkeys.
enum SpaceHopSupport {
    static func eventFlags(fromCarbonModifiers modifiers: UInt32) -> CGEventFlags {
        var flags = CGEventFlags()
        if modifiers & 0x20000 != 0 { flags.insert(.maskShift) }
        if modifiers & 0x40000 != 0 { flags.insert(.maskControl) }
        if modifiers & 0x80000 != 0 { flags.insert(.maskAlternate) }
        if modifiers & 0x100000 != 0 { flags.insert(.maskCommand) }
        if modifiers & 0x800000 != 0 { flags.insert(.maskSecondaryFn) }
        return flags
    }
}
