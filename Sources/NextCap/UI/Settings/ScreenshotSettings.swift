// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Which slice of the capture preferences the settings window shows. The
/// panes partition the preferences — every control lives in exactly one —
/// so nothing repeats across pages.
enum ScreenshotCaptureSettingsPage: Hashable {
    case general
    case shortcuts
    case save
    case editor
}

struct ScreenshotCaptureSettings: View {
    var page: ScreenshotCaptureSettingsPage = .general
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var service = ScreenshotService.shared
    @AppStorage(DefaultsKey.screenshotFullScreenShortcutEnabled)
    private var fullScreenShortcutEnabled = false
    @AppStorage(DefaultsKey.screenshotLastCaptureShortcutEnabled)
    private var lastCaptureShortcutEnabled = false
    @AppStorage(DefaultsKey.screenshotClipboardShortcutEnabled)
    private var clipboardShortcutEnabled = false
    @AppStorage(DefaultsKey.screenshotScrollingAutoScroll) private var autoScroll = false
    @AppStorage(DefaultsKey.screenshotFreeze) private var freeze = true
    @AppStorage(DefaultsKey.screenshotHideNextCapWindows) private var hideNextCapWindows = true
    @AppStorage(DefaultsKey.screenshotSaveFolder) private var saveFolder = ""
    @AppStorage(DefaultsKey.screenshotSaveSubfolder) private var saveSubfolder = ""
    @AppStorage(DefaultsKey.screenshotFileNamePattern) private var fileNamePattern = ""
    @AppStorage(DefaultsKey.screenshotFileNumberStart) private var numberStart = 1
    @AppStorage(DefaultsKey.screenshotFileNumberNext) private var nextNumber = 1
    @AppStorage(DefaultsKey.screenshotIncludePointer) private var includePointer = false
    @AppStorage(DefaultsKey.screenshotHighlightWindows) private var highlightWindows = true
    @AppStorage(DefaultsKey.screenshotLoupeStartsOn) private var loupeStartsOn = false
    @AppStorage(DefaultsKey.screenshotLoupeRememberZoom) private var rememberLoupeZoom = false
    @AppStorage(DefaultsKey.screenshotLoupeDefaultZoom) private var loupeDefaultZoom = 1.0
    @AppStorage(DefaultsKey.screenshotLoupeSteppedZoomByDefault)
    private var steppedLoupeZoomByDefault = false
    @AppStorage(DefaultsKey.screenshotDownscale) private var downscale = false
    @AppStorage(DefaultsKey.screenshotDelay) private var delay = 0
    @AppStorage(DefaultsKey.screenshotToolOrder) private var toolOrderRaw =
        ScreenshotSupport.Tool.defaultOrderStorage
    @AppStorage(DefaultsKey.screenshotToolShortcutsEnabled) private var toolShortcutsEnabled = true
    @AppStorage(DefaultsKey.screenshotCopyToClipboard) private var copyToClipboard = false
    @AppStorage(DefaultsKey.screenshotCopyImageOnly) private var copyImageOnly = false
    @AppStorage(DefaultsKey.screenshotAddToShelf) private var addToShelf = false
    @AppStorage(DefaultsKey.shelfEnabled) private var shelfEnabled = false
    @AppStorage(AppFeature.shelf.availabilityKey) private var shelfAvailable = false
    @AppStorage(DefaultsKey.screenshotPreviewPosition) private var previewPositionRaw = ""
    @AppStorage(DefaultsKey.screenshotPreviewTakesFocus) private var previewTakesFocus = true

    private var strings: ScreenshotFeatureStrings {
        FeatureStrings.screenshot(l10n.language)
    }

    /// The pane's own name, shown as the large heading at the top of the
    /// detail column — the first section's small header used to double as it.
    private var pageTitle: String {
        switch page {
        case .general: strings.settingsGeneralTitle
        case .shortcuts: strings.settingsShortcutsTitle
        case .save: strings.settingsSaveTitle
        case .editor: strings.toolShortcutsTitle
        }
    }

    var body: some View {
        SettingsPageScroll(resetKey: pageTitle) {
            VStack(spacing: SettingsStyle.cardSpacing) {
                switch page {
                case .general:
                    generalCards
                    behaviorCards
                case .shortcuts:
                    shortcutsCards
                case .save:
                    saveCards
                case .editor:
                    editorCards
                }
            }
            .padding(.horizontal, SettingsStyle.pagePadding)
            .padding(.top, SettingsStyle.pagePadding)
            .padding(.bottom, SettingsStyle.pagePadding)
            .frame(maxWidth: .infinity, alignment: .top)
            // Outside a Form the Mac drops to checkbox style; Settings uses
            // switches, with the control pushed to the row's trailing edge.
            .toggleStyle(.switch)
        }
        .background(SettingsStyle.pageFill)
    }

    /// The capture trigger, then auto-scroll with its permission when it
    /// needs one.
    private var generalCards: some View {
        Group {
            SettingsCard {
                SettingsRow {
                    VStack(spacing: 8) {
                        Button {
                            ScreenCaptureService.shared.capture(initial: .screenshot)
                        } label: {
                            Label(strings.captureButton,
                                  systemImage: ScreenCaptureTool.screenshot.systemImageName)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        SettingsStyle.caption(strings.panelCaption)
                    }
                }
            }
            SettingsCard {
                SettingsRow {
                    VStack(alignment: .leading, spacing: 3) {
                        SettingsSwitch(title: strings.scrollingAutoScrollToggle, isOn: $autoScroll)
                        SettingsStyle.caption(strings.scrollingAutoScrollCaption)
                    }
                }
                if autoScroll, !permissions.accessibility {
                    SettingsSeparator()
                    SettingsRow { PermissionRow(kind: .accessibility) }
                }
            }
            if !permissions.screenRecording {
                SettingsCard {
                    SettingsRow { PermissionRow(kind: .screenRecording) }
                }
            }
        }
    }

    /// The optional global hotkeys, all in one card.
    private var shortcutsCards: some View {
        SettingsCard {
            shortcutGroup(title: strings.fullScreenShortcutTitle,
                          enabled: $fullScreenShortcutEnabled,
                          failed: service.fullScreenShortcutRegistrationFailed,
                          role: .screenshotFullScreen)
            SettingsSeparator()
            shortcutGroup(title: strings.editLastCapture,
                          enabled: $lastCaptureShortcutEnabled,
                          failed: service.lastCaptureShortcutRegistrationFailed,
                          role: .screenshotLastCapture)
            SettingsSeparator()
            shortcutGroup(title: strings.editClipboardImage,
                          enabled: $clipboardShortcutEnabled,
                          failed: service.clipboardShortcutRegistrationFailed,
                          role: .screenshotClipboard)
        }
    }

    private func shortcutGroup(title: String,
                               enabled: Binding<Bool>,
                               failed: Bool,
                               role: GlobalShortcutRole) -> some View {
        SettingsRow {
            VStack(alignment: .leading, spacing: 8) {
                SettingsSwitch(title: title, isOn: enabled)
                    .onChange(of: enabled.wrappedValue) { _, _ in
                        ScreenshotService.shared.syncWithPreferences()
                    }
                ShortcutPreferenceRow(role: role, isEnabled: enabled.wrappedValue) {
                    ScreenshotService.shared.syncWithPreferences()
                }
                if enabled.wrappedValue, failed {
                    Text(l10n.s.shortcutUnavailable)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    /// How a capture behaves: freeze and window hiding; delay, pointer and
    /// the highlight; then the loupe's own options behind a disclosure.
    private var behaviorCards: some View {
        Group {
            SettingsCard {
                SettingsRow {
                    VStack(alignment: .leading, spacing: 3) {
                        SettingsSwitch(title: strings.freezeToggle, isOn: $freeze)
                        SettingsStyle.caption(strings.freezeCaption)
                    }
                }
                SettingsSeparator()
                SettingsRow {
                    SettingsSwitch(title: strings.hideNextCapWindowsToggle, isOn: $hideNextCapWindows)
                }
            }
            SettingsCard {
                SettingsRow {
                    Picker(strings.delayLabel, selection: $delay) {
                        ForEach(ScreenshotSupport.allowedDelays, id: \.self) { seconds in
                            if seconds == 0 {
                                Text(strings.delayOff).tag(0)
                            } else {
                                Text(String(format: strings.delaySecondsFormat, seconds))
                                    .tag(seconds)
                            }
                        }
                    }
                    .pickerStyle(.segmented)
                }
                SettingsSeparator()
                SettingsRow {
                    SettingsSwitch(title: strings.pointerToggle, isOn: $includePointer)
                }
                SettingsSeparator()
                SettingsRow {
                    VStack(alignment: .leading, spacing: 3) {
                        SettingsSwitch(title: strings.highlightWindowsToggle, isOn: $highlightWindows)
                        SettingsStyle.caption(strings.highlightWindowsCaption)
                    }
                }
            }
            SettingsCard {
                SettingsRow {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 10) {
                            SettingsSwitch(title: strings.loupeStartsOnToggle, isOn: $loupeStartsOn)
                            SettingsSwitch(title: strings.loupeRememberZoomToggle, isOn: $rememberLoupeZoom)
                            if !rememberLoupeZoom {
                                Picker(strings.loupeDefaultZoomLabel,
                                       selection: $loupeDefaultZoom) {
                                    ForEach(ScreenshotSupport.captureLoupeDefaultZooms,
                                            id: \.self) { zoom in
                                        Text(zoom.formatted(
                                            .number.precision(.fractionLength(0...1))) + "×")
                                            .tag(zoom)
                                    }
                                }
                            }
                            Picker(strings.loupeWheelZoomLabel,
                                   selection: $steppedLoupeZoomByDefault) {
                                Text(strings.loupeZoomFast).tag(false)
                                Text(strings.loupeZoomStepped).tag(true)
                            }
                            .pickerStyle(.segmented)
                            SettingsStyle.caption(strings.loupeZoomOptionCaption)
                            previewPositionRow
                            previewFocusRow
                        }
                        .padding(.top, 8)
                    } label: {
                        Text(FeatureStrings.recorder(l10n.language).moreOptions)
                    }
                }
            }
        }
    }

    /// Auto-copy, shelf, save location and file naming.
    private var saveCards: some View {
        Group {
            SettingsCard {
                SettingsRow {
                    VStack(alignment: .leading, spacing: 3) {
                        SettingsSwitch(title: strings.autoCopyToggle, isOn: $copyToClipboard)
                        SettingsStyle.caption(strings.autoCopyCaption)
                    }
                }
                SettingsSeparator()
                SettingsRow {
                    VStack(alignment: .leading, spacing: 3) {
                        SettingsSwitch(title: strings.copyImageOnlyToggle, isOn: $copyImageOnly)
                        SettingsStyle.caption(strings.copyImageOnlyCaption)
                    }
                }
            }
            SettingsCard {
                SettingsRow {
                    VStack(alignment: .leading, spacing: 3) {
                        SettingsSwitch(title: strings.addToShelfToggle, isOn: addToShelfBinding)
                            .disabled(!shelfIsOn)
                        SettingsStyle.caption(strings.addToShelfCaption)
                    }
                }
            }
            SettingsCard {
                SettingsRow { folderRow }
                SettingsSeparator()
                SettingsRow { subfolderRow }
                SettingsSeparator()
                SettingsRow { fileNameRow }
            }
            SettingsCard {
                SettingsRow {
                    VStack(alignment: .leading, spacing: 3) {
                        SettingsSwitch(title: strings.downscaleToggle, isOn: $downscale)
                        SettingsStyle.caption(strings.downscaleCaption)
                    }
                }
            }
        }
    }

    /// Editor tool ordering and per-tool shortcut keys.
    private var editorCards: some View {
        SettingsCard {
            SettingsRow {
                ScreenshotToolOrderControls(orderRaw: $toolOrderRaw,
                                            shortcutsEnabled: $toolShortcutsEnabled,
                                            showsTitle: false)
            }
        }
    }

    /// The after-capture action can copy too, so the toggle reads on while
    private var shelfIsOn: Bool {
        shelfEnabled && shelfAvailable
    }

    /// Reads off while the shelf is off, since no capture reaches it then.
    /// The choice itself is kept for when the shelf comes back.
    private var addToShelfBinding: Binding<Bool> {
        Binding {
            addToShelf && shelfIsOn
        } set: { isOn in
            addToShelf = isOn
        }
    }

    private var previewFocusRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingsSwitch(title: strings.previewFocusToggle, isOn: $previewTakesFocus)
            Text(strings.previewFocusCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var previewPositionRow: some View {
        Picker(strings.previewPositionLabel, selection: $previewPositionRaw) {
            Text(strings.previewPositionAutomatic)
                .tag(ScreenshotSupport.QuickPreviewPosition.automatic.rawValue)
            Text(strings.previewPositionTopLeft)
                .tag(ScreenshotSupport.QuickPreviewPosition.topLeft.rawValue)
            Text(strings.previewPositionTopRight)
                .tag(ScreenshotSupport.QuickPreviewPosition.topRight.rawValue)
            Text(strings.previewPositionBottomLeft)
                .tag(ScreenshotSupport.QuickPreviewPosition.bottomLeft.rawValue)
            Text(strings.previewPositionBottomRight)
                .tag(ScreenshotSupport.QuickPreviewPosition.bottomRight.rawValue)
        }
    }

    private var folderRow: some View {
        HStack {
            Text(strings.folderLabel)
            Spacer()
            Text(currentFolderName)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if !saveFolder.isEmpty {
                Button {
                    saveFolder = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .screenshotSafeHelp(l10n.s.shortcutReset)
            }
            Button(strings.folderChoose) {
                chooseFolder()
            }
        }
    }

    private var subfolderRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(strings.subfolderLabel)
                    .lineLimit(1)
                Spacer(minLength: 12)
                if !saveSubfolder.isEmpty {
                    Text(ScreenshotSupport.expandSaveSubfolder(saveSubfolder, date: Date()))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                TextField("", text: $saveSubfolder)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(strings.subfolderCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var fileNameRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(strings.fileNamePatternLabel)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Text(fileNamePreview)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                TextField("", text: $fileNamePattern)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(strings.fileNamePatternCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
            if ScreenshotSupport.fileNamePatternUsesNumber(fileNamePattern) {
                HStack {
                    Text(strings.fileNumberStartLabel)
                        .lineLimit(1)
                    TextField("", value: $numberStart, formatter: Self.numberFieldFormatter)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 70)
                    Stepper("", value: $numberStart, in: 0...999_999)
                        .labelsHidden()
                    Button(strings.fileNumberResetButton) {
                        nextNumber = numberStart
                    }
                    Spacer()
                    Text(String(format: strings.fileNumberNextFormat, nextNumber))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: numberStart) { _, newValue in
                    nextNumber = newValue
                }
            }
        }
    }

    private static let numberFieldFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.minimum = 0
        formatter.maximum = 999_999
        formatter.usesGroupingSeparator = false
        return formatter
    }()

    private var fileNamePreview: String {
        let trimmed = fileNamePattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ScreenshotSupport.fileName(prefix: strings.fileNamePrefix, date: Date())
        }
        return ScreenshotSupport.expandFileNamePattern(trimmed, date: Date(), number: nextNumber) + ".png"
    }

    private var currentFolderName: String {
        let manager = FileManager.default
        if !saveFolder.isEmpty {
            let expanded = (saveFolder as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            if manager.fileExists(atPath: expanded, isDirectory: &isDirectory), isDirectory.boolValue {
                return manager.displayName(atPath: expanded)
            }
        }
        let desktop = manager.urls(for: .desktopDirectory, in: .userDomainMask).first
        return desktop.map { manager.displayName(atPath: $0.path) } ?? "Desktop"
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            saveFolder = url.path
        }
    }
}


