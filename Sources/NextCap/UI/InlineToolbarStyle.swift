// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The in-place tool strip's look, and the arithmetic that decides what fits
/// in it. The widths computed here and the pills SwiftUI lays out read the
/// same constants, so what fits on paper is what fits on screen.
enum InlineToolbarStyle {
    // The strip's slot, just outside the region.
    static let windowInset: CGFloat = 8
    static let canvasGap: CGFloat = 8
    /// The second level starts this far in from the first pill's edge.
    static let stagger: CGFloat = 20
    static let levelSpacing: CGFloat = 5

    // First pill: the tools, their overflow, scrolling capture, cancel,
    // confirm and the drag handle.
    static let toolWidth: CGFloat = 31
    static let toolHeight: CGFloat = 31
    static let toolSpacing: CGFloat = 1
    /// A group hairline: one point of line inside two and a half of air.
    static let separatorWidth: CGFloat = 6
    static let moreWidth: CGFloat = 24
    static let actionSize: CGFloat = 26
    /// The drag handle at the pill's tail: a grip the strip can be moved by.
    static let gripWidth: CGFloat = 22
    static let pillPaddingH: CGFloat = 6
    static let pillPaddingV: CGFloat = 3
    static let pillRadius: CGFloat = 12
    static let wellRadius: CGFloat = 8
    static var pillHeight: CGFloat { toolHeight + pillPaddingV * 2 }

    // Second level: a wrapping row of small chips.
    static let chipHeight: CGFloat = 22
    static let chipPaddingH: CGFloat = 6
    static let chipPaddingV: CGFloat = 2
    static let chipRadius: CGFloat = 10
    static let chipSpacing: CGFloat = 5
    static let chipRowSpacing: CGFloat = 5

    // MARK: Color

    /// The pill is solid white on purpose. A translucent material over a dark
    /// desktop lets the dark and the text behind bleed through, which is what
    /// made the strip read as muddy gray.
    static let surface = Color.white
    /// Icons and labels, a near-black ink.
    static let ink = Color(white: 0.13)
    static let hairline = Color.black.opacity(0.10)
    /// The one accent: a chosen tool, and the confirm button.
    static let accent = Color.accentColor
    static let accentWell = Color.accentColor.opacity(0.14)
    static let hoverWell = Color.black.opacity(0.06)
    static let pressedWell = Color.black.opacity(0.11)
    static let danger = Color(red: 1, green: 0.27, blue: 0.23)
    static let dangerWell = Color(red: 1, green: 0.27, blue: 0.23).opacity(0.13)

    // MARK: Fit

    /// Category grouping: selection / lines / shapes / text, stickers and
    /// counters / blur and focus / canvas.
    static func toolGroup(_ tool: ScreenshotSupport.Tool) -> Int {
        switch tool {
        case .select: return 0
        case .arrow, .line, .freehand, .highlight: return 1
        case .rect, .ellipse: return 2
        case .text, .sticker, .counter: return 3
        case .pixelate, .redact, .spotlight: return 4
        case .crop, .expandCanvas: return 5
        case .image: return 6
        }
    }

    /// The width of the first pill showing `visible` tools, with the overflow
    /// button when `hasOverflow`. The watermark button, the recording and
    /// scrolling-capture buttons and the drag handle sit in the actions zone
    /// with cancel and confirm.
    static func pillWidth(visible: [ScreenshotSupport.Tool], hasOverflow: Bool) -> CGFloat {
        let separators = groupBoundaries(in: visible) + (hasOverflow ? 1 : 0) + 2
        let items = CGFloat(visible.count + separators + (hasOverflow ? 1 : 0) + 6)
        return pillPaddingH * 2
            + CGFloat(visible.count) * toolWidth
            + CGFloat(separators) * separatorWidth
            + (hasOverflow ? moreWidth : 0)
            + toolWidth * 3
            + actionSize * 2
            + gripWidth
            + (items - 1) * toolSpacing
    }

    static func groupBoundaries(in tools: [ScreenshotSupport.Tool]) -> Int {
        guard tools.count > 1 else { return 0 }
        return zip(tools, tools.dropFirst())
            .filter { toolGroup($0) != toolGroup($1) }
            .count
    }

    /// The tools the first pill shows within `maxWidth`; the rest go to its
    /// overflow menu. Never fewer than three, never more than `tools` holds.
    static func visibleTools(_ tools: [ScreenshotSupport.Tool],
                             maxWidth: CGFloat) -> [ScreenshotSupport.Tool] {
        if pillWidth(visible: tools, hasOverflow: false) <= maxWidth { return tools }
        var count = min(3, tools.count)
        // The last step is the one above: it drops the overflow button.
        while count < tools.count - 1,
              pillWidth(visible: Array(tools.prefix(count + 1)), hasOverflow: true) <= maxWidth {
            count += 1
        }
        return Array(tools.prefix(count))
    }
}

/// Named coordinate space of the in-place editor's root view: the window's
/// content, origin top-left. The self-test reads the strip's real frames in it.
enum InlineCoordinateSpace: Hashable {
    case root
}

extension View {
    /// The surface of an in-place pill or chip: solid white, a hairline and a
    /// soft shadow, so it reads as one object on any desktop.
    func inlinePillSurface(radius: CGFloat, shadow: Bool = true) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(InlineToolbarStyle.surface))
            .overlay(shape.strokeBorder(InlineToolbarStyle.hairline, lineWidth: 1))
            .modifier(InlinePillShadow(enabled: shadow))
    }
}

private struct InlinePillShadow: ViewModifier {
    var enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content
                .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
                .shadow(color: .black.opacity(0.05), radius: 1, y: 1)
        } else {
            content
        }
    }
}

/// A small pill of the second level. Whatever is inside sits on one white
/// surface; the whole chip washes gray under the pointer and takes the accent
/// wash while `active`. The fills stay opaque by stacking on the surface, as
/// the window behind the chip is transparent.
struct InlineChip<Label: View>: View {
    var active = false
    @ViewBuilder let label: () -> Label
    @State private var hovered = false

    var body: some View {
        let radius = InlineToolbarStyle.chipRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        label()
            .frame(height: InlineToolbarStyle.chipHeight)
            .padding(.horizontal, InlineToolbarStyle.chipPaddingH)
            .padding(.vertical, InlineToolbarStyle.chipPaddingV)
            .background {
                shape.fill(active ? InlineToolbarStyle.accentWell
                              : hovered ? InlineToolbarStyle.hoverWell : .clear)
                    .background(shape.fill(InlineToolbarStyle.surface))
            }
            .overlay(shape.strokeBorder(InlineToolbarStyle.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
            .onHover { inside in
                withAnimation(.easeOut(duration: 0.12)) { hovered = inside }
            }
    }
}

/// A left-aligned row that wraps: what does not fit in the proposed width
/// starts the next line, so nothing is ever cut off at the window's edge.
struct InlineChipFlow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    private func layout(maxWidth: CGFloat, sizes: [CGSize]) -> (positions: [CGPoint], size: CGSize) {
        var positions: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var width: CGFloat = 0
        for (index, size) in sizes.enumerated() {
            if index > 0, x + spacing + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            } else if index > 0 {
                x += spacing
            }
            positions.append(CGPoint(x: x, y: y))
            x += size.width
            rowHeight = max(rowHeight, size.height)
            width = max(width, x)
        }
        return (positions, CGSize(width: width, height: y + rowHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(maxWidth: proposal.width ?? .infinity,
               sizes: subviews.map { $0.sizeThatFits(.unspecified) }).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let positions = layout(maxWidth: bounds.width, sizes: sizes).positions
        for ((subview, position), size) in zip(zip(subviews, positions), sizes) {
            subview.place(at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y),
                          anchor: .topLeading, proposal: ProposedViewSize(size))
        }
    }
}

/// Hover tracking for the strip's buttons, which draw their own wells.
private struct InlineHoverable<Content: View>: View {
    @State private var hovered = false
    let content: (Bool) -> Content

    var body: some View {
        content(hovered)
            .onHover { inside in
                withAnimation(.easeOut(duration: 0.12)) { hovered = inside }
            }
    }
}

/// An icon button of the first pill: a gray wash under the pointer, the accent
/// wash while `active`, and red while hovering a destructive one.
struct InlineIconButtonStyle: ButtonStyle {
    var active = false
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        InlineHoverable { hovered in
            configuration.label
                .foregroundStyle(foreground(hovered: hovered))
                .background(
                    RoundedRectangle(cornerRadius: InlineToolbarStyle.wellRadius, style: .continuous)
                        .fill(fill(pressed: configuration.isPressed, hovered: hovered))
                )
                .contentShape(Rectangle())
        }
    }

    private func foreground(hovered: Bool) -> Color {
        if active { return InlineToolbarStyle.accent }
        if destructive, hovered { return InlineToolbarStyle.danger }
        return InlineToolbarStyle.ink
    }

    private func fill(pressed: Bool, hovered: Bool) -> Color {
        if active { return InlineToolbarStyle.accentWell }
        if pressed { return InlineToolbarStyle.pressedWell }
        if destructive, hovered { return InlineToolbarStyle.dangerWell }
        return hovered ? InlineToolbarStyle.hoverWell : .clear
    }
}

/// The confirm button's press feedback: a slight dip while held.
struct InlinePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
