// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// The recording editor's window content: a looping preview, two trim handles,
// the GIF size and rate, and one save button.

import AVKit
import SwiftUI

struct RecorderEditorView: View {
    @ObservedObject var model: RecorderEditorModel
    @ObservedObject private var l10n = L10n.shared

    private var strings: RecorderFeatureStrings {
        FeatureStrings.recorder(l10n.language)
    }

    var body: some View {
        VStack(spacing: 0) {
            RecorderPlayerView(player: model.player)
                .background(Color.black)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            controls
        }
        .frame(minWidth: 720, minHeight: 560)
        .overlay {
            if model.isExporting {
                exportingOverlay
            }
        }
        .onAppear { model.player.pause() }
        .onDisappear { model.stopPreview() }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    model.togglePlayback()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.bordered)
                .screenshotSafeHelp(model.isPlaying ? strings.stopButton : strings.startButton)

                VStack(spacing: 3) {
                    RecorderTrimSlider(start: $model.trimStart,
                                       end: $model.trimEnd,
                                       duration: max(model.duration, 0.1),
                                       minimumGap: 0.1)
                        .frame(height: 22)
                    HStack {
                        Text(Self.time(model.trimStart))
                        Spacer()
                        Text(Self.time(model.trimEnd))
                    }
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                Text(Self.time(model.selectedDuration))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 62, alignment: .trailing)
            }

            // Two rows on purpose: cramming the output size onto this row
            // squeezed the labels into one character per line.
            HStack(spacing: 18) {
                HStack(spacing: 8) {
                    Text(strings.gifSizeLabel)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                    Picker("", selection: $model.gifSize) {
                        Text(strings.gifSizeSmall).tag(RecorderGIFSize.small)
                        Text(strings.gifSizeMedium).tag(RecorderGIFSize.medium)
                        Text(strings.gifSizeLarge).tag(RecorderGIFSize.large)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                }
                HStack(spacing: 8) {
                    Text(strings.gifFrameRateLabel)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                    Picker("", selection: $model.frameRate) {
                        ForEach(RecorderGIFExporter.frameRates, id: \.self) { rate in
                            Text(String(format: strings.frameRateFormat, rate)).tag(rate)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                }
                Spacer(minLength: 0)
            }

            if let errorText = model.errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 12) {
                // What the export really produces, before anyone has to
                // discover it in a blurry file.
                Text("\(Int(model.outputSize.width)) × \(Int(model.outputSize.height))")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Spacer()
                Button(strings.cancelButton) {
                    if model.isExporting {
                        model.cancelExport()
                    } else {
                        model.onClose()
                    }
                }
                .keyboardShortcut(.cancelAction)
                Button(strings.saveGIFButton) {
                    chooseDestination()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.duration <= 0 || model.isExporting)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .onChange(of: model.trimStart) { _, _ in model.trimChanged() }
        .onChange(of: model.trimEnd) { _, _ in model.trimChanged() }
    }

    private var exportingOverlay: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            VStack(spacing: 12) {
                Text(strings.exportingLabel)
                    .font(.headline)
                ProgressView(value: model.exportProgress)
                    .frame(width: 260)
                Button(strings.cancelButton) {
                    model.cancelExport()
                }
            }
            .padding(24)
        }
    }

    private func chooseDestination() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.gif]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = defaultFileName()
        // The screenshot save folder is the app's one answer to "where do my
        // files go"; without one, the Desktop is the obvious landing spot.
        let saved = UserDefaults.standard.string(forKey: DefaultsKey.screenshotSaveFolder) ?? ""
        if !saved.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: (saved as NSString).expandingTildeInPath)
        } else {
            panel.directoryURL = FileManager.default.urls(for: .desktopDirectory,
                                                          in: .userDomainMask).first
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.beginExport(to: url)
    }

    private func defaultFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let prefix = strings.fileNamePrefix
        return "\(prefix) \(formatter.string(from: Date())).gif"
    }

    private static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00.0" }
        let minutes = Int(seconds) / 60
        let rest = seconds - Double(minutes * 60)
        return String(format: "%d:%04.1f", minutes, rest)
    }
}

private struct RecorderPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

/// Two handles over one track: the chosen range is drawn in the accent color,
/// and dragging outside either handle grabs the nearer one.
struct RecorderTrimSlider: View {
    @Binding var start: Double
    @Binding var end: Double
    let duration: Double
    let minimumGap: Double

    @State private var grabbed: Grabbed?

    private enum Grabbed {
        case start, end
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let startX = CGFloat(start / duration) * width
            let endX = CGFloat(end / duration) * width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.primary.opacity(0.10))
                    .frame(height: 6)
                    .frame(maxHeight: .infinity, alignment: .center)
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.accentColor)
                    .frame(width: max(0, endX - startX), height: 6)
                    .offset(x: startX)
                    .frame(maxHeight: .infinity, alignment: .center)
                handle(at: startX, active: grabbed == .start)
                handle(at: endX, active: grabbed == .end)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let x = min(max(value.location.x, 0), width)
                        if grabbed == nil {
                            grabbed = abs(x - startX) <= abs(x - endX) ? .start : .end
                        }
                        let time = Double(x / width) * duration
                        switch grabbed {
                        case .start:
                            start = min(max(0, time), end - minimumGap)
                        case .end:
                            end = max(min(duration, time), start + minimumGap)
                        case nil:
                            break
                        }
                    }
                    .onEnded { _ in grabbed = nil }
            )
        }
    }

    private func handle(at x: CGFloat, active: Bool) -> some View {
        Circle()
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2))
            .frame(width: 14, height: 14)
            .shadow(color: .black.opacity(active ? 0.28 : 0.16), radius: active ? 3 : 1.5, y: 1)
            .offset(x: x - 7)
    }
}
