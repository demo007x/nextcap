// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// The recording editor's window content: a looping preview, two trim handles,
// the GIF choices when saving a GIF, and one save button.

import AVKit
import SwiftUI
import UniformTypeIdentifiers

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
            VStack(spacing: 8) {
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

                    Spacer(minLength: 12)

                    // Where playback is, against the end of the chosen range.
                    Text("\(Self.time(model.currentTime)) / \(Self.time(model.trimEnd))")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                // Full width so its ends line up with the controls below; the
                // trim handles sit inside the track instead of overhanging it.
                RecorderTrimSlider(start: $model.trimStart,
                                   end: $model.trimEnd,
                                   duration: max(model.duration, 0.1),
                                   minimumGap: 0.1,
                                   playhead: model.currentTime)
                    .frame(height: 22)
            }

            // The take is the same movie; the container is picked here, at
            // export time. GIF then owns the size and smoothness choices.
            HStack(spacing: 18) {
                Picker("", selection: $model.output) {
                    Text("GIF").tag(RecorderOutput.gif)
                    Text("MP4").tag(RecorderOutput.video)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 140)

                if model.output == .gif {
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
                Button(model.output == .gif ? strings.saveGIFButton : strings.saveVideoButton) {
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
        panel.allowedContentTypes = [model.output.contentType]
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
        return "\(prefix) \(formatter.string(from: Date())).\(model.output.fileNameExtension)"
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
/// the playback position as a thin line, and dragging outside either handle
/// grabs the nearer one.
struct RecorderTrimSlider: View {
    @Binding var start: Double
    @Binding var end: Double
    let duration: Double
    let minimumGap: Double
    let playhead: Double

    /// The handle circle's diameter, shared by the drawing and the track's
    /// inset so the two ends of the bar stop overhanging the content edge.
    static let handleDiameter: CGFloat = 14
    static var handleRadius: CGFloat { handleDiameter / 2 }

    /// Clamped to the track and inset by the handle radius.
    static func playheadX(current: Double, duration: Double,
                          width: CGFloat, inset: CGFloat) -> CGFloat {
        guard width > 0, duration > 0, current.isFinite else { return inset }
        let fraction = min(max(current / duration, 0), 1)
        return inset + CGFloat(fraction) * max(0, width - inset * 2)
    }

    init(start: Binding<Double>, end: Binding<Double>, duration: Double,
         minimumGap: Double, playhead: Double) {
        _start = start
        _end = end
        self.duration = duration
        self.minimumGap = minimumGap
        self.playhead = playhead
    }

    @State private var grabbed: Grabbed?

    private enum Grabbed {
        case start, end
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let inset = Self.handleRadius
            let trackWidth = max(1, width - inset * 2)
            let startX = inset + CGFloat(start / duration) * trackWidth
            let endX = inset + CGFloat(end / duration) * trackWidth
            let playX = Self.playheadX(current: playhead, duration: duration,
                                       width: width, inset: inset)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.primary.opacity(0.10))
                    .frame(width: trackWidth, height: 6)
                    .offset(x: inset)
                    .frame(maxHeight: .infinity, alignment: .center)
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.accentColor)
                    .frame(width: max(0, endX - startX), height: 6)
                    .offset(x: startX)
                    .frame(maxHeight: .infinity, alignment: .center)
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.primary.opacity(0.85))
                    .frame(width: 2, height: 16)
                    .offset(x: playX - 1)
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
                        let time = min(max(Double((x - inset) / trackWidth) * duration, 0),
                                       duration)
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
            .frame(width: Self.handleDiameter, height: Self.handleDiameter)
            .shadow(color: .black.opacity(active ? 0.28 : 0.16), radius: active ? 3 : 1.5, y: 1)
            .offset(x: x - Self.handleRadius)
    }
}
