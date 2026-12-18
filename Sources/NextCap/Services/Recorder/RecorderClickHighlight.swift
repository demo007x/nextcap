// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// 点击反馈：录制时在点击处扩散一圈光环。
//
// 它和录制胶囊不同——这层是给观众看的，必须留在录制画面里，所以不能进
// excludedWindowNumbers；并且要在录制流启动前就上屏，SCK 启动时才把本应用的
// 普通窗口列进保留名单，之后再创建的窗口不会被合成进画面。

import AppKit
import QuartzCore

/// 光圈颜色。
enum ClickHighlightColor: String, CaseIterable, Identifiable {
    case white, blue, red, green, yellow

    var id: String { rawValue }

    var nsColor: NSColor {
        switch self {
        case .white: return .white
        case .blue: return NSColor(srgbRed: 0.30, green: 0.62, blue: 1.00, alpha: 1)
        case .red: return NSColor(srgbRed: 1.00, green: 0.36, blue: 0.33, alpha: 1)
        case .green: return NSColor(srgbRed: 0.30, green: 0.84, blue: 0.45, alpha: 1)
        case .yellow: return NSColor(srgbRed: 1.00, green: 0.82, blue: 0.25, alpha: 1)
        }
    }
}

/// 点击动画样式。
enum ClickHighlightStyle: String, CaseIterable, Identifiable {
    /// 双环由内向外扩散。
    case ring
    /// 实心圆点放大淡出。
    case pulse
    /// 十字星芒闪一下。
    case spark

    var id: String { rawValue }
}

final class RecorderClickHighlight {
    private var panel: NSPanel?
    private var view: ClickFlashView?
    private var monitor: Any?
    private var isActive: (() -> Bool)?

    func show(over region: RecorderSupport.Region, isActive: @escaping () -> Bool) {
        hide()
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: DefaultsKey.recorderClickHighlightEnabled) else { return }
        let color = ClickHighlightColor(rawValue: defaults.string(
            forKey: DefaultsKey.recorderClickHighlightColor) ?? "") ?? .white
        let style = ClickHighlightStyle(rawValue: defaults.string(
            forKey: DefaultsKey.recorderClickHighlightStyle) ?? "") ?? .ring
        self.isActive = isActive
        let size = region.anchorRect.size
        let view = ClickFlashView(frame: CGRect(origin: .zero, size: size))
        view.color = color.nsColor
        view.style = style
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered,
                            defer: false)
        panel.contentView = view
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = ScreenshotSupport.captureControlsLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.setFrame(region.anchorRect, display: false)
        panel.orderFrontRegardless()
        self.panel = panel
        self.view = view
        monitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            self?.flashAtPointer()
        }
    }

    func hide() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel?.orderOut(nil)
        panel = nil
        view = nil
        isActive = nil
    }

    private func flashAtPointer() {
        guard isActive?() == true, let panel, let view else { return }
        let inWindow = panel.convertPoint(fromScreen: NSEvent.mouseLocation)
        // 视图是 flipped 的：窗口坐标（左下原点）必须再转一次，否则光环上下颠倒。
        let point = view.convert(inWindow, from: nil)
        guard view.bounds.contains(point) else { return }
        view.flash(at: point)
    }
}

private final class ClickFlashView: NSView {
    var color: NSColor = .white
    var style: ClickHighlightStyle = .ring

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // 视图是 flipped 的；把图层几何也翻过来，子图层的 position 才和视图坐标一致。
        layer?.isGeometryFlipped = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func flash(at point: CGPoint) {
        switch style {
        case .ring: flashRing(at: point)
        case .pulse: flashPulse(at: point)
        case .spark: flashSpark(at: point)
        }
    }

    /// 双环：黑色打底 + 选中的颜色，浅色背景上也看得见。
    private func flashRing(at point: CGPoint) {
        addRing(at: point, radius: 14, color: .black.withAlphaComponent(0.55),
                width: 5.5, growth: 2.3, duration: 0.55)
        addRing(at: point, radius: 14, color: color, width: 3, growth: 2.3, duration: 0.55)
        addDisc(at: point, radius: 5, color: color, growth: 1.6, duration: 0.4)
    }

    /// 脉冲：实心圆点放大淡出。
    private func flashPulse(at point: CGPoint) {
        addDisc(at: point, radius: 17, color: .black.withAlphaComponent(0.45),
                growth: 2.0, duration: 0.45)
        addDisc(at: point, radius: 14, color: color, growth: 2.0, duration: 0.45)
    }

    /// 闪光：中心亮核 + 十字星芒向四周扩开。
    private func flashSpark(at point: CGPoint) {
        addDisc(at: point, radius: 7, color: .black.withAlphaComponent(0.5),
                growth: 1.5, duration: 0.5)
        addDisc(at: point, radius: 6, color: color, growth: 1.5, duration: 0.5)
        addCross(at: point, length: 26, color: .black.withAlphaComponent(0.5),
                 width: 6, growth: 1.9, duration: 0.5)
        addCross(at: point, length: 26, color: color, width: 3.5, growth: 1.9, duration: 0.5)
    }

    private func addRing(at point: CGPoint, radius: CGFloat, color: NSColor,
                         width: CGFloat, growth: CGFloat, duration: CFTimeInterval) {
        let shape = CAShapeLayer()
        shape.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        shape.position = point
        shape.path = CGPath(ellipseIn: CGRect(x: 0, y: 0,
                                              width: radius * 2, height: radius * 2),
                            transform: nil)
        shape.fillColor = nil
        shape.strokeColor = color.cgColor
        shape.lineWidth = width
        animate(shape, from: 0.6, to: growth, duration: duration)
    }

    private func addDisc(at point: CGPoint, radius: CGFloat, color: NSColor,
                         growth: CGFloat, duration: CFTimeInterval) {
        let shape = CAShapeLayer()
        shape.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        shape.position = point
        shape.path = CGPath(ellipseIn: CGRect(x: 0, y: 0,
                                              width: radius * 2, height: radius * 2),
                            transform: nil)
        shape.fillColor = color.cgColor
        animate(shape, from: 0.7, to: growth, duration: duration)
    }

    private func addCross(at point: CGPoint, length: CGFloat, color: NSColor,
                          width: CGFloat, growth: CGFloat, duration: CFTimeInterval) {
        let shape = CAShapeLayer()
        shape.bounds = CGRect(x: 0, y: 0, width: length * 2, height: length * 2)
        shape.position = point
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: length))
        path.addLine(to: CGPoint(x: length * 2, y: length))
        path.move(to: CGPoint(x: length, y: 0))
        path.addLine(to: CGPoint(x: length, y: length * 2))
        shape.path = path
        shape.fillColor = nil
        shape.strokeColor = color.cgColor
        shape.lineWidth = width
        shape.lineCap = .round
        animate(shape, from: 0.7, to: growth, duration: duration)
    }

    private func animate(_ shape: CAShapeLayer, from: CGFloat, to: CGFloat,
                         duration: CFTimeInterval) {
        shape.opacity = 1
        layer?.addSublayer(shape)
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = from
        grow.toValue = to
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.isRemovedOnCompletion = false
        group.fillMode = .forwards
        shape.add(group, forKey: "flash")
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.05) {
            shape.removeFromSuperlayer()
        }
    }
}
