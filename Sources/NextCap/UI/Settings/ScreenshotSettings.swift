// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Which slice of the capture preferences the settings window shows. The
/// panes partition the preferences — every control lives in exactly one —
/// so nothing repeats across pages.
enum ScreenshotCaptureSettingsPage: Hashable {
    case general
    case app
    case shortcuts
    case save
    case editor
}

struct ScreenshotCaptureSettings: View {
    var page: ScreenshotCaptureSettingsPage = .general
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = ScreenshotService.shared
    @ObservedObject private var captureService = ScreenCaptureService.shared
    @ObservedObject private var recentCaptures = RecentCaptureService.shared
    @ObservedObject private var login = LaunchAtLoginService.shared
    @AppStorage(DefaultsKey.screenshotShortcutEnabled)
    private var captureShortcutEnabled = true
    @AppStorage(DefaultsKey.screenshotRepeatRegionShortcutEnabled)
    private var repeatRegionShortcutEnabled = true
    @AppStorage(DefaultsKey.screenshotScrollingShortcutEnabled)
    private var scrollingShortcutEnabled = true
    @AppStorage(DefaultsKey.recorderShortcutEnabled)
    private var recorderShortcutEnabled = true
    @AppStorage(DefaultsKey.recentCapturesShortcutEnabled)
    private var recentCapturesShortcutEnabled = true
    @AppStorage(DefaultsKey.screenshotFullScreenShortcutEnabled)
    private var fullScreenShortcutEnabled = true
    @AppStorage(DefaultsKey.screenshotLastCaptureShortcutEnabled)
    private var lastCaptureShortcutEnabled = true
    @AppStorage(DefaultsKey.screenshotClipboardShortcutEnabled)
    private var clipboardShortcutEnabled = true
    @AppStorage(DefaultsKey.screenshotLocalImageShortcutEnabled)
    private var localImageShortcutEnabled = true
    @AppStorage(DefaultsKey.screenshotScrollingAutoScroll) private var autoScroll = false
    @AppStorage(DefaultsKey.screenshotFreeze) private var freeze = true
    @AppStorage(DefaultsKey.screenshotHideNextCapWindows) private var hideNextCapWindows = true
    @AppStorage(DefaultsKey.screenshotShowCaptureMenuOnShortcut) private var showCaptureMenu = true
    @AppStorage(DefaultsKey.screenshotSaveFolder) private var saveFolder = ""
    @AppStorage(DefaultsKey.screenshotSaveSubfolder) private var saveSubfolder = ""
    @AppStorage(DefaultsKey.screenshotFileNamePattern) private var fileNamePattern = ""
    @AppStorage(DefaultsKey.screenshotFileNumberStart) private var numberStart = 1
    @AppStorage(DefaultsKey.screenshotFileNumberNext) private var nextNumber = 1
    @AppStorage(DefaultsKey.screenshotIncludePointer) private var includePointer = false
    @AppStorage(DefaultsKey.screenshotHighlightWindows) private var highlightWindows = true
    @AppStorage(DefaultsKey.recorderClickHighlightEnabled)
    private var clickHighlightEnabled = true
    @AppStorage(DefaultsKey.recorderClickHighlightColor)
    private var clickHighlightColor = ClickHighlightColor.white.rawValue
    @AppStorage(DefaultsKey.recorderClickHighlightStyle)
    private var clickHighlightStyle = ClickHighlightStyle.ring.rawValue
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
    @AppStorage(DefaultsKey.screenshotPreviewPosition) private var previewPositionRaw = ""
    @AppStorage(DefaultsKey.screenshotPreviewTakesFocus) private var previewTakesFocus = true
    @AppStorage(DefaultsKey.appearance) private var appearanceRaw = AppAppearance.system.rawValue
    @ObservedObject private var updates = UpdateService.shared

    private var strings: ScreenshotFeatureStrings {
        FeatureStrings.screenshot(l10n.language)
    }

    /// The pane's own name, shown as the heading at the top of the detail
    /// column.
    private var pageTitle: String {
        switch page {
        case .general: strings.settingsGeneralTitle
        case .app: strings.settingsAppTitle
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
                case .app:
                    appSections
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
        // A long-running menu bar app otherwise checks only at launch; opening
        // the pane after a day gives the daily check another chance.
        .task { updates.autoCheckIfDue() }
    }

    /// Capture behaviour, delay and pointer, then the loupe's own options and
    /// the quick preview — the General pane stays capture-only; app chrome and
    /// permissions live in the App pane.
    private var generalSections: some View {
        VStack(alignment: .leading, spacing: SettingsStyle.sectionSpacing) {
            SettingsCard {
                SettingsRow {
                    SettingsSwitch(title: strings.scrollingAutoScrollToggle,
                                   caption: strings.scrollingAutoScrollCaption,
                                   isOn: $autoScroll)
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
                SettingsSeparator()
                SettingsRow {
                    // Applies to every entry — menu item, shortcut or button.
                    SettingsSwitch(title: strings.showCaptureMenu,
                                   caption: strings.showCaptureMenuCaption,
                                   isOn: $showCaptureMenu)
                        .onChange(of: showCaptureMenu) { _, isOn in
                            ScreenCaptureTool.setShowsCaptureMenu(isOn)
                        }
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
                SettingsRow {
                    SettingsSwitch(title: strings.loupeStartsOnToggle, isOn: $loupeStartsOn)
                }
                SettingsSeparator()
                SettingsRow {
                    SettingsSwitch(title: strings.loupeRememberZoomToggle,
                                   isOn: $rememberLoupeZoom)
                }
                if !rememberLoupeZoom {
                    SettingsSeparator()
                    SettingsRow {
                        SettingsControlRow(strings.loupeDefaultZoomLabel) {
                            Picker(strings.loupeDefaultZoomLabel,
                                   selection: $loupeDefaultZoom) {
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
                }
                SettingsSeparator()
                SettingsRow {
                    VStack(alignment: .leading,
                           spacing: SettingsStyle.rowStackSpacing) {
                        SettingsControlRow(strings.loupeWheelZoomLabel) {
                            Picker(strings.loupeWheelZoomLabel,
                                   selection: $steppedLoupeZoomByDefault) {
                                Text(strings.loupeZoomFast).tag(false)
                                Text(strings.loupeZoomStepped).tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .settingsSegmentedControl()
                        }
                        SettingsStyle.caption(strings.loupeZoomOptionCaption)
                    }
                }
            }

            SettingsCard {
                SettingsRow {
                    SettingsControlRow(strings.previewPositionLabel) {
                        Picker(strings.previewPositionLabel,
                               selection: $previewPositionRaw) {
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
                }
                SettingsSeparator()
                SettingsRow {
                    SettingsSwitch(title: strings.previewFocusToggle,
                                   caption: strings.previewFocusCaption,
                                   isOn: $previewTakesFocus)
                }
            }

            recorderClickHighlightCard
        }
    }

    /// 屏幕录制的点击反馈：开关、光圈颜色、动画样式。录制时画在光标处并一起录进画面。
    private var recorderClickHighlightCard: some View {
        let recorder = FeatureStrings.recorder(l10n.language)
        return SettingsCard {
            SettingsRow {
                SettingsSwitch(title: recorder.clickRingToggle,
                               isOn: $clickHighlightEnabled)
            }
            if clickHighlightEnabled {
                SettingsSeparator()
                SettingsRow {
                    SettingsControlRow(recorder.clickRingColorLabel) {
                        HStack(spacing: 10) {
                            ForEach(ClickHighlightColor.allCases) { option in
                                Button {
                                    clickHighlightColor = option.rawValue
                                } label: {
                                    Circle()
                                        .fill(Color(nsColor: option.nsColor))
                                        .frame(width: 16, height: 16)
                                        .overlay(Circle().strokeBorder(.primary.opacity(
                                            clickHighlightColor == option.rawValue ? 0.9 : 0.15),
                                            lineWidth: clickHighlightColor == option.rawValue ? 2 : 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                SettingsSeparator()
                SettingsRow {
                    SettingsControlRow(recorder.clickRingStyleLabel) {
                        Picker(recorder.clickRingStyleLabel, selection: $clickHighlightStyle) {
                            Text(recorder.clickRingStyleRing)
                                .tag(ClickHighlightStyle.ring.rawValue)
                            Text(recorder.clickRingStylePulse)
                                .tag(ClickHighlightStyle.pulse.rawValue)
                            Text(recorder.clickRingStyleSpark)
                                .tag(ClickHighlightStyle.spark.rawValue)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .settingsSegmentedControl()
                    }
                }
            }
        }
    }

    /// App-level preferences: appearance, language, login item and the two TCC
    /// permissions. Kept apart from the capture cards so General stays about
    /// what a capture does.
    private var appSections: some View {
        VStack(alignment: .leading, spacing: SettingsStyle.sectionSpacing) {
            appCard
            permissionsCard
            updateCard
            repositoryCard
        }
        // 每次打开这一页都查一次：每日节流只属于启动检查，页面上必须看到的是此刻的
        // 结果，而不是几小时前那次。去抖与「已有结果不闪掉」都在服务里。
        .onAppear { updates.checkWhenPaneOpens() }
    }

    /// Version and the one button that can move this build forward. The
    /// download only swaps a real app bundle; in a development run the same
    /// button opens the release page instead.
    private var updateCard: some View {
        SettingsCard {
            SettingsRow {
                HStack(spacing: SettingsStyle.labelControlSpacing) {
                    VStack(alignment: .leading, spacing: SettingsStyle.titleSubtitleSpacing) {
                        Text(strings.updateTitle)
                        SettingsStyle.caption(updateStatus)
                    }
                    Spacer(minLength: SettingsStyle.labelControlSpacing)
                    updateAction
                }
            }
        }
    }

    private var updateStatus: String {
        switch updates.phase {
        case .idle, .checking:
            return "v\(updates.currentVersion)"
        case .upToDate:
            return "v\(updates.currentVersion) · \(strings.updateUpToDate)"
        case .available(let release):
            return "\(strings.updateFound) v\(release.version)"
        case .working:
            return strings.updateWorking
        case .failed:
            return strings.updateFailed
        }
    }

    @ViewBuilder
    private var updateAction: some View {
        switch updates.phase {
        case .idle, .failed, .upToDate:
            Button(strings.updateCheck) { updates.check() }
                .controlSize(.small)
        case .checking, .working:
            ProgressView()
                .controlSize(.small)
        case .available:
            Button(strings.updateInstall) { updates.downloadAndInstall() }
                .controlSize(.small)
        }
    }

    /// One always-present way to the source and issue tracker; the sidebar's
    /// version line stays plain text so a stray click cannot leave the app.
    private var repositoryCard: some View {
        SettingsCard {
            SettingsRow {
                HStack(spacing: SettingsStyle.labelControlSpacing) {
                    Text("GitHub")
                    Spacer(minLength: SettingsStyle.labelControlSpacing)
                    Link("demo007x/nextcap",
                         destination: URL(string: "https://github.com/demo007x/nextcap")!)
                        .controlSize(.small)
                }
            }
        }
    }

    /// Appearance, language and the login item apply to every window, so they
    /// open the pane instead of being folded into a capture card.
    private var appCard: some View {
        SettingsCard {
            SettingsRow {
                SettingsControlRow(strings.appearanceLabel) {
                    Picker(strings.appearanceLabel, selection: $appearanceRaw) {
                        Text(strings.appearanceSystem).tag(AppAppearance.system.rawValue)
                        Text(strings.appearanceLight).tag(AppAppearance.light.rawValue)
                        Text(strings.appearanceDark).tag(AppAppearance.dark.rawValue)
                    }
                    .labelsHidden()
                    .onChange(of: appearanceRaw) { _, raw in
                        AppAppearance.apply(raw)
                    }
                }
            }
            SettingsSeparator()
            SettingsRow {
                SettingsControlRow(l10n.s.languageLabel) { languagePicker }
            }
            SettingsSeparator()
            SettingsRow {
                SettingsSwitch(title: l10n.s.launchAtLogin, isOn: launchAtLoginBinding)
            }
            if login.needsApproval {
                SettingsSeparator()
                SettingsRow {
                    VStack(alignment: .leading,
                           spacing: SettingsStyle.rowStackSpacing) {
                        SettingsStyle.caption(l10n.s.launchAtLoginNeedsApproval)
                        Button(l10n.s.permissionOpenSettings) {
                            login.openLoginItemsSettings()
                        }
                        .controlSize(.small)
                    }
                }
            } else if login.needsApplicationsFolder {
                SettingsSeparator()
                SettingsRow {
                    SettingsStyle.caption(l10n.s.launchAtLoginNeedsApplications)
                }
            }
        }
    }

    /// The two TCC permissions a capture depends on, with the request and
    /// System Settings paths always visible instead of only while missing.
    private var permissionsCard: some View {
        SettingsCard {
            SettingsRow { PermissionRow(kind: .screenRecording) }
            SettingsSeparator()
            SettingsRow { PermissionRow(kind: .accessibility) }
            SettingsSeparator()
            SettingsRow { SettingsStyle.caption(l10n.s.permissionRestartNote) }
        }
    }

    private var languagePicker: some View {
        Picker(l10n.s.languageLabel, selection: languageSelection) {
            Text(strings.languageSystem).tag(L10n.systemLanguageTag)
            ForEach(AppLanguage.allCases) { language in
                Text(language.displayName).tag(language.rawValue)
            }
        }
        .labelsHidden()
    }

    /// "Follow system" is a stored marker rather than a language code, so the
    /// picker reads and writes that marker alongside concrete languages.
    private var languageSelection: Binding<String> {
        Binding {
            l10n.isFollowingSystemLanguage
                ? L10n.systemLanguageTag
                : l10n.language.rawValue
        } set: { raw in
            if raw == L10n.systemLanguageTag {
                l10n.followSystemLanguage()
            } else if let language = AppLanguage(rawValue: raw) {
                l10n.language = language
            }
        }
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding { login.isOn } set: { login.setEnabled($0) }
    }

    /// Two groups in the same order as the status menu: capture actions first,
    /// then the actions that work on existing captures.
    private var shortcutsCard: some View {
        VStack(alignment: .leading, spacing: SettingsStyle.sectionSpacing) {
            SettingsCard {
                shortcutGroup(title: strings.captureButton,
                              enabled: $captureShortcutEnabled,
                              failed: captureService.toolShortcutRegistrationFailures.contains(.screenshot),
                              role: .screenshot)
                SettingsSeparator()
                shortcutGroup(title: strings.repeatLastRegion,
                              enabled: $repeatRegionShortcutEnabled,
                              failed: service.repeatRegionShortcutRegistrationFailed,
                              role: .screenshotRepeatRegion)
                SettingsSeparator()
                shortcutGroup(title: strings.scrollingCaptureTitle,
                              enabled: $scrollingShortcutEnabled,
                              failed: captureService.toolShortcutRegistrationFailures.contains(.scrolling),
                              role: .screenshotScrolling)
                SettingsSeparator()
                shortcutGroup(title: FeatureStrings.recorder(l10n.language).pageTitle,
                              enabled: $recorderShortcutEnabled,
                              failed: captureService.toolShortcutRegistrationFailures.contains(.recording),
                              role: .screenRecorder)
                SettingsSeparator()
                shortcutGroup(title: strings.fullScreenShortcutTitle,
                              enabled: $fullScreenShortcutEnabled,
                              failed: service.fullScreenShortcutRegistrationFailed,
                              role: .screenshotFullScreen)
            }

            SettingsCard {
                shortcutGroup(title: FeatureStrings.recentCaptures(l10n.language).title,
                              enabled: $recentCapturesShortcutEnabled,
                              failed: recentCaptures.shortcutRegistrationFailed,
                              role: .recentCaptures)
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
                SettingsSeparator()
                shortcutGroup(title: strings.editLocalImage,
                              enabled: $localImageShortcutEnabled,
                              failed: service.localImageShortcutRegistrationFailed,
                              role: .screenshotLocalImage)
            }
        }
    }

    private func shortcutGroup(title: String,
                               enabled: Binding<Bool>,
                               failed: Bool,
                               role: GlobalShortcutRole) -> some View {
        SettingsRow {
            VStack(alignment: .leading, spacing: SettingsStyle.rowStackSpacing) {
                HStack(spacing: 12) {
                    Text(title)
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    ShortcutPreferenceRow(role: role,
                                          isEnabled: enabled.wrappedValue,
                                          showsLabel: false) {
                        syncShortcutServices()
                    }
                    Toggle("", isOn: enabled)
                        .labelsHidden()
                        .accessibilityLabel(title)
                        .onChange(of: enabled.wrappedValue) { _, _ in
                            syncShortcutServices()
                        }
                }
                if enabled.wrappedValue, failed {
                    Text(l10n.s.shortcutUnavailable)
                        .font(.system(size: SettingsStyle.subtitleFontSize))
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    /// Each shortcut belongs to the service that registers it, so every one of
    /// them re-reads the preferences after a toggle or a new combination.
    private func syncShortcutServices() {
        ScreenshotService.shared.syncWithPreferences()
        ScreenCaptureService.shared.syncWithPreferences()
        RecentCaptureService.shared.syncWithPreferences()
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
