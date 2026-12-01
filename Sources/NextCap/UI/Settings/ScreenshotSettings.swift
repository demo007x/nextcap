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

    /// The pane's own name, shown as the heading at the top of the detail
    /// column.
    private var pageTitle: String {
        switch page {
        case .general: strings.settingsGeneralTitle
        case .shortcuts: strings.settingsShortcutsTitle
        case .save: strings.settingsSaveTitle
        case .editor: strings.toolShortcutsTitle
        }
    }

    /// General has no section headings, so the pane itself carries the one-line
    /// description of what a capture covers; the other panes are
    /// self-describing.
    private var pageSubtitle: String? {
        page == .general ? strings.panelCaption : nil
    }

    var body: some View {
        SettingsPageScroll(resetKey: pageTitle) {
            VStack(alignment: .leading, spacing: SettingsStyle.sectionSpacing) {
                SettingsPageTitle(title: pageTitle, subtitle: pageSubtitle)
                switch page {
                case .general:
                    generalSections
                case .shortcuts:
                    shortcutsCard
                case .save:
                    saveSections
                case .editor:
                    editorCard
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

    /// Capture behaviour, then delay and pointer, then the loupe's own options
    /// behind a disclosure — one card per semantic group.
    private var generalSections: some View {
        VStack(alignment: .leading, spacing: SettingsStyle.sectionSpacing) {
            SettingsCard {
                SettingsRow {
                    SettingsSwitch(title: strings.scrollingAutoScrollToggle,
                                   caption: strings.scrollingAutoScrollCaption,
                                   isOn: $autoScroll)
                }
                if autoScroll, !permissions.accessibility {
                    SettingsSeparator()
                    SettingsRow { PermissionRow(kind: .accessibility) }
                }
                SettingsSeparator()
                SettingsRow {
                    SettingsSwitch(title: strings.freezeToggle,
                                   caption: strings.freezeCaption,
                                   isOn: $freeze)
                }
                SettingsSeparator()
                SettingsRow {
                    SettingsSwitch(title: strings.hideNextCapWindowsToggle,
                                   isOn: $hideNextCapWindows)
                }
                if !permissions.screenRecording {
                    SettingsSeparator()
                    SettingsRow { PermissionRow(kind: .screenRecording) }
                }
            }

            SettingsCard {
                SettingsRow {
                    SettingsControlRow(strings.delayLabel, controlWidth: nil) {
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
                        .labelsHidden()
                        .settingsSegmentedControl()
                    }
                }
                SettingsSeparator()
                SettingsRow {
                    SettingsSwitch(title: strings.pointerToggle, isOn: $includePointer)
                }
                SettingsSeparator()
                SettingsRow {
                    SettingsSwitch(title: strings.highlightWindowsToggle,
                                   caption: strings.highlightWindowsCaption,
                                   isOn: $highlightWindows)
                }
            }

            SettingsCard {
                SettingsRow { moreOptionsDisclosure }
            }
        }
    }

    /// Loupe and preview options, folded behind the single "more options"
    /// entry so the general pane stays scannable.
    private var moreOptionsDisclosure: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: SettingsStyle.rowStackSpacing) {
                SettingsSwitch(title: strings.loupeStartsOnToggle, isOn: $loupeStartsOn)
                SettingsSwitch(title: strings.loupeRememberZoomToggle, isOn: $rememberLoupeZoom)
                if !rememberLoupeZoom {
                    SettingsControlRow(strings.loupeDefaultZoomLabel) {
                        Picker(strings.loupeDefaultZoomLabel, selection: $loupeDefaultZoom) {
                            ForEach(ScreenshotSupport.captureLoupeDefaultZooms,
                                    id: \.self) { zoom in
                                Text(zoom.formatted(
                                    .number.precision(.fractionLength(0...1))) + "×")
                                    .tag(zoom)
                            }
                        }
                        .labelsHidden()
                    }
                }
                SettingsControlRow(strings.loupeWheelZoomLabel) {
                    Picker(strings.loupeWheelZoomLabel, selection: $steppedLoupeZoomByDefault) {
                        Text(strings.loupeZoomFast).tag(false)
                        Text(strings.loupeZoomStepped).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .settingsSegmentedControl()
                }
                SettingsStyle.caption(strings.loupeZoomOptionCaption)
                SettingsControlRow(strings.previewPositionLabel) {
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
                    .labelsHidden()
                }
                SettingsSwitch(title: strings.previewFocusToggle,
                               caption: strings.previewFocusCaption,
                               isOn: $previewTakesFocus)
            }
            .padding(.top, SettingsStyle.rowStackSpacing)
        } label: {
            Text(FeatureStrings.recorder(l10n.language).moreOptions)
                .font(.system(size: SettingsStyle.rowTitleFontSize))
        }
    }

    /// The optional global hotkeys, all in one card.
    private var shortcutsCard: some View {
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
            VStack(alignment: .leading, spacing: SettingsStyle.rowStackSpacing) {
                SettingsSwitch(title: title, isOn: enabled)
                    .onChange(of: enabled.wrappedValue) { _, _ in
                        ScreenshotService.shared.syncWithPreferences()
                    }
                ShortcutPreferenceRow(role: role, isEnabled: enabled.wrappedValue) {
                    ScreenshotService.shared.syncWithPreferences()
                }
                if enabled.wrappedValue, failed {
                    Text(l10n.s.shortcutUnavailable)
                        .font(.system(size: SettingsStyle.subtitleFontSize))
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    /// Clipboard, then save location and naming, then the remaining output
    /// options.
    private var saveSections: some View {
        VStack(alignment: .leading, spacing: SettingsStyle.sectionSpacing) {
            SettingsCard {
                SettingsRow {
                    SettingsSwitch(title: strings.autoCopyToggle,
                                   caption: strings.autoCopyCaption,
                                   isOn: $copyToClipboard)
                }
                SettingsSeparator()
                SettingsRow {
                    SettingsSwitch(title: strings.copyImageOnlyToggle,
                                   caption: strings.copyImageOnlyCaption,
                                   isOn: $copyImageOnly)
                }
            }

            SettingsCard {
                SettingsRow {
                    SettingsControlRow(strings.folderLabel,
                                       controlWidth: SettingsStyle.wideControlColumnWidth) {
                        folderControls
                    }
                }
                SettingsSeparator()
                SettingsRow {
                    VStack(alignment: .leading, spacing: SettingsStyle.rowStackSpacing) {
                        SettingsControlRow(
                            strings.subfolderLabel,
                            controlWidth: SettingsStyle.wideControlColumnWidth) {
                            subfolderControls
                        }
                        SettingsStyle.caption(strings.subfolderCaption)
                    }
                }
                SettingsSeparator()
                SettingsRow {
                    VStack(alignment: .leading, spacing: SettingsStyle.rowStackSpacing) {
                        SettingsControlRow(
                            strings.fileNamePatternLabel,
                            controlWidth: SettingsStyle.wideControlColumnWidth) {
                            fileNameControls
                        }
                        SettingsStyle.caption(strings.fileNamePatternCaption)
                    }
                }
                if ScreenshotSupport.fileNamePatternUsesNumber(fileNamePattern) {
                    SettingsSeparator()
                    SettingsRow {
                        SettingsControlRow(
                            strings.fileNumberStartLabel,
                            subtitle: String(format: strings.fileNumberNextFormat, nextNumber),
                            controlWidth: SettingsStyle.wideControlColumnWidth) {
                            numberControls
                        }
                    }
                }
            }

            SettingsCard {
                SettingsRow {
                    SettingsSwitch(title: strings.addToShelfToggle,
                                   caption: strings.addToShelfCaption,
                                   isOn: addToShelfBinding)
                        .disabled(!shelfIsOn)
                }
                SettingsSeparator()
                SettingsRow {
                    SettingsSwitch(title: strings.downscaleToggle,
                                   caption: strings.downscaleCaption,
                                   isOn: $downscale)
                }
            }
        }
    }

    /// Editor tool ordering and per-tool shortcut keys.
    private var editorCard: some View {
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

    private var folderControls: some View {
        HStack(spacing: SettingsStyle.rowStackSpacing) {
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

    private var subfolderControls: some View {
        HStack(spacing: SettingsStyle.rowStackSpacing) {
            if !saveSubfolder.isEmpty {
                Text(ScreenshotSupport.expandSaveSubfolder(saveSubfolder, date: Date()))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            TextField("", text: $saveSubfolder)
                .textFieldStyle(.roundedBorder)
                .frame(width: SettingsStyle.textFieldWidth)
        }
    }

    private var fileNameControls: some View {
        HStack(spacing: SettingsStyle.rowStackSpacing) {
            Text(fileNamePreview)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            TextField("", text: $fileNamePattern)
                .textFieldStyle(.roundedBorder)
                .frame(width: SettingsStyle.textFieldWidth)
        }
    }

    private var numberControls: some View {
        HStack(spacing: SettingsStyle.rowStackSpacing) {
            TextField("", value: $numberStart, formatter: Self.numberFieldFormatter)
                .textFieldStyle(.roundedBorder)
                .frame(width: SettingsStyle.numberFieldWidth)
            Stepper("", value: $numberStart, in: 0...999_999)
                .labelsHidden()
            Button(strings.fileNumberResetButton) {
                nextNumber = numberStart
            }
        }
        .onChange(of: numberStart) { _, newValue in
            nextNumber = newValue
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
