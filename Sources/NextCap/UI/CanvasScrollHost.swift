// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// The editor canvas's viewport. SwiftUI's own ScrollView does not take the
/// wheel on this macOS (verified: a plain NSScrollView scrolls with the same
/// event while the SwiftUI one stays put), so the scroll machinery is AppKit's
/// and only the canvas inside is SwiftUI. Pinch zoom comes back out of the
/// scroll view itself, so the canvas keeps its gestures untouched.
struct CanvasScrollHost: NSViewRepresentable {
    let documentSize: CGSize
    let showsScrollers: Bool
    let content: AnyView
    let onMagnify: (NSEvent.Phase, CGFloat) -> Void
    let controller: CanvasScrollController

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = CanvasScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.hasVerticalScroller = showsScrollers
        scroll.hasHorizontalScroller = showsScrollers
        scroll.onMagnify = onMagnify
        let host = WheelForwardingHostingView(rootView: content)
        // The canvas is laid out at exactly the zoomed size; the hosting view
        // must not rewrite that frame.
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: documentSize)
        scroll.documentView = host
        context.coordinator.host = host
        controller.scrollView = scroll
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let host = context.coordinator.host else { return }
        host.rootView = content
        if host.frame.size != documentSize {
            host.frame = CGRect(origin: .zero, size: documentSize)
        }
        scroll.hasVerticalScroller = showsScrollers
        scroll.hasHorizontalScroller = showsScrollers
        (scroll as? CanvasScrollView)?.onMagnify = onMagnify
        controller.scrollView = scroll
    }

    final class Coordinator {
        var host: WheelForwardingHostingView<AnyView>?
    }

    private final class CanvasScrollView: NSScrollView {
        var onMagnify: ((NSEvent.Phase, CGFloat) -> Void)?

        override func magnify(with event: NSEvent) {
            onMagnify?(event.phase, event.magnification)
        }
    }
}

/// SwiftUI's hosting view can answer the wheel itself for its own gestures,
/// leaving the enclosing scroll view parked. Hand the event to the scroll
/// view, which is here the only thing that should move.
final class WheelForwardingHostingView<Content: View>: NSHostingView<Content> {
    override func scrollWheel(with event: NSEvent) {
        if let scroll = enclosingScrollView {
            scroll.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

/// The canvas viewport's scroll position, shared by the pan gestures and the
/// AppKit scroll view they move.
final class CanvasScrollController {
    weak var scrollView: NSScrollView?

    /// Where a viewport inside a document lands after `delta`, clamped so it
    /// never leaves the document. Pure, so the pan bounds are testable.
    static func clampedOrigin(_ origin: CGPoint, movedBy delta: CGSize,
                              document: CGSize, viewport: CGSize) -> CGPoint {
        let x = min(max(origin.x + delta.width, 0), max(0, document.width - viewport.width))
        let y = min(max(origin.y + delta.height, 0), max(0, document.height - viewport.height))
        return CGPoint(x: x, y: y)
    }

    func scroll(by delta: CGSize) {
        guard let scrollView, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let origin = Self.clampedOrigin(clip.bounds.origin, movedBy: delta,
                                        document: document.frame.size,
                                        viewport: clip.bounds.size)
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
    }
}
