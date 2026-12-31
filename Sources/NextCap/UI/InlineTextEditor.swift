// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// The field a text annotation is written in: a plain NSTextView so lines
/// wrap at the capture's edge and the box grows downward, with Return still
/// meaning "done" and Shift-Return the line break.
struct InlineTextEditor: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var font: NSFont
    var textColor: NSColor
    var onCommit: () -> Void
    /// 输入法组字（marked text）不会走 textDidChange，这里把包含组字的实时
    /// 内容报给外面，让输入框宽度跟着候选字一起长。
    var onLiveTextChange: ((String) -> Void)?

    func makeNSView(context: Context) -> NSTextView {
        let view = CommittingTextView()
        view.delegate = context.coordinator
        view.placeholder = placeholder
        view.configure(font: font, textColor: textColor, onCommit: onCommit)
        view.onLiveTextChange = onLiveTextChange
        view.string = text
        // 不整段选中：选区底色会让输入框看起来多了一层背景。
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        context.coordinator.parent = self
        guard let view = view as? CommittingTextView else { return }
        view.placeholder = placeholder
        view.configure(font: font, textColor: textColor, onCommit: onCommit)
        view.onLiveTextChange = onLiveTextChange
        // Typing echoes back through the binding; only an outside change
        // (another commit stepping in) may replace the string. 组字期间
        // view.string 含临时拼音，不能用绑定值覆盖，否则输入法会被打断。
        if !view.hasMarkedText(), view.string != text { view.string = text }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    static func dismantleNSView(_ view: NSTextView, coordinator: Coordinator) {
        // Leaving a removed view as first responder would swallow keys into
        // nothing; hand the window back so shortcuts work again.
        if view.window?.firstResponder === view {
            view.window?.makeFirstResponder(nil)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: InlineTextEditor

        init(_ parent: InlineTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
            parent.onLiveTextChange?(view.string)
        }
    }
}

private final class CommittingTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onLiveTextChange: ((String) -> Void)?
    var placeholder = ""
    private var focusedOnce = false

    func configure(font: NSFont, textColor: NSColor, onCommit: @escaping () -> Void) {
        self.onCommit = onCommit
        self.font = font
        self.textColor = textColor
        typingAttributes = [.font: font, .foregroundColor: textColor]
        drawsBackground = false
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        isVerticallyResizable = true
        isHorizontallyResizable = false
        textContainer?.widthTracksTextView = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
    }

    override func setMarkedText(_ string: Any,
                                selectedRange: NSRange,
                                replacementRange: NSRange) {
        super.setMarkedText(string,
                            selectedRange: selectedRange,
                            replacementRange: replacementRange)
        onLiveTextChange?(self.string)
    }

    override func unmarkText() {
        super.unmarkText()
        onLiveTextChange?(self.string)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard !focusedOnce, let window else { return }
        focusedOnce = true
        DispatchQueue.main.async { window.makeFirstResponder(self) }
    }

    override func doCommand(by selector: Selector) {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                insertText("\n", replacementRange: selectedRange())
            } else {
                onCommit?()
            }
            return
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            onCommit?()
            return
        }
        super.doCommand(by: selector)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        (placeholder as NSString).draw(at: .zero, withAttributes: [
            .font: font ?? NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
    }
}
