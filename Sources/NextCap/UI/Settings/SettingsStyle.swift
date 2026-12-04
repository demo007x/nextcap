// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// The look of the Mac's own Settings, so the preferences read as part of the
// system: a white page, near-white cards with 12-pt corners and 24-pt gaps,
// one control per row with its caption directly underneath, and hairlines
// inset to where the text starts.

import AppKit
import SwiftUI

enum SettingsStyle {
    static let cardCornerRadius: CGFloat = 12
    static let pagePadding: CGFloat = 20
    static let sectionSpacing: CGFloat = 24
    static let rowInset: CGFloat = 14
    static let rowVerticalPadding: CGFloat = 10
    static let minRowHeight: CGFloat = 40

    /// Type ramp shared by every pane; the sizes are the Mac's Settings
    /// hierarchy rather than the semantic `.caption` (which shrinks further).
    static let pageTitleFontSize: CGFloat = 17
    static let rowTitleFontSize: CGFloat = 13
    static let subtitleFontSize: CGFloat = 12
    static let titleSubtitleSpacing: CGFloat = 3
    static let rowStackSpacing: CGFloat = 8

    /// The control column: switches and segmented pickers share one width, so
    /// their trailing edges line up down the page instead of each row sizing
    /// itself. Text-entry rows take the wider column.
    static let controlColumnWidth: CGFloat = 200
    static let wideControlColumnWidth: CGFloat = 260
    static let labelControlSpacing: CGFloat = 16
    static let textFieldWidth: CGFloat = 150
    static let numberFieldWidth: CGFloat = 70

    /// The Mac's segmented control is 24 pt tall with 12-pt labels; SwiftUI's
    /// default control is taller and its labels larger, which throws off the
    /// row rhythm next to the 13-pt titles.
    static let controlFontSize: CGFloat = 12
    static let segmentedControlHeight: CGFloat = 24

    static let sidebarWidth: CGFloat = 222
    static let sidebarRowHeight: CGFloat = 30
    static let sidebarRowInset: CGFloat = 14
    static let sidebarRowSpacing: CGFloat = 10
    static let sidebarTitleFontSize: CGFloat = 13
    static let sidebarIconSize: CGFloat = 18
    static let sidebarGlyphSize: CGFloat = 12
    static let sidebarIconCornerRadius: CGFloat = 5
    static let sidebarSelectionRadius: CGFloat = 8
    static let sidebarSelectionVerticalInset: CGFloat = 1
    static let sidebarTopContentInset: CGFloat = 4
    static let sidebarFooterFontSize: CGFloat = 11
    static let sidebarVersionFontSize: CGFloat = 10
    static let sidebarFooterIconSize: CGFloat = 22
    static let sidebarFooterSpacing: CGFloat = 8
    static let sidebarFooterLineSpacing: CGFloat = 1
    static let sidebarFooterVerticalPadding: CGFloat = 10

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

    /// The 12-pt caption that explains a control, under it in the same row.
    static func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: subtitleFontSize))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// Match the Mac's segmented control: its 24-pt height and 12-pt labels
    /// keep the picker on the same baseline and rhythm as the row titles.
    func settingsSegmentedControl() -> some View {
        font(.system(size: SettingsStyle.controlFontSize))
            .frame(height: SettingsStyle.segmentedControlHeight)
    }
}

/// The pane's title at the top of the page, with an optional line under it.
struct SettingsPageTitle: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsStyle.titleSubtitleSpacing) {
            Text(title)
                .font(.system(size: SettingsStyle.pageTitleFontSize, weight: .semibold))
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: SettingsStyle.subtitleFontSize))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One row with its label on the left and a control column at the trailing
/// edge, so switches and pickers line up across every pane. A `nil` width lets
/// the control keep its own size — the delay picker's localized segment labels
/// outgrow the shared column and would otherwise truncate.
struct SettingsControlRow<Control: View>: View {
    private let title: String
    private let subtitle: String?
    private let controlWidth: CGFloat?
    private let control: Control

    init(_ title: String, subtitle: String? = nil,
         controlWidth: CGFloat? = SettingsStyle.controlColumnWidth,
         @ViewBuilder control: () -> Control) {
        self.title = title
        self.subtitle = subtitle
        self.controlWidth = controlWidth
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: SettingsStyle.labelControlSpacing) {
            VStack(alignment: .leading, spacing: SettingsStyle.titleSubtitleSpacing) {
                Text(title)
                    .font(.system(size: SettingsStyle.rowTitleFontSize))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: SettingsStyle.subtitleFontSize))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: SettingsStyle.labelControlSpacing)
            if let controlWidth {
                control
                    .frame(width: controlWidth, alignment: .trailing)
            } else {
                control
                    .fixedSize()
            }
        }
    }
}

/// A switch row the way the Mac's Settings draws it: the label on the left,
/// the switch at the row's trailing edge. A caption that is too long for the
/// label column goes on its own full-width line under the row.
struct SettingsSwitch: View {
    let title: String
    var subtitle: String? = nil
    var caption: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsStyle.rowStackSpacing) {
            SettingsControlRow(title, subtitle: subtitle) {
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel(title)
            }
            if let caption {
                SettingsStyle.caption(caption)
            }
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
///
/// The document view gets the content constrained to the clip's width before
/// it is hosted. NSHostingView measures its intrinsic height at the content's
/// ideal (unbounded) width, so captions that wrap to more lines once the width
/// is known did not fit the height it reported and SwiftUI squeezed every row
/// into it, overlapping the text.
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
        let scroll = SettingsScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .allowed
        scroll.onClipWidthChange = { [weak coordinator = context.coordinator] width in
            coordinator?.setWidth(width)
        }

        let host = WheelForwardingHostingView<AnyView>(rootView: AnyView(content))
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
        context.coordinator.updateContent(AnyView(content))
        context.coordinator.resetKey = resetKey
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.updateContent(AnyView(content))
        if context.coordinator.resetKey != resetKey {
            context.coordinator.resetKey = resetKey
            let clip = scroll.contentView
            clip.scroll(to: NSPoint(x: 0, y: 0))
            scroll.reflectScrolledClipView(clip)
        }
    }

    final class Coordinator {
        var host: WheelForwardingHostingView<AnyView>?
        var resetKey: String?
        private var content: AnyView?
        private var width: CGFloat = 0

        /// A content change only swaps the root view in place; the hosting view
        /// instance stays put, so a field being edited keeps its focus. Only a
        /// measured width change needs the page re-framed for height.
        func updateContent(_ newContent: AnyView) {
            content = newContent
            guard width > 0 else { return }
            // The page must keep the clip width, otherwise the swap re-flows at
            // its ideal width and the measured height no longer matches.
            host?.rootView = AnyView(newContent.frame(width: width, alignment: .top))
        }

        func setWidth(_ newWidth: CGFloat) {
            guard newWidth > 0, abs(newWidth - width) > 0.5 else { return }
            width = newWidth
            reload()
        }

        private func reload() {
            guard width > 0, let content else { return }
            host?.rootView = AnyView(content.frame(width: width, alignment: .top))
        }
    }
}

/// Tells the page how wide its clip became, so the hosting view can be rebuilt
/// at that width before it is asked for an intrinsic height.
private final class SettingsScrollView: NSScrollView {
    var onClipWidthChange: ((CGFloat) -> Void)?

    override func layout() {
        super.layout()
        onClipWidthChange?(contentView.bounds.width)
    }
}
