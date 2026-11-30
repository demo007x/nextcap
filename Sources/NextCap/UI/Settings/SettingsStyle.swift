// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// The look of the Mac's own Settings, so the preferences read as part of the
// system: a white page, near-white cards with 16-pt corners and 20-pt gaps,
// one control per row with its caption directly underneath, and hairlines
// inset to where the text starts.

import AppKit
import SwiftUI

enum SettingsStyle {
    static let cardCornerRadius: CGFloat = 16
    static let pagePadding: CGFloat = 20
    static let cardSpacing: CGFloat = 20
    static let rowInset: CGFloat = 16
    static let rowVerticalPadding: CGFloat = 10
    static let minRowHeight: CGFloat = 38

    /// Light: the near-white card the Mac's Settings draws on its white page.
    /// Dark: the lifted gray card on the near-black page.
    static let cardFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.165, green: 0.165, blue: 0.173, alpha: 1)
            : NSColor(srgbRed: 0.976, green: 0.976, blue: 0.976, alpha: 1)
    })

    static let pageFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.118, green: 0.118, blue: 0.118, alpha: 1)
            : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    })

    static let separator = Color.primary.opacity(0.07)

    /// The 13-pt caption that explains a control, under it in the same row.
    static func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A switch row the way the Mac's Settings draws it: the label on the left,
/// the switch at the row's trailing edge.
struct SettingsSwitch: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(title)
        }
    }
}

/// One card: a rounded rect holding its rows at the card's own fill.
struct SettingsCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: SettingsStyle.cardCornerRadius,
                                 style: .continuous)
                    .fill(SettingsStyle.cardFill)
            )
    }
}

/// One row: the control (and its caption), at the card's shared insets so
/// every pane breathes the same.
struct SettingsRow<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(.horizontal, SettingsStyle.rowInset)
            .padding(.vertical, SettingsStyle.rowVerticalPadding)
            .frame(minHeight: SettingsStyle.minRowHeight, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The hairline between two rows, starting where the text starts.
struct SettingsSeparator: View {
    var body: some View {
        Rectangle()
            .fill(SettingsStyle.separator)
            .frame(height: 1)
            .padding(.leading, SettingsStyle.rowInset)
    }
}

/// The page's vertical scroller. AppKit's, for the same reason the editor
/// canvas is: SwiftUI's ScrollView does not take the wheel on this macOS.
struct SettingsPageScroll<Content: View>: NSViewRepresentable {
    let content: Content
    /// Changes when the shown pane changes, so the new pane starts at its top
    /// instead of wherever the previous one was scrolled to.
    let resetKey: String

    init(resetKey: String, @ViewBuilder content: () -> Content) {
        self.resetKey = resetKey
        self.content = content()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .allowed

        let host = WheelForwardingHostingView(rootView: content)
        host.sizingOptions = [.intrinsicContentSize]
        host.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = host
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            host.widthAnchor.constraint(equalTo: clip.widthAnchor),
            host.topAnchor.constraint(equalTo: clip.topAnchor),
            host.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
        ])
        context.coordinator.host = host
        context.coordinator.resetKey = resetKey
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.host?.rootView = content
        if context.coordinator.resetKey != resetKey {
            context.coordinator.resetKey = resetKey
            let clip = scroll.contentView
            clip.scroll(to: NSPoint(x: 0, y: 0))
            scroll.reflectScrolledClipView(clip)
        }
    }

    final class Coordinator {
        var host: WheelForwardingHostingView<Content>?
        var resetKey: String?
    }
}
