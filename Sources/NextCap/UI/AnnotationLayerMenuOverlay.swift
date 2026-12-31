// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// 画布右键菜单：右键点中的标注先成为选中项，再弹出层级菜单
/// （置于顶层 / 上移一层 / 下移一层 / 置于底层）。
/// 只在右键时接管命中，左键、拖拽、悬停与滚轮照常落到画布手势上。
struct AnnotationLayerMenuOverlay: NSViewRepresentable {
    let model: ScreenshotEditorModel
    let zoom: CGFloat
    let pad: CGFloat

    func makeNSView(context: Context) -> AnnotationLayerMenuView {
        let view = AnnotationLayerMenuView()
        view.model = model
        view.zoom = zoom
        view.pad = pad
        return view
    }

    func updateNSView(_ view: AnnotationLayerMenuView, context: Context) {
        view.model = model
        view.zoom = zoom
        view.pad = pad
    }
}

final class AnnotationLayerMenuView: NSView {
    weak var model: ScreenshotEditorModel?
    var zoom: CGFloat = 1
    var pad: CGFloat = 0
    private var menuTargetID: UUID?

    override var isFlipped: Bool { true }

    /// 只接右键：左键、悬停、滚轮返回 nil，交给底下的 SwiftUI 画布。
    override func hitTest(_ point: NSPoint) -> NSView? {
        let type = NSApp.currentEvent?.type
        guard type == .rightMouseDown || type == .rightMouseDragged else { return nil }
        return bounds.contains(point) ? self : nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let model,
              model.tool != .crop, model.tool != .expandCanvas
        else { return nil }
        let local = convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: local.x / zoom - pad, y: local.y / zoom - pad)
        guard let hitID = model.hitTest(point, includeShapeInteriors: true) else { return nil }
        let others = model.annotations.contains { $0.id != hitID && $0.id != model.draftID }
        // 只有一个标注时没有层级可调，不弹空菜单。
        guard others else { return nil }

        if let editingID = model.editingTextID {
            model.commitText(editingID)
        }
        model.selectedID = hitID
        model.tool = .select
        menuTargetID = hitID

        let strings = FeatureStrings.screenshot(L10n.shared.language)
        let menu = NSMenu()
        let entries: [(title: String, tag: Int, move: ScreenshotSupport.LayerMove)] = [
            (strings.bringToFront, 0, .front),
            (strings.bringForward, 1, .forward),
            (strings.sendBackward, 2, .backward),
            (strings.sendToBack, 3, .back),
        ]
        for entry in entries {
            let item = NSMenuItem(title: entry.title,
                                  action: #selector(moveSelected(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.tag = entry.tag
            item.isEnabled = ScreenshotSupport.canReorder(model.annotations,
                                                          moving: hitID,
                                                          entry.move)
            menu.addItem(item)
        }
        return menu
    }

    @objc private func moveSelected(_ sender: NSMenuItem) {
        guard let model, let target = menuTargetID, model.selectedID == target else { return }
        let move: ScreenshotSupport.LayerMove
        switch sender.tag {
        case 0: move = .front
        case 1: move = .forward
        case 2: move = .backward
        default: move = .back
        }
        model.moveSelected(move)
    }
}
