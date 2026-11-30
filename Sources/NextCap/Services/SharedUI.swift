// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// A single keyboard key drawn like a physical keycap. Used across Settings and
/// onboarding to show shortcuts such as ⌘X / ⌘V.
struct KeyCap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .frame(minWidth: 20, minHeight: 22)
            .padding(.horizontal, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
            )
    }
}

/// A row of keycaps for a shortcut, e.g. ["⌘", "X"].
struct ShortcutCaps: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                KeyCap(label: key)
            }
        }
    }
}

struct HUDBackdrop: View {
    enum Contrast {
        case standard
        case high
    }

    var cornerRadius: CGFloat = 0
    var contrast: Contrast = .standard
    var opacity: Double = 1

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(DefaultsKey.liquidGlassEnabled) private var liquidGlassEnabled = false

    private var materialOpacity: Double {
        reduceTransparency ? 1 : min(max(opacity, 0), 1)
    }

    /// Chosen from the worst case rather than by eye: a panel over a full white
    /// window in the dark theme, or over a full black one in the light theme,
    /// with the material assumed to hold nothing back. At these values the
    /// plate alone carries white text to 4.8:1 and black text to 5.3:1, both
    /// past the 4.5:1 the accessibility guidelines ask of body text, and the
    /// real material only ever adds to that.
    static func plateOpacity(dark: Bool) -> Double { dark ? 0.55 : 0.5 }

    private var plateOpacity: Double {
        guard contrast == .high, !reduceTransparency else { return 0 }
        return Self.plateOpacity(dark: colorScheme == .dark)
    }

    /// Whether the backdrop is drawn as Liquid Glass instead of the classic
    /// material. Settings asks too, to know when `opacity` has nothing to fade.
    static func drawsLiquidGlass(enabled: Bool, reduceTransparency: Bool) -> Bool {
#if compiler(>=6.2)
        if #available(macOS 26.0, *) { return enabled && !reduceTransparency }
#endif
        return false
    }

    var body: some View {
#if compiler(>=6.2)
        if #available(macOS 26.0, *),
           Self.drawsLiquidGlass(enabled: liquidGlassEnabled, reduceTransparency: reduceTransparency) {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.clear)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(colorScheme == .dark ? Color.black : Color.white)
                        .opacity(plateOpacity)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08), lineWidth: 0.8)
                )
        } else {
            classicBackdrop
        }
#else
        classicBackdrop
#endif
    }

    @ViewBuilder
    private var classicBackdrop: some View {
        HUDBackdropMaterial(cornerRadius: cornerRadius, opacity: materialOpacity)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(colorScheme == .dark ? Color.black : Color.white)
                    .opacity(plateOpacity)
            )
    }
}

/// The material itself.
///
/// The corner radius rounds the effect view's own layer, which matters for the
/// behind-window blur: SwiftUI's `.clipShape` rounds the drawn content but does
/// not clip an `NSVisualEffectView`'s behind-window material, so the blur (and
/// the borderless window's shadow, computed from it) keeps the full rectangular
/// bounds. Against a contrasty desktop that rectangle reads as a faint extra
/// outline just outside the rounded card, and whether it shows depends on what
/// is behind the window, which is why it looks intermittent. Clipping the layer
/// to the same radius as the card removes it. Pass the card's corner radius.
private struct HUDBackdropMaterial: NSViewRepresentable {
    var cornerRadius: CGFloat = 0
    var opacity: Double = 1

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: NSVisualEffectView) {
        view.alphaValue = CGFloat(opacity)
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
    }
}

/// A disclosure header where the whole row toggles the group and the chevron
/// sits on the trailing side, the way a drop-down reads. The label supplies
/// the row's one Spacer, so trailing accessories stay flush to the chevron.
struct DisclosureHeaderRow<Label: View>: View {
    @ObservedObject private var l10n = L10n.shared

    private let isExpanded: Binding<Bool>
    private let label: () -> Label

    init(isExpanded: Binding<Bool>, @ViewBuilder label: @escaping () -> Label) {
        self.isExpanded = isExpanded
        self.label = label
    }

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                isExpanded.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                label()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isExpanded.wrappedValue
            ? l10n.s.disclosureExpanded : l10n.s.disclosureCollapsed)
    }
}

/// A checkbox that can also show AppKit's mixed state, which SwiftUI's Toggle
/// cannot draw. One control stands for a list of independently checkable rows:
/// all checked, none, or a dash for some of each.
struct MixedStateCheckbox: NSViewRepresentable {
    let title: String
    let isOn: Bool
    let isMixed: Bool
    var isEnabled = true
    /// The title's point size, matched to the text around each use site.
    var fontSize: CGFloat = 12

    let onToggle: () -> Void

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: context.coordinator,
                              action: #selector(Coordinator.toggled(_:)))
        button.allowsMixedState = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.onToggle = onToggle
        button.title = title
        button.font = .systemFont(ofSize: fontSize)
        button.isEnabled = isEnabled
        // The model decides the value; AppKit's own click cycling is undone
        // here on the next render.
        button.state = isMixed ? .mixed : (isOn ? .on : .off)
    }

    func makeCoordinator() -> Coordinator { Coordinator(onToggle: onToggle) }

    final class Coordinator: NSObject {
        var onToggle: () -> Void

        init(onToggle: @escaping () -> Void) { self.onToggle = onToggle }

        @objc func toggled(_ sender: NSButton) { onToggle() }
    }
}

extension View {
    /// Child rows sit inset under their group's header row.
    func disclosureIndent() -> some View {
        padding(.leading, 25)
    }
}
