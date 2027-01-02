// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Standalone self-test: exercises the in-place editor headlessly — the
// strip's real layout, key handling, clipboard round-trip, undo/redo, export
// purity and the window rules — writing one [PASS]/[FAIL] line per check to
// selftest_results.log. Enabled with NEXTCAP_SELFTEST=1, which runs it in
// a home of its own (see DebugHooks); the process exits 0 when every check
// passed and 1 otherwise.

import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import SwiftUI

@MainActor
enum EditorSelfTest {
    private static var failures = 0
    nonisolated private static let logURL = URL(fileURLWithPath: "selftest_results.log")

    /// 结果直写文件：GUI 进程的 stdout 经 shell 重定向不可靠。
    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .medium
        formatter.dateStyle = .none
        return formatter
    }()

    private static func log(_ line: String) {
        print(line)
        fflush(stdout)
        let stamped = "\(stampFormatter.string(from: Date()))  \(line)\n"
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(stamped.utf8))
        } else {
            try? stamped.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }

    private static func check(_ name: String, _ condition: Bool) {
        log("\(condition ? "[PASS]" : "[FAIL]") \(name)")
        if !condition { failures += 1 }
    }

    /// A test that hangs must not leave whoever ran it waiting. Its own
    /// thread, with a plain file write: a stuck main thread runs nothing.
    private static func startWatchdog() {
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 120)
            let stamp = DateFormatter()
            stamp.timeStyle = .medium
            stamp.dateStyle = .none
            let line = "\(stamp.string(from: Date()))  [FAIL] 自测超时：120 秒内没有跑完\n"
            if let handle = try? FileHandle(forWritingTo: logURL) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
                try? handle.close()
            }
            exit(2)
        }
    }

    private static func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    static func run() {
        setbuf(stdout, nil)
        startWatchdog()
        // The tests copy to the clipboard; whatever the user had goes back.
        let clipboard = ClipboardBackup()
        // Ambient preferences must not shape the run: a real user's custom
        // tool order once leaked through cfprefsd and moved one group
        // hairline. Seed what the layout tests assume.
        UserDefaults.standard.set(ScreenshotSupport.Tool.defaultOrderStorage,
                                  forKey: DefaultsKey.screenshotToolOrder)
        UserDefaults.standard.set(true, forKey: DefaultsKey.screenshotToolShortcutsEnabled)
        try? "".write(to: logURL, atomically: true, encoding: .utf8)
        log("── NextCap self-test ──")
        log("二进制：\(SelfTestSupport.binaryStamp())")
        testFitMath()
        testCaptureEntry()
        testAppChromeSettings()
        testShortcutSettingsCoverage()
        testRepeatLastRegion()
        testRecentCaptureClicks()
        testLayerOrder()
        testStickerInsertion()
        testTextWrap()
        testInlineReframe()
        testAutomaticScrollTarget()
        testScrollForwarding()
        testRegionGuideBackdrop()
        testEyedropperColor()
        testRegionMoveMapping()
        testInlineResize()
        testResultCardPlacement()
        testInlineLayout()
        testInlineResizeSession()
        testTextSizeNudge()
        testInlineKeysAndExport()
        testWindowRules()
        testWindowHoverPunch()
        testWindowRecordCrop()
        testScreenshotShadowConfiguration()
        testClickHighlightOptions()
        testRecorderGIF()
        testRecorderPlayhead()
        clipboard.restore()
        log("── 结果: \(failures == 0 ? "全部通过" : "\(failures) 项失败") ──")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: - Fix

    /// 捕捉菜单是全局偏好：开启时菜单项、快捷键和按钮都先显示模式选择，
    /// 关闭时所有入口都直接进入各自工具，与入口类型无关。
    private static func testCaptureEntry() {
        let suiteName = "NextCapSelfTest.captureEntry"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            check("E0 自测偏好域可用", false)
            return
        }
        defaults.removePersistentDomain(forName: suiteName)
        for tool in ScreenCaptureTool.allCases {
            check("E1 \(tool) 默认显示捕捉菜单", tool.showsCaptureMenu(defaults: defaults))
        }
        defaults.set(false, forKey: ScreenCaptureTool.screenshot.showCaptureMenuKey)
        check("E2 关闭偏好后直接进入对应工具",
              !ScreenCaptureTool.screenshot.showsCaptureMenu(defaults: defaults))
        ScreenCaptureTool.setShowsCaptureMenu(false, defaults: defaults)
        check("E4 一个开关关闭后所有工具都不再显示捕捉菜单",
              ScreenCaptureTool.allCases.allSatisfy {
                  !$0.showsCaptureMenu(defaults: defaults)
              })
        ScreenCaptureTool.setShowsCaptureMenu(true, defaults: defaults)
        check("E5 重新打开后所有工具恢复捕捉菜单",
              ScreenCaptureTool.allCases.allSatisfy {
                  $0.showsCaptureMenu(defaults: defaults)
              })

        let menulessShot = ScreenCaptureSelectionOptions(
            availableTools: [.screenshot, .scrolling],
            selectedTool: .screenshot,
            showsCaptureMenu: false)
        check("Q3 立即截图不显示引导 HUD", menulessShot.omitsCaptureGuide)
        let chooserShot = ScreenCaptureSelectionOptions(
            availableTools: [.screenshot, .scrolling],
            selectedTool: .screenshot,
            showsCaptureMenu: true)
        check("Q3b 快捷键选择条仍显示引导", !chooserShot.omitsCaptureGuide)
        let menulessScroll = ScreenCaptureSelectionOptions(
            availableTools: [.scrolling],
            selectedTool: .scrolling,
            showsCaptureMenu: false)
        check("Q3c 滚动截图保留引导", !menulessScroll.omitsCaptureGuide)

        defaults.removePersistentDomain(forName: suiteName)
    }

    /// 外观与语言是应用级偏好：默认外观必须是“跟随系统”，语言标记不能
    /// 被当成某个具体语言代码；登录项依赖系统状态，无法在自测里注册。
    private static func testAppChromeSettings() {
        check("A1 外观默认跟随系统",
              Defaults.registeredDefaults[DefaultsKey.appearance] as? String
                  == AppAppearance.system.rawValue)
        check("A2 浅色外观可解析",
              AppAppearance(rawValue: "light")?.nsAppearance?.name == .aqua)
        check("A3 深色外观可解析",
              AppAppearance(rawValue: "dark")?.nsAppearance?.name == .darkAqua)
        check("A4 系统外观不覆盖 App", AppAppearance.system.nsAppearance == nil)
        check("A5 语言跟随系统标记不是语言代码",
              AppLanguage(rawValue: L10n.systemLanguageTag) == nil)
        let strings = FeatureStrings.screenshot(.zhHans)
        check("A6 外观与语言文案已本地化",
              !strings.appearanceLabel.isEmpty && !strings.languageSystem.isEmpty)
    }

    /// 快捷键设置里的行必须与菜单动作一一对应：漏一行，那个动作就没有
    /// 可配置的全局快捷键。默认组合互不重复，否则启用两行就会互相抢。
    private static func testShortcutSettingsCoverage() {
        let menuRoles: [GlobalShortcutRole] = [
            .screenshot, .screenshotRepeatRegion, .screenshotScrolling,
            .screenRecorder, .recentCaptures, .screenshotFullScreen,
            .screenshotLastCapture, .screenshotClipboard, .screenshotLocalImage,
        ]
        for role in menuRoles {
            check("S1 \(role.storageKey) 在可用快捷键清单内",
                  GlobalShortcutRole.availableRoles().contains(role))
            check("S2 \(role.storageKey) 已注册默认组合",
                  UserDefaults.standard.object(forKey: role.storageKey) != nil)
            for key in role.requiredEnableKeys {
                check("S2b \(key) 已注册启用默认值",
                      UserDefaults.standard.object(forKey: key) != nil)
            }
        }
        check("S2c 菜单里的九个动作默认开启，菜单能显示组合键",
              menuRoles.allSatisfy { role in
                  role.requiredEnableKeys.allSatisfy { UserDefaults.standard.bool(forKey: $0) }
                      && role.defaultShortcut.menuKeyEquivalent != nil
              })
        check("UP1 版本比较按数字段而不是字符串",
              UpdateService.isNewer("0.1.10", than: "0.1.9")
                  && !UpdateService.isNewer("0.1.0", than: "0.1.0")
                  && UpdateService.isNewer("0.2", than: "0.1.9")
                  && !UpdateService.isNewer("0.1", than: "0.1.0"))
        check("UP2 发布 tag 去掉 v 前缀",
              UpdateService.normalized("v0.1.2") == "0.1.2"
                  && UpdateService.normalized("0.1.2") == "0.1.2")
        let defaultsInUse = menuRoles.map(\.defaultShortcut)
        check("S3 快捷键行的默认组合互不重复",
              Set(defaultsInUse).count == defaultsInUse.count)
        check("S4 重复选区快捷键参与冲突检测",
              GlobalShortcutRole.conflict(for: .screenshotRepeatRegionDefault,
                                          excluding: .screenshot,
                                          isOn: { _ in true },
                                          isAvailable: { _ in true })
                  == .screenshotRepeatRegion)
        check("S5 重复选区行标题与菜单一致",
              GlobalShortcutRole.screenshotRepeatRegion.title(L10n.shared.s)
                  == FeatureStrings.screenshot(L10n.shared.language).repeatLastRegion)
        check("S6 菜单项能显示立即截取的组合键",
              GlobalShortcut.screenshotDefault.menuKeyEquivalent == KeyEquivalent("4")
                  && GlobalShortcut.screenshotDefault.menuEventModifiers
                      == [.control, .option, .command])
        check("S6b 菜单项能显示重复选区的组合键",
              GlobalShortcut.screenshotRepeatRegionDefault.menuKeyEquivalent == KeyEquivalent("r"))
        check("S6c 无字符映射的按键不产生错误菜单提示",
              GlobalShortcut(keyCode: 0xFFFF, modifiers: [.control])
                  .menuKeyEquivalent == nil)
        let f1 = GlobalShortcut(keyCode: Int64(kVK_F1), modifiers: [])
        let f12 = GlobalShortcut(keyCode: Int64(kVK_F12), modifiers: [.control])
        check("S6d 菜单项能显示功能键 F1–F20 组合",
              f1.menuKeyEquivalent == KeyEquivalent(Character(UnicodeScalar(0xF704)!))
                  && f1.menuEventModifiers == []
                  && f12.menuKeyEquivalent == KeyEquivalent(Character(UnicodeScalar(0xF70F)!))
                  && f12.menuEventModifiers == [.control])
        check("S7 菜单项能显示整屏/最新/剪贴板的组合键",
              GlobalShortcut.screenshotFullScreenDefault.menuKeyEquivalent == KeyEquivalent("3")
                  && GlobalShortcut.screenshotLastCaptureDefault.menuKeyEquivalent == KeyEquivalent("e")
                  && GlobalShortcut.screenshotClipboardDefault.menuKeyEquivalent == KeyEquivalent("p"))
        check("S7b 菜单项能显示编辑本地图片的组合键",
              GlobalShortcut.screenshotLocalImageDefault.menuKeyEquivalent == KeyEquivalent("o")
                  && GlobalShortcut.screenshotLocalImageDefault.menuEventModifiers
                      == [.control, .option, .command])
        check("S7c 编辑本地图片行标题与菜单一致",
              GlobalShortcutRole.screenshotLocalImage.title(L10n.shared.s)
                  == FeatureStrings.screenshot(L10n.shared.language).editLocalImage)
        check("S9 编辑本地图片只收常见且原生可解的格式",
              ScreenshotImageImport.localImageContentTypes
                  == [.png, .jpeg, .heic, .tiff, .gif, .bmp, .webP])
        check("S8 录制导出可选 GIF 或 MP4",
              RecorderOutput.gif.fileNameExtension == "gif"
                  && RecorderOutput.gif.contentType == .gif
                  && RecorderOutput.video.fileNameExtension == "mp4"
                  && RecorderOutput.video.contentType == .mpeg4Movie
                  && RecorderEditorModel.defaultOutput == .gif)
    }

    /// 字号加减是细调（±1 pt），菜单负责跳到预设档位；两者共用同一组
    /// 上下限，否则按钮会把字号带出预设范围。
    private static func testTextSizeNudge() {
        check("TS1 加号每次加 1",
              ScreenshotSupport.nudgedTextSize(from: 19, up: true) == 20)
        check("TS2 减号每次减 1",
              ScreenshotSupport.nudgedTextSize(from: 19, up: false) == 18)
        check("TS3 到达上下限后按钮停用",
              ScreenshotSupport.nudgedTextSize(from: 10, up: false) == nil
                  && ScreenshotSupport.nudgedTextSize(from: 96, up: true) == nil)
        check("TS4 预设档位保持不变",
              ScreenshotSupport.textSizes.contains(19)
                  && ScreenshotSupport.sanitizedTextSize(0) == ScreenshotSupport.defaultTextSize
                  && ScreenshotSupport.sanitizedTextSize(999) == 96)
    }

    /// 菜单「重复上次选区」一步出图沿用存下的视图矩形：经像素裁切再回到
    /// Cocoa 锚点后必须还是同一块区域，否则每按一次都会漂一点。
    private static func testRepeatLastRegion() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let scale: CGFloat = 2
        let storedViewRect = CGRect(x: 120, y: 80, width: 640, height: 400)
        let pixel = ScreenshotSupport.imagePixelRect(
            fromView: storedViewRect,
            viewSize: screen.size,
            imageSize: CGSize(width: screen.width * scale, height: screen.height * scale))
        let backInView = CGRect(x: pixel.minX / scale, y: pixel.minY / scale,
                                width: pixel.width / scale, height: pixel.height / scale)
        let anchor = ScreenshotSupport.cocoaRect(fromFlippedView: backInView,
                                                 screenFrame: screen)
        check("Q1 重复选区回到同一区域",
              anchor == CGRect(x: 120, y: 420, width: 640, height: 400))
    }

    /// 叠放顺序只由 annotations 数组顺序决定：后创建的标注压在上层，文字
    /// 与色块一视同仁，没有按工具类型强制置底的规则；手动上移一层就交换相邻两项。
    private static func testLayerOrder() {
        let screenshot = DebugHooks.demoCapture(region: CGRect(x: 0, y: 0, width: 300, height: 200)).image
        let model = ScreenshotEditorModel(image: screenshot, scale: 2)

        model.tool = .redact
        model.beginDrag(at: CGPoint(x: 80, y: 80))
        model.continueDrag(to: CGPoint(x: 240, y: 180))
        model.endDrag(at: CGPoint(x: 240, y: 180), isTap: false)
        guard let block = model.annotations.first, block.tool == .redact else {
            check("Z1 先画出色块", false)
            return
        }

        // 在色块正中写字：命中测试把色块内部留给新标注，文字应追加到最上层。
        model.tool = .text
        model.beginDrag(at: CGPoint(x: 160, y: 130))
        model.endDrag(at: CGPoint(x: 160, y: 130), isTap: true)
        check("Z1 色块上新建的文字在色块上层",
              model.annotations.count == 2 && model.annotations.last?.tool == .text)
        guard let text = model.annotations.last, text.tool == .text else { return }

        // 再画一个色块盖住文字：后创建的在最上层。
        model.tool = .redact
        model.beginDrag(at: CGPoint(x: 140, y: 110))
        model.continueDrag(to: CGPoint(x: 260, y: 190))
        model.endDrag(at: CGPoint(x: 260, y: 190), isTap: false)
        check("Z2 后创建的色块压在文字上面",
              model.annotations.last?.tool == .redact)
        check("Z3 在最底层的文字可以上移一层",
              ScreenshotSupport.canReorder(model.annotations, moving: text.id, .forward))
        model.selectedID = text.id
        model.moveSelected(.forward)
        check("Z3 上移一层后文字交换到上一层",
              model.annotations.map(\.id).last == text.id)
        check("Z4 到顶后不再上移",
              !ScreenshotSupport.canReorder(model.annotations, moving: text.id, .forward))
        check("Z5 已在顶层时不能再置顶",
              !ScreenshotSupport.canReorder(model.annotations, moving: text.id, .front))
        model.selectedID = text.id
        model.moveSelected(.back)
        check("Z6 置于底层把文字排到最前",
              model.annotations.first?.id == text.id && model.selectedID == text.id)
        check("Z7 置底后可以一键置于顶层",
              ScreenshotSupport.canReorder(model.annotations, moving: text.id, .front))
        model.moveSelected(.front)
        check("Z7 置于顶层把文字放回最上层",
              model.annotations.last?.id == text.id)
    }

    /// 贴纸菜单点一下就直接新增：落点在视口中心，连点按阶梯避开已有贴纸并夹在
    /// 画面内；即使正选中一个贴纸，再点别的贴纸也是新增而不是替换。
    private static func testStickerInsertion() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        let side: CGFloat = 60
        let center = ScreenshotSupport.stickerInsertionCenter(
            preferred: CGPoint(x: 200, y: 150), side: side, scale: 2,
            within: bounds, avoiding: [])
        check("ST1 没有贴纸时落在视口中心", center == CGPoint(x: 200, y: 150))
        let existingRect = ScreenshotSupport.stickerRect(centeredAt: center,
                                                          side: side, within: bounds)
        let second = ScreenshotSupport.stickerInsertionCenter(
            preferred: center, side: side, scale: 2,
            within: bounds, avoiding: [existingRect])
        let secondRect = ScreenshotSupport.stickerRect(centeredAt: second,
                                                        side: side, within: bounds)
        let hit = secondRect.intersection(existingRect)
        check("ST2 连点第二个贴纸按阶梯避开已有贴纸",
              second == CGPoint(x: 276, y: 226)
                  && (hit.isNull || hit.width * hit.height <= 0))
        let edge = ScreenshotSupport.stickerInsertionCenter(
            preferred: CGPoint(x: 390, y: 290), side: side, scale: 2,
            within: bounds, avoiding: [])
        check("ST3 贴纸落点夹在画面内", edge == CGPoint(x: 370, y: 270))

        let screenshot = DebugHooks.demoCapture(region: CGRect(x: 0, y: 0, width: 300, height: 200)).image
        let model = ScreenshotEditorModel(image: screenshot, scale: 2)
        model.tool = .sticker
        let firstID = model.insertSticker(.heart, atVisibleCenter: CGPoint(x: 300, y: 200))
        check("ST4 菜单插入一个贴纸并立即选中",
              model.annotations.count == 1
                  && model.annotations.first?.tool == .sticker
                  && model.annotations.first?.text == ScreenshotSupport.StickerID.heart.rawValue
                  && model.selectedID == firstID
                  && model.sticker == .heart
                  && model.canUndo)
        let secondID = model.insertSticker(.fire, atVisibleCenter: CGPoint(x: 300, y: 200))
        check("ST5 选中贴纸时再点别的贴纸仍是新增而不是替换",
              model.annotations.count == 2
                  && model.annotations.first?.text == ScreenshotSupport.StickerID.heart.rawValue
                  && model.annotations.last?.text == ScreenshotSupport.StickerID.fire.rawValue
                  && model.selectedID == secondID)
        if let first = model.annotations.first, let secondMark = model.annotations.last {
            check("ST6 连续插入的贴纸互不重叠",
                  !first.rect.intersects(secondMark.rect))
        }
        model.beginDrag(at: CGPoint(x: 100, y: 100))
        model.endDrag(at: CGPoint(x: 100, y: 100), isTap: true)
        if let placed = model.annotations.last {
            check("ST7 贴纸工具点画布仍按点击位置放置",
                  model.annotations.count == 3
                      && placed.tool == .sticker
                      && abs(placed.rect.midX - 100) < 0.5
                      && abs(placed.rect.midY - 100) < 0.5)
        } else {
            check("ST7 贴纸工具点画布仍按点击位置放置", false)
        }
    }

    /// 文字折行宽度只由当前位置到截图右边缘的距离决定：编辑态、画布渲染与
    /// 导出共用同一公式；把文字拖到右侧后必须重新折行，否则提交后会溢出右缘。
    private static func testTextWrap() {
        let screenshot = DebugHooks.demoCapture(region: CGRect(x: 0, y: 0, width: 300, height: 200)).image
        let model = ScreenshotEditorModel(image: screenshot, scale: 2)
        model.tool = .text
        model.beginDrag(at: CGPoint(x: 40, y: 40))
        model.endDrag(at: CGPoint(x: 40, y: 40), isTap: true)
        guard let id = model.annotations.first?.id else {
            check("T1 新建文字标注", false)
            return
        }
        let text = "这是一段足够长需要折行的文字内容用于验证拖到右侧后重新折行"
        model.editingText = text
        model.commitText(id)
        guard let before = model.annotations.first(where: { $0.id == id }) else {
            check("T1 提交文字标注", false)
            return
        }
        check("T1 文字折行宽度按标注到截图右边缘的距离算",
              ScreenshotSupport.textWrapWidth(originX: before.rect.minX,
                                              imageWidth: model.imageSize.width,
                                              scale: model.scale)
                  == max(1, model.imageSize.width - before.rect.minX - 12))
        model.selectedID = id
        model.tool = .select
        let grab = CGPoint(x: before.rect.midX, y: before.rect.midY)
        model.beginDrag(at: grab)
        let target = CGPoint(x: grab.x + 360, y: grab.y)
        model.continueDrag(to: target)
        model.endDrag(at: target, isTap: false)
        guard let after = model.annotations.first(where: { $0.id == id }) else {
            check("T2 拖动文字标注", false)
            return
        }
        let expectedWrap = ScreenshotSupport.textWrapWidth(originX: after.rect.minX,
                                                           imageWidth: model.imageSize.width,
                                                           scale: model.scale)
        let expected = ScreenshotRenderer.textBounds(text,
                                                     at: after.rect.origin,
                                                     textSize: after.textSize,
                                                     scale: model.scale,
                                                     wrapWidth: expectedWrap)
        check("T2 拖到右侧后按新位置重新折行，不再溢出右缘",
              after.rect.minX > before.rect.minX
                  && after.rect == expected
                  && after.rect.maxX <= model.imageSize.width)
        check("T3 折行宽度收窄后行数增加", after.rect.height > before.rect.height)
    }

    /// 网格上的双击直接进编辑器，但单击开预览不能为此付等待代价：单击立刻
    /// 开预览，只有紧跟着打开预览的那一下（系统的 clickCount 与双击间隔）
    /// 才算双击。这两条一起决定"点开大图"和"双击编辑"能不能同时成立。
    private static func testRecentCaptureClicks() {
        let now = Date()
        let justOpened = now.addingTimeInterval(-0.05)
        let longAgo = now.addingTimeInterval(-(NSEvent.doubleClickInterval + 1))
        check("CL1 单击只开预览，不升级成编辑",
              !RecentCaptureService.doubleClickContinuesPreview(
                clickCount: 1, openedAt: justOpened, now: now))
        check("CL2 刚打开预览时的第二下就是双击",
              RecentCaptureService.doubleClickContinuesPreview(
                clickCount: 2, openedAt: justOpened, now: now))
        check("CL3 过了双击间隔的第二下不再算双击",
              !RecentCaptureService.doubleClickContinuesPreview(
                clickCount: 2, openedAt: longAgo, now: now))
        check("CL4 预览没开过就没有可升级的双击",
              !RecentCaptureService.doubleClickContinuesPreview(
                clickCount: 2, openedAt: nil, now: now))
    }

    /// 拖动边框换了取景：画布换成新位置的裁切、画在框里的标注留下，按旧像素
    /// 算出的缓存与跨取景的撤销历史清掉；拖动期间画布不画像素（hidesPixels），
    /// 遮罩里的冻结画面透出来，屏幕上才看不见任何裁切。
    private static func testInlineReframe() {
        func image(width: Int, height: Int) -> CGImage? {
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.setFillColor(CGColor(gray: 0.5, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage()
        }
        guard let before = image(width: 200, height: 150),
              let after = image(width: 400, height: 300) else {
            check("N1 换景后画布换成新裁切", false)
            return
        }
        let model = ScreenshotEditorModel(image: before, scale: 2)
        model.annotations = [ScreenshotSupport.Annotation(tool: .rect,
                                                          rect: CGRect(x: 10, y: 10,
                                                                       width: 40, height: 30))]
        model.markExported()
        check("N0 没拖动时画布照常画像素", !model.hidesPixels)
        model.reframeInline(to: after)
        check("N1 换景后画布换成新裁切", model.imageSize == CGSize(width: 400, height: 300))
        check("N2 框里的标注跟着新取景留下", model.annotations.count == 1)
        check("N3 换景后重新算作未导出", model.isDirty)
        check("N4 换景后没有可撤销的旧取景", !model.canUndo && !model.canRedo)

        // 画布只在拖框/拖边期间留空：遮罩的冻结画面从洞里透出来。静止时（含待确认）
        // 必须画像素，否则整块透明会让点击漏到下面的遮罩面板，编辑全失效。
        check("N5 待确认但未拖动的就地画布照常画像素",
              !ScreenshotSupport.inlineCanvasStaysBlank(hasFrozenBackdrop: true, isInline: true,
                                                        movingFrame: false))
        check("N6 拖框时留空（框在动、画面不动）",
              ScreenshotSupport.inlineCanvasStaysBlank(hasFrozenBackdrop: true, isInline: true,
                                                       movingFrame: true))
        check("N7 松手后照常画像素",
              !ScreenshotSupport.inlineCanvasStaysBlank(hasFrozenBackdrop: true, isInline: true,
                                                        movingFrame: false))
        check("N8 没有冻结画面时照旧画像素",
              !ScreenshotSupport.inlineCanvasStaysBlank(hasFrozenBackdrop: false, isInline: true,
                                                        movingFrame: true))
        check("N9 整窗编辑器没有遮罩可透，照常画像素",
              !ScreenshotSupport.inlineCanvasStaysBlank(hasFrozenBackdrop: true, isInline: false,
                                                        movingFrame: true))
    }

    /// 从就地编辑器重跑滚动截图时，编辑器窗口正压在选区中心；命中自身
    /// 窗口必须越过它选中下层页面，否则自动滚动拿不到目标而整段失败。
    private static func testAutomaticScrollTarget() {
        let ownPID = Int32(ProcessInfo.processInfo.processIdentifier)
        func info(id: UInt32, pid: Int32, rect: CGRect) -> [String: Any] {
            [kCGWindowNumber as String: NSNumber(value: id),
             kCGWindowOwnerPID as String: NSNumber(value: pid),
             kCGWindowLayer as String: NSNumber(value: 0),
             kCGWindowAlpha as String: NSNumber(value: 1),
             kCGWindowBounds as String: ["X": rect.minX,
                                         "Y": rect.minY,
                                         "Width": rect.width,
                                         "Height": rect.height]]
        }
        let own = info(id: 1, pid: ownPID, rect: CGRect(x: 0, y: 0, width: 1000, height: 800))
        let target = info(id: 2, pid: 999, rect: CGRect(x: 100, y: 100, width: 600, height: 400))
        let point = CGPoint(x: 300, y: 300)
        check("SCT1 命中自身窗口时越过它找到下层页面",
              ScreenshotAutomaticScroller.targetWindowID(
                hit: 1, pickableIDs: [2], windows: [own, target],
                point: point, ownProcessID: ownPID) == 2)
        check("SCT2 命中的窗口可滚动时直接使用",
              ScreenshotAutomaticScroller.targetWindowID(
                hit: 2, pickableIDs: [2], windows: [own, target],
                point: point, ownProcessID: ownPID) == 2)
        check("SCT3 只有自身窗口时不误选",
              ScreenshotAutomaticScroller.targetWindowID(
                hit: 1, pickableIDs: [], windows: [own],
                point: point, ownProcessID: ownPID) == nil)
    }

    /// 就地编辑器把 NextCap 留在前台时，目标页面收不到真实滚轮；选区内的
    /// 滚轮要转投给目标进程，但目标已在前台或事件来自我们自己的合成滚动
    /// 时不能再转，否则会双倍滚动或自激。
    private static func testScrollForwarding() {
        check("SF1 选区内的真实滚轮在目标非前台时转投",
              ScrollingCaptureClickGuard.forwardsScroll(
                isSynthetic: false, inRegion: true,
                targetPID: 42, frontmostPID: 7))
        check("SF2 目标已在前台时不转投",
              !ScrollingCaptureClickGuard.forwardsScroll(
                isSynthetic: false, inRegion: true,
                targetPID: 42, frontmostPID: 42))
        check("SF3 选区外的滚轮不转投",
              !ScrollingCaptureClickGuard.forwardsScroll(
                isSynthetic: false, inRegion: false,
                targetPID: 42, frontmostPID: 7))
        check("SF4 合成滚轮不再转投",
              !ScrollingCaptureClickGuard.forwardsScroll(
                isSynthetic: true, inRegion: true,
                targetPID: 42, frontmostPID: 7))
        check("SF5 没有目标窗口时不转投",
              !ScrollingCaptureClickGuard.forwardsScroll(
                isSynthetic: false, inRegion: true,
                targetPID: nil, frontmostPID: 7))
    }

    /// A scrolling session from the inline editor carries the selection's
    /// frozen still. The guide must keep that still outside the opening while
    /// leaving the opening itself transparent to the live page.
    private static func testRegionGuideBackdrop() {
        let width = 200
        let height = 150
        let bounds = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        guard let backdropContext = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let output = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            check("RG1 Guide 洞口透明且洞外保留冻结底图", false)
            return
        }
        backdropContext.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        backdropContext.fill(bounds)
        guard let backdrop = backdropContext.makeImage() else {
            check("RG1 Guide 洞口透明且洞外保留冻结底图", false)
            return
        }
        let view = CaptureRegionGuide.RegionGuideView(
            frame: bounds,
            selection: CGRect(x: 50, y: 40, width: 100, height: 80),
            backdrop: backdrop)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: output, flipped: false)
        view.draw(bounds)
        NSGraphicsContext.restoreGraphicsState()
        guard let data = output.data else {
            check("RG1 Guide 洞口透明且洞外保留冻结底图", false)
            return
        }
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        func alpha(x: Int, y: Int) -> UInt8 {
            pixels[(y * width + x) * 4 + 3]
        }
        check("RG1 Guide 洞口透明且洞外保留冻结底图",
              alpha(x: 100, y: 80) == 0 && alpha(x: 5, y: 5) == 255)
    }

    /// A frame that slid over the frozen screen keeps its size in pixels when
    /// a scrolling or recording session re-runs it, and the mapping scales
    /// with the display rather than using points.
    private static func testRegionMoveMapping() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let imageSize = CGSize(width: 2000, height: 1600)
        let old = CGRect(x: 100, y: 100, width: 200, height: 150)
        let new = CGRect(x: 140, y: 130, width: 200, height: 150)
        func pixelRect(_ rect: CGRect) -> CGRect {
            ScreenshotSupport.imagePixelRect(
                fromView: ScreenshotSupport.flippedViewRect(fromCocoa: rect, screenFrame: screen),
                viewSize: screen.size,
                imageSize: imageSize)
        }
        let oldPixels = pixelRect(old)
        let newPixels = pixelRect(new)
        check("Q5a 移动后的选区按 2x 缩放映射到像素",
              oldPixels.minX - newPixels.minX == -80
              && oldPixels.minY - newPixels.minY == 60)
        check("Q5b 移动前后像素尺寸不变",
              newPixels.width == oldPixels.width && newPixels.height == oldPixels.height)
    }

    /// 就地选框拖边二次调整：边/角命中、伸缩夹紧与最小尺寸、像素对齐、标注随
    /// 裁切原点平移。
    private static func testInlineResize() {
        func image(width: Int, height: Int) -> CGImage? {
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.setFillColor(CGColor(gray: 0.5, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage()
        }
        let region = CGRect(x: 100, y: 100, width: 200, height: 150)
        let rim = ScreenshotSupport.inlineRimWidth
        func edges(_ x: CGFloat, _ y: CGFloat) -> ScreenshotSupport.InlineResizeEdges {
            ScreenshotSupport.inlineResizeEdges(at: CGPoint(x: x, y: y),
                                                region: region, rimWidth: rim)
        }
        check("Q6a 四条边各自命中对应方向",
              edges(103, 175) == [.left] && edges(297, 175) == [.right]
                  && edges(200, 104) == [.bottom] && edges(200, 246) == [.top])
        check("Q6b 四角命中相邻两条边",
              edges(103, 246) == [.left, .top] && edges(297, 104) == [.right, .bottom]
                  && edges(297, 246) == [.right, .top] && edges(103, 104) == [.left, .bottom])
        check("Q6c 画布中心与框外不命中",
              edges(200, 175).isEmpty && edges(80, 175).isEmpty && edges(200, 270).isEmpty)
        check("Q6d 抓取带向框外也有效",
              edges(95, 175) == [.left] && edges(305, 175) == [.right])

        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let minimum = ScreenshotSupport.inlineResizeMinimumSize
        check("Q7a 拖左边只改左边",
              ScreenshotSupport.resizedInlineRegion(
                from: region, translation: CGSize(width: -30, height: 0), edges: [.left],
                within: screen, minimumSize: minimum)
                  == CGRect(x: 70, y: 100, width: 230, height: 150))
        check("Q7b 拖角同时改两条边",
              ScreenshotSupport.resizedInlineRegion(
                from: region, translation: CGSize(width: 40, height: 20), edges: [.right, .top],
                within: screen, minimumSize: minimum)
                  == CGRect(x: 100, y: 100, width: 240, height: 170))
        check("Q7c 收缩不小于最小尺寸",
              ScreenshotSupport.resizedInlineRegion(
                from: region, translation: CGSize(width: -500, height: -300), edges: [.right, .top],
                within: screen, minimumSize: minimum)
                  == CGRect(x: 100, y: 100, width: minimum.width, height: minimum.height))
        check("Q7d 扩展夹在屏幕内",
              ScreenshotSupport.resizedInlineRegion(
                from: region, translation: CGSize(width: 2000, height: -2000),
                edges: [.right, .bottom], within: screen, minimumSize: minimum)
                  == CGRect(x: 100, y: 0, width: 900, height: 250))
        let tiny = CGRect(x: 10, y: 10, width: 12, height: 12)
        check("Q7e 原选区小于最小尺寸时不反向",
              ScreenshotSupport.resizedInlineRegion(
                from: tiny, translation: CGSize(width: -50, height: -50),
                edges: [.right, .top], within: screen, minimumSize: minimum) == tiny)

        let snapped = ScreenshotSupport.snappedToPixels(
            CGRect(x: 10.2, y: 20.1, width: 100.2, height: 50.2),
            screenFrame: screen, scale: 2)
        check("Q8a 选框边缘对齐物理像素",
              snapped.minX == 10 && snapped.minY == 20
                  && snapped.maxX == 110.5 && snapped.maxY == 70.5)
        let pixels = ScreenshotSupport.snappedImagePixelRect(
            fromCocoa: region, container: screen,
            imageSize: CGSize(width: 2000, height: 1600))
        check("Q8b 选框映射到整数像素框（按最近像素取整）",
              pixels == CGRect(x: 200, y: 1100, width: 400, height: 300))

        let arrow = ScreenshotSupport.Annotation(
            tool: .arrow,
            rect: CGRect(x: 20, y: 30, width: 40, height: 20),
            points: [CGPoint(x: 20, y: 30), CGPoint(x: 60, y: 50)])
        let shifted = ScreenshotSupport.shifting([arrow], by: CGPoint(x: 12, y: -8))
        check("Q9 改框时标注按裁切原点平移",
              shifted.first?.rect == CGRect(x: 32, y: 22, width: 40, height: 20)
                  && shifted.first?.points == [CGPoint(x: 32, y: 22), CGPoint(x: 72, y: 42)])

        guard let before = image(width: 200, height: 150),
              let after = image(width: 400, height: 300) else {
            check("Q10 拖边预览实时换图并平移标注", false)
            return
        }
        let model = ScreenshotEditorModel(image: before, scale: 2)
        model.annotations = [ScreenshotSupport.Annotation(
            tool: .rect, rect: CGRect(x: 10, y: 10, width: 40, height: 30))]
        model.previewInlineResize(
            to: after,
            annotations: ScreenshotSupport.shifting(model.annotations, by: CGPoint(x: 5, y: 6)))
        check("Q10 拖边预览实时换图并平移标注",
              model.imageSize == CGSize(width: 400, height: 300)
                  && model.annotations.first?.rect.origin == CGPoint(x: 15, y: 16))
    }

    /// 控制器里的拖边会话：选区、画布尺寸、窗口与遮罩一起变，松手后换成新
    /// 裁切并清掉旧取景的撤销；拖回原点则原样还回去。
    private static func testInlineResizeSession() {
        guard let screen = NSScreen.screens.first else { return }
        let frame = screen.frame
        let originX = (frame.minX + (frame.width - 320) / 2).rounded()
        let originY = (frame.minY + (frame.height - 200) / 2).rounded()
        let region = CGRect(x: originX, y: originY, width: 320, height: 200)
        guard let editor = openInline(region: region),
              let backdrop = editor.backdropImage else {
            check("IR0 就地编辑器带冻结帧", false)
            return
        }
        check("IR0 就地编辑器带冻结帧",
              editor.isInline && backdrop.width > 0 && editor.inlineRegion == region)
        let mark = ScreenshotSupport.Annotation(
            tool: .rect, rect: CGRect(x: 20, y: 30, width: 40, height: 30))
        editor.model.annotations = [mark]
        let scale = editor.model.scale
        guard editor.beginInlineRegionResize(edges: [.right, .top], at: .zero) else {
            check("IR1 就地选区可开始拖边调整", false)
            editor.discardAndClose()
            return
        }
        check("IR1 就地选区可开始拖边调整，拖动期间画布不画像素", editor.model.hidesPixels)
        editor.resizeInlineRegion(by: CGSize(width: 40, height: 30), edges: [.right, .top])
        let grown = CGRect(x: region.minX, y: region.minY,
                           width: region.width + 40, height: region.height + 30)
        check("IR2 拖右边/上边后选区与画布一起伸缩",
              editor.inlineRegion == grown && editor.inlineCanvasSize == grown.size)
        check("IR3 上边扩出去后标注坐标按裁切原点下移",
              editor.model.annotations.first?.rect == CGRect(x: 20,
                                                             y: 30 + 30 * scale,
                                                             width: 40, height: 30))
        check("IR4 拖动期间实时换上新裁切",
              editor.model.imageSize == CGSize(width: grown.width * scale,
                                               height: grown.height * scale))
        editor.resizeInlineRegion(by: .zero, edges: [.right, .top])
        check("IR5 拖回原点选区恢复、预览还原",
              editor.inlineRegion == region && editor.model.imageSize == CGSize(width: 320 * scale,
                                                                                height: 200 * scale))
        editor.endInlineRegionResize()
        check("IR6 松手后选区未变时保留原标注与画面",
              !editor.model.hidesPixels
                  && editor.inlineRegion == region
                  && editor.model.annotations.first?.rect == mark.rect)

        guard editor.beginInlineRegionResize(edges: [.left], at: .zero) else {
            check("IR7 左边可再次拖边", false)
            editor.discardAndClose()
            return
        }
        editor.resizeInlineRegion(by: CGSize(width: 20, height: 0), edges: [.left])
        let shrunk = CGRect(x: region.minX + 20, y: region.minY,
                            width: region.width - 20, height: region.height)
        check("IR7 拖左边内收后选区变窄",
              editor.inlineRegion == shrunk && editor.inlineCanvasSize == shrunk.size)
        check("IR8 裁切原点右移后标注同步左移",
              editor.model.annotations.first?.rect == CGRect(x: 20 - 20 * scale, y: 30,
                                                             width: 40, height: 30))
        editor.endInlineRegionResize()
        check("IR9 松手后画布换成新裁切",
              editor.model.imageSize == CGSize(width: shrunk.width * scale,
                                               height: shrunk.height * scale)
                  && !editor.model.hidesPixels)
        editor.discardAndClose()
        wait(0.2)
    }

    /// The eyedropper's color type, its stored format and the renderer's
    /// per-annotation color, which the canvas and the export share.
    private static func testEyedropperColor() {
        let picked = ScreenshotSupport.RGB(hex: "#34A853")
        check("Q2a HEX 解析与回转一致",
              picked?.hexString == "#34A853"
              && abs((picked?.red ?? 0) - 52.0 / 255) < 0.001
              && abs((picked?.green ?? 0) - 168.0 / 255) < 0.001
              && abs((picked?.blue ?? 0) - 83.0 / 255) < 0.001)
        check("Q2b 非法 HEX 不解析",
              ScreenshotSupport.RGB(hex: nil) == nil
              && ScreenshotSupport.RGB(hex: "") == nil
              && ScreenshotSupport.RGB(hex: "#12") == nil)
        check("Q2f RGB 复制为 CSS 形式",
              ScreenshotSupport.RGB(hex: "#34A853")?.cssText == "rgb(52, 168, 83)")

        let custom = ScreenshotSupport.RGB(red: 0.2, green: 0.4, blue: 0.6)
        let mark = ScreenshotSupport.Annotation(tool: .rect, color: .red, customColor: custom)
        check("Q2c 自定义色覆盖预设色", mark.effectiveColor == custom)
        let presetOnly = ScreenshotSupport.Annotation(tool: .rect, color: .red)
        check("Q2d 无自定义色时用预设色",
              presetOnly.effectiveColor == ScreenshotSupport.RGB(presetOnly.color.components))

        let srgb = ScreenshotRenderer.nsColor(for: mark).usingColorSpace(.sRGB)
        check("Q2e 渲染取到自定义色",
              srgb != nil
              && abs(Double(srgb?.redComponent ?? 0) - 0.2) < 0.01
              && abs(Double(srgb?.greenComponent ?? 0) - 0.4) < 0.01
              && abs(Double(srgb?.blueComponent ?? 0) - 0.6) < 0.01)
    }

    /// The arithmetic that decides what the first pill holds.
    private static func testFitMath() {
        let tools = ScreenshotSupport.Tool.ordered(from: ScreenshotSupport.Tool.defaultOrderStorage)
        let narrow = InlineToolbarStyle.visibleTools(tools, maxWidth: 460)
        check("L8a 窄预算：工具进溢出菜单，放下的都比预算窄",
              !narrow.isEmpty && narrow.count < tools.count
              && InlineToolbarStyle.pillWidth(visible: narrow, hasOverflow: true) <= 460)
        check("L8a2 窄预算：再多放一个就超",
              InlineToolbarStyle.pillWidth(visible: Array(tools.prefix(narrow.count + 1)),
                                           hasOverflow: true) > 460)
        let wide = InlineToolbarStyle.visibleTools(tools, maxWidth: 2000)
        check("L8b 宽预算：全部工具排下，不留溢出按钮",
              wide.count == tools.count
              && InlineToolbarStyle.pillWidth(visible: wide, hasOverflow: false) <= 2000)
        check("L8c 极窄预算：至少三个", InlineToolbarStyle.visibleTools(tools, maxWidth: 1).count == 3)
        check("L8d 空工具列表", InlineToolbarStyle.visibleTools([], maxWidth: 460).isEmpty)
        // The scrolling session's control bar follows the selected region the
        // same way the recorder's pill does.
        let hudSize = CGSize(width: 300, height: 44)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let middle = CGRect(x: 400, y: 300, width: 400, height: 300)
        let below = ScreenshotSupport.scrollingControlsFrame(size: hudSize, region: middle,
                                                             visibleFrame: visible, avoiding: nil)
        check("SC1 滚动控制条在选区下方居中",
              abs(below.midX - middle.midX) < 0.5 && below.maxY <= middle.minY - 10)
        let low = CGRect(x: 400, y: 30, width: 400, height: 260)
        let above = ScreenshotSupport.scrollingControlsFrame(size: hudSize, region: low,
                                                             visibleFrame: visible, avoiding: nil)
        check("SC2 下方不够时翻到选区上方", above.minY >= low.maxY)
        let tall = CGRect(x: 200, y: 10, width: 600, height: 880)
        let inside = ScreenshotSupport.scrollingControlsFrame(size: hudSize, region: tall,
                                                              visibleFrame: visible, avoiding: nil)
        check("SC3 上下都放不下时收进选区内侧",
              inside.minY >= tall.minY && inside.maxY <= tall.maxY)
        let overPointer = ScreenshotSupport.scrollingControlsFrame(
            size: hudSize, region: middle, visibleFrame: visible,
            avoiding: CGPoint(x: below.midX, y: below.midY))
        check("SC4 指针压在控制条上时退回顶部位置",
              abs(overPointer.midX - visible.midX) < 0.5
              && overPointer.maxY > visible.maxY - 80)
        // L9: a ⌘C posted by another process never copies the capture —
        // select-to-copy utilities fire one right after the selection drag
        // that opened the editor, which must not close it.
        check("L9a 外部进程 ⌘C 一律忽略",
              ScreenshotSupport.editorIgnoresPostedCopy(
                  sourceProcessID: 12_345, ownProcessID: 999,
                  now: 100, lastPointerActivity: -TimeInterval.greatestFiniteMagnitude))
        check("L9b 物理按键（无来源进程）放行",
              !ScreenshotSupport.editorIgnoresPostedCopy(
                  sourceProcessID: 0, ownProcessID: 999, now: 100, lastPointerActivity: 100))
        check("L9c 本进程事件放行",
              !ScreenshotSupport.editorIgnoresPostedCopy(
                  sourceProcessID: 999, ownProcessID: 999, now: 100, lastPointerActivity: 100))
        // PA: a pan moves the viewport but never past the document's edges.
        let panDocument = CGSize(width: 600, height: 2000)
        let panViewport = CGSize(width: 400, height: 800)
        check("PA1 平移在边界内移动",
              CanvasScrollController.clampedOrigin(CGPoint(x: 100, y: 500),
                                                   movedBy: CGSize(width: 50, height: 100),
                                                   document: panDocument,
                                                   viewport: panViewport)
                == CGPoint(x: 150, y: 600))
        check("PA2 平移夹在文档两端",
              CanvasScrollController.clampedOrigin(.zero,
                                                   movedBy: CGSize(width: -50, height: -100),
                                                   document: panDocument,
                                                   viewport: panViewport) == .zero
              && CanvasScrollController.clampedOrigin(.zero,
                                                      movedBy: CGSize(width: 9_999, height: 9_999),
                                                      document: panDocument,
                                                      viewport: panViewport)
                == CGPoint(x: 200, y: 1200))
    }

    /// RC: a scrolling result's card sits beside the source region when an
    /// edge has room, keeps the stitched image's aspect ratio and never
    /// leaves the visible frame or grows past 1:1.
    private static func testResultCardPlacement() {
        let screen = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let inner = screen.insetBy(dx: 16, dy: 16)
        // The helper keeps its own 16pt margin inside the visible frame.
        let maxCardHeight = ((screen.height - 32) * 0.8).rounded()

        let card = ScreenshotSupport.resultCardFrame(imageSize: CGSize(width: 600, height: 2000),
                                                     visibleFrame: screen)
        check("RC1 长图宽度优先：卡宽取图宽、高度封顶",
              abs(card.width - 600) <= 2 && abs(card.height - maxCardHeight) <= 2)
        check("RC2 卡片每次都出现在同一位置（居中）",
              abs(card.midX - inner.midX) < 1 && abs(card.midY - inner.midY) < 1)
        check("RC3 卡片不超出屏幕", inner.contains(card))

        let small = ScreenshotSupport.resultCardFrame(imageSize: CGSize(width: 200, height: 100),
                                                      visibleFrame: screen)
        check("RC4 小图不放大", abs(small.width - 200) <= 2 && abs(small.height - 100) <= 2)

        let slight = ScreenshotSupport.resultCardFrame(imageSize: CGSize(width: 600, height: 860),
                                                       visibleFrame: screen)
        check("RC5 轻微溢出也保持宽度，改为卡内滚动",
              abs(slight.width - 600) <= 2 && abs(slight.height - maxCardHeight) <= 2)

        let wide = ScreenshotSupport.resultCardFrame(imageSize: CGSize(width: 2000, height: 600),
                                                     visibleFrame: screen)
        check("RC6 宽图按屏宽比例封顶",
              abs(wide.width - (screen.width - 32) * 0.46) <= 2
              && abs(wide.height - wide.width * 600 / 2000) <= 2)
    }

    // MARK: - Layout

    /// One named check on the strip's real frames.
    private struct Aspect {
        let name: String
        let holds: Bool
    }

    /// Opens the in-place editor around the demo capture and lets it settle.
    private static func openInline(region: CGRect) -> ScreenshotEditorController? {
        ScreenshotService.shared.openEditor(with: DebugHooks.demoCapture(region: region), inline: true)
        wait(0.7)
        return ScreenshotService.shared.lastEditor
    }

    /// Draws one arrow through the model's own drag API, as a pointer would.
    private static func drawArrow(_ model: ScreenshotEditorModel, index: Int) {
        let previous = model.tool
        model.tool = .arrow
        let start = CGPoint(x: 60 + index * 40, y: 60 + index * 30)
        let end = CGPoint(x: start.x + 90, y: start.y + 50)
        model.beginDrag(at: start)
        model.continueDrag(to: end)
        model.endDrag(at: end, isTap: false)
        model.tool = previous
    }

    /// Reads what the strip actually laid out and judges it against the
    /// window, the region and the canvas. Empty when everything is in place.
    private static func layoutAspects(_ editor: ScreenshotEditorController,
                                      region: CGRect, screen: CGRect,
                                      allToolsFit: Bool?) -> [Aspect] {
        let probe = editor.inlineLayoutProbe
        let width = min(max(region.width, ScreenshotEditorController.inlineStripTargetWidth), screen.width)
        // The canvas carries the region inside the wider window; its root-x
        // is the region's leading edge in window coordinates.
        let canvasX = region.minX - (editor.window?.frame.minX ?? region.minX)
        let strip = ScreenshotEditorController.inlineStripHeight
        let inset = InlineToolbarStyle.windowInset
        let gap = InlineToolbarStyle.canvasGap
        let tolerance: CGFloat = 0.6
        let inside = editor.stripInside
        let window = CGRect(x: 0, y: 0, width: width,
                            height: inside ? region.height : region.height + strip)
        let below = !editor.toolbarAbove
        let tools = ScreenshotSupport.Tool.ordered(from: ScreenshotSupport.Tool.defaultOrderStorage)
        let visible = InlineToolbarStyle.visibleTools(tools, maxWidth: width - inset * 2)

        guard let canvas = probe.canvas, let pill = probe.primaryPill, let chips = probe.chipRow else {
            return [Aspect(name: "探针有读数（画布 / 一级 / 二级）", holds: false)]
        }
        var aspects: [Aspect] = [
            Aspect(name: "V1/V7 画布精确覆盖选区", holds: canvas.equalTo(
                CGRect(x: canvasX,
                       y: !inside && editor.toolbarAbove ? strip : 0,
                       width: region.width, height: region.height), within: tolerance)),
            Aspect(name: "V4 一级胶囊完整在窗口内",
                   holds: pill.minX >= inset - tolerance && pill.maxX <= width - inset + tolerance),
        ]
        if !inside {
            // 内贴模式胶囊就压在画布上，这是它的设计；压不压画布只查外侧模式。
            aspects.append(Aspect(name: "V2 一级不压画布", holds: below
                ? pill.minY >= canvas.maxY + gap - tolerance
                : pill.maxY <= canvas.minY - gap + tolerance))
        }
        aspects.append(contentsOf: [
            Aspect(name: "R1 ✕ 完整可见", holds: probe.cancelButton.map {
                pill.contains($0, within: tolerance) && window.contains($0, within: tolerance)
            } == true),
            Aspect(name: "R1 录制按钮完整可见", holds: probe.recordingButton.map {
                pill.contains($0, within: tolerance) && window.contains($0, within: tolerance)
                    && $0.width == InlineToolbarStyle.toolWidth
            } == true),
            Aspect(name: "R1 滚动截图按钮完整可见", holds: probe.scrollingButton.map {
                pill.contains($0, within: tolerance) && window.contains($0, within: tolerance)
                    && $0.width == InlineToolbarStyle.toolWidth
            } == true),
            Aspect(name: "R1 拖动把手完整可见", holds: probe.dragHandle.map {
                pill.contains($0, within: tolerance) && window.contains($0, within: tolerance)
            } == true),
            Aspect(name: "V5 胶囊宽度等于按钮总宽", holds: abs(pill.width
                - InlineToolbarStyle.pillWidth(visible: visible, hasOverflow: visible.count < tools.count))
                <= tolerance),
            Aspect(name: "R2 二级胶囊完整在窗口内", holds: chips.minX >= inset - tolerance
                && chips.maxX <= width - inset + tolerance),
        ])
        if !inside {
            aspects.append(Aspect(name: "V2 二级不压画布", holds: below
                ? chips.minY >= canvas.maxY + gap - tolerance
                : chips.maxY <= canvas.minY - gap + tolerance))
        }
        aspects.append(contentsOf: [
            Aspect(name: "V2 二级不压一级", holds: below
                ? chips.minY >= pill.maxY - tolerance
                : chips.maxY <= pill.minY + tolerance),
            Aspect(name: "V8 二级在工具条槽内", holds: below
                ? chips.maxY <= window.maxY + tolerance
                : chips.minY >= -tolerance),
            Aspect(name: "二级胶囊错开一级边缘", holds: below
                ? chips.minX >= pill.minX + InlineToolbarStyle.stagger - tolerance
                : chips.maxX <= pill.maxX - InlineToolbarStyle.stagger + tolerance),
            Aspect(name: "探针收到二级胶囊数", holds: probe.chipCount >= 2),
        ])
        var outside: [Int] = []
        var unread: [Int] = []
        for index in 0..<probe.chipCount {
            guard let frame = probe.chipFrames[index] else { unread.append(index); continue }
            if !chips.contains(frame, within: tolerance) { outside.append(index) }
        }
        aspects.append(Aspect(name: "V8 每枚二级胶囊都排在行内（越界 \(outside)，无读数 \(unread)）",
                              holds: outside.isEmpty && unread.isEmpty))
        if let allToolsFit {
            aspects.append(Aspect(
                name: allToolsFit ? "宽窗口：全部工具排进一级" : "窄窗口：多余工具进溢出菜单",
                holds: (visible.count == tools.count) == allToolsFit
                    && pill.width <= width - inset * 2 + tolerance))
        }
        return aspects
    }

    /// 就地布局：读工具条真实排版出来的位置，逐个状态检查没有任何部件
    /// 越过窗口边缘、压住画布或互相重叠。
    private static func testInlineLayout() {
        let screen = NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let wide = min(screen.width - 200, 1400)
        let cases: [(name: String, region: CGRect, allToolsFit: Bool?)] = [
            ("窄选区", CGRect(x: 300, y: 900, width: 400, height: 250), true),
            ("宽选区", CGRect(x: 100, y: 900, width: wide, height: 250), true),
            ("贴底选区", CGRect(x: 300, y: max(screen.minY + 30, 60), width: 400, height: 250), true),
            // 贴屏左右缘：窗口被夹住，画布带着前导内缩对齐选区。
            ("贴左选区", CGRect(x: screen.minX, y: 900, width: 400, height: 250), true),
            ("贴右选区", CGRect(x: screen.maxX - 400, y: 900, width: 400, height: 250), true),
            // 全屏与贴顶的高选区：两边都没有空间，工具条内贴选区边缘。
            ("全屏选区", CGRect(origin: .zero, size: screen.size), true),
            ("贴顶高选区", CGRect(x: 600, y: 40, width: 700, height: screen.height - 40), nil),
            // 上方比下方略宽：内贴且翻到上缘。
            ("贴双边高选区", CGRect(x: 600, y: 30, width: 700, height: 1330), nil),
        ]
        for (name, region, allToolsFit) in cases {
            guard let editor = openInline(region: region) else {
                check("\(name) L0 就地编辑器已创建", false)
                continue
            }
            check("\(name) L0 就地编辑器已创建", editor.isInline)
            check("\(name) L0b 编辑器窗口可见", editor.window?.isVisible == true)
            let expected = ScreenshotEditorController.stripPlacement(
                spaceBelow: region.minY - screen.minY,
                spaceAbove: screen.maxY - region.maxY)
            check("\(name) V7 工具条落位（内贴 \(expected.inside)·上方 \(expected.above)）",
                  editor.stripInside == expected.inside && editor.toolbarAbove == expected.above)
            let width = min(max(region.width, ScreenshotEditorController.inlineStripTargetWidth), screen.width)
            let expectsHeight = expected.inside
                ? region.height
                : region.height + ScreenshotEditorController.inlineStripHeight
            check("\(name) L0c 窗口尺寸 = 选区 (+ 外侧模式加工具条槽)",
                  editor.window?.frame.size == CGSize(width: width, height: expectsHeight))
            // 内贴模式窗口就是选区本身：绝不出屏。
            if expected.inside {
                check("\(name) V9 内贴窗口在屏幕内", screen.contains(editor.window?.frame ?? .zero))
            }
            for aspect in layoutAspects(editor, region: region, screen: screen, allToolsFit: allToolsFit) {
                check("\(name)·\(editor.model.tool.rawValue) \(aspect.name)", aspect.holds)
            }

            // Every tool shows its own options; each has to stay in the strip.
            let tools: [ScreenshotSupport.Tool] = [.arrow, .text, .pixelate, .rect, .sticker, .spotlight,
                                                   .crop, .expandCanvas, .select]
            for tool in tools {
                editor.model.tool = tool
                wait(0.45)
                judge(editor, "\(name)·\(tool.rawValue)", region: region, screen: screen)
            }
            // Two marks under the select tool bring the most chips at once.
            drawArrow(editor.model, index: 0)
            drawArrow(editor.model, index: 1)
            editor.model.tool = .select
            editor.model.selectedID = editor.model.annotations.last?.id
            wait(0.45)
            judge(editor, "\(name)·选中箭头", region: region, screen: screen)
            editor.discardAndClose()
            wait(0.2)
        }
    }

    /// One line for a state whose layout has already been spelled out once.
    private static func judge(_ editor: ScreenshotEditorController, _ label: String,
                              region: CGRect, screen: CGRect) {
        let aspects = layoutAspects(editor, region: region, screen: screen, allToolsFit: nil)
        let broken = aspects.filter { !$0.holds }
        if broken.isEmpty {
            log("[PASS] \(label) 布局 \(aspects.count) 项全部成立")
        } else {
            for aspect in broken { check("\(label) \(aspect.name)", false) }
        }
    }

    // MARK: - Keys and export

    /// 生命周期：按键（数字键 / 撤销重做 / Esc / 回车）与导出。
    private static func testInlineKeysAndExport() {
        guard let editor = openInline(region: CGRect(x: 300, y: 900, width: 400, height: 250)) else {
            check("L0 就地编辑器已创建", false)
            return
        }
        let model = editor.model
        let base = model.baseImage

        // L6: in place, the capture leaves exactly as it came, whatever the
        // backdrop and watermark settings of the full editor say. (The run's
        // home may carry a real watermark preference — clear it, since an
        // untouched capture is what this check is about.)
        model.backdropStyle = ScreenshotSupport.BackdropStyle(padding: 0.8, cornerRadius: 0.6)
        model.watermarkStyle = ScreenshotSupport.WatermarkStyle()
        let export = model.exportImage()
        check("L6 inline 导出非 nil", export != nil)
        if let export {
            check("L6b inline 导出无背景扩展",
                  export.image.width == base.width && export.image.height == base.height)
            check("L6c inline 导出与原图逐像素一致（不裁圆角、不加背景）",
                  ScreenshotRenderer.pngData(from: export.image, scale: export.scale)
                    == ScreenshotRenderer.pngData(from: base, scale: model.scale))
        }

        // P1: zooming makes the canvas larger than its viewport, and a pan
        // moves the clip view; the select-tool drag calls the same path.
        model.zoomOverride = 2
        wait(0.4)
        if let scroll = editor.canvasScroll.scrollView {
            let before = scroll.contentView.bounds.origin
            editor.canvasScroll.scroll(by: CGSize(width: 40, height: 40))
            check("P1 缩放后画布可平移",
                  scroll.contentView.bounds.origin != before)
            model.zoomOverride = nil
        } else {
            check("P1 画布滚动视图存在", false)
        }

        // L4: number keys pick tools, overflow ones included.
        let order = ScreenshotSupport.Tool.ordered(from: ScreenshotSupport.Tool.defaultOrderStorage)
        // Slots 1, 5 and 9; the last is one only the number keys reach while
        // the first pill is narrow.
        for slot in [1, 5, 9] {
            let keyCode = [1: kVK_ANSI_1, 5: kVK_ANSI_5, 9: kVK_ANSI_9][slot]!
            model.tool = slot == 1 ? .text : .select
            check("L4 数字键 \(slot) 切换到第 \(slot) 个工具",
                  editor.handleKey(makeKeyEvent(keyCode: keyCode, characters: "\(slot)"))
                  && model.tool == order[slot - 1])
        }

        // L5: undo and redo over a mark drawn as a pointer would.
        drawArrow(model, index: 0)
        check("L5a 添加标注", model.annotations.count == 1)
        check("L5 撤销键被处理并清空标注",
              editor.handleKey(makeKeyEvent(keyCode: kVK_ANSI_Z, characters: "z", flags: [.command]))
              && model.annotations.isEmpty)
        check("L5 重做键被处理并恢复标注",
              editor.handleKey(makeKeyEvent(keyCode: kVK_ANSI_Z, characters: "z", flags: [.command, .shift]))
              && model.annotations.count == 1)
        check("L5d 删除键删掉选中的标注",
              { model.tool = .select; model.selectedID = model.annotations.first?.id; return true }()
              && editor.handleKey(makeKeyEvent(keyCode: kVK_Delete, characters: "\u{7F}"))
              && model.annotations.isEmpty)

        // Esc steps out of what is in hand first, then discards outright.
        drawArrow(model, index: 0)
        model.tool = .select
        check("Q4 选中工具在空白处拖动画布、在标记上仍做选择",
              !model.hasSelectionTarget(at: CGPoint(x: 4, y: 4))
              && model.hasSelectionTarget(at: CGPoint(x: 105, y: 85)))
        model.selectedID = model.annotations.first?.id
        check("L1a 有选中时 Esc 先取消选中，窗口保留",
              editor.handleKey(makeKeyEvent(keyCode: kVK_Escape, characters: "\u{1B}"))
              && model.selectedID == nil && editor.window?.isVisible == true)
        check("L1 Esc 就地取消并关闭（不弹确认）",
              editor.handleKey(makeKeyEvent(keyCode: kVK_Escape, characters: "\u{1B}"))
              && editor.window?.isVisible != true)

        // Return is the confirm button: copy, then close.
        guard let second = openInline(region: CGRect(x: 300, y: 900, width: 400, height: 250)) else {
            check("L2 就地编辑器已创建", false)
            return
        }
        let before = NSPasteboard.general.changeCount
        check("L2 回车 = ✓：复制写入剪贴板并关闭",
              second.handleKey(makeKeyEvent(keyCode: kVK_Return, characters: "\r"))
              && NSPasteboard.general.changeCount > before
              && (NSPasteboard.general.data(forType: .tiff) != nil
                  || NSPasteboard.general.data(forType: .png) != nil)
              && second.window?.isVisible != true)
    }

    // MARK: - Window rules

    /// What closes without asking, and which re-edits open the full window.
    private static func testWindowRules() {
        guard let editor = openInline(region: CGRect(x: 300, y: 900, width: 400, height: 250)) else {
            check("L7 就地编辑器已创建", false)
            return
        }
        drawArrow(editor.model, index: 0)
        check("L7a 就地编辑器有未导出的修改", editor.model.isDirty)
        // 菜单栏应用一旦变成 regular 就会冒出一个 Dock 图标——每张截图交接时闪一下。
        // 编辑器开着时也必须是 accessory，激活窗口不需要提升策略。
        check("D1 就地编辑器不把应用提升为 regular（无 Dock 图标）",
              NSApp.activationPolicy() != .regular)
        check("L7 就地编辑器关闭请求直接放行", editor.window.map { editor.windowShouldClose($0) } == true)
        editor.discardAndClose()
        wait(0.2)
        check("L7b 就地编辑器已关闭", editor.window == nil)

        // A pin's Edit opens the full window and leaves the pin on screen.
        let pins = ScreenshotPinController.shared
        pins.closeAll()
        pins.pin(image: DebugHooks.demoCapture(region: CGRect(x: 0, y: 0, width: 120, height: 80)).image,
                 scale: 2)
        wait(0.3)
        check("L10a 贴图已显示", pins.pinnedWindows.first?.isVisible == true)
        pins.pinnedWindows.first?.edit()
        wait(0.8)
        let pinned = ScreenshotService.shared.lastEditor
        check("L10b 贴图「编辑」打开完整编辑窗口（有标题栏，非就地）",
              pinned != nil && pinned?.isInline == false
              && pinned?.window?.isVisible == true
              && pinned?.window?.styleMask.contains(.titled) == true)
        check("L10c 贴图保留不关", pins.pinnedWindows.first?.isVisible == true)
        // L10e: the full window's corner preference belongs to the card on a
        // backdrop; with none, the capture exports its own pixels untouched.
        if let pinned {
            let base = pinned.model.baseImage
            pinned.model.backdropStyle = ScreenshotSupport.BackdropStyle(
                padding: 0.8, cornerRadius: 0.6)
            pinned.model.watermarkStyle = ScreenshotSupport.WatermarkStyle()
            if let export = pinned.model.exportImage() {
                check("L10e 完整窗口无背景导出逐像素等于原图（不裁圆角）",
                      ScreenshotRenderer.pngData(from: export.image, scale: export.scale)
                        == ScreenshotRenderer.pngData(from: base, scale: pinned.model.scale))
            } else {
                check("L10e 完整窗口无背景导出非 nil", false)
            }
        }
        pinned?.discardAndClose()
        wait(0.2)
        pins.closeAll()

        // A picture opened from a file takes the full window as well.
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("NextCapSelfTest-\(UUID().uuidString).png")
        let picture = DebugHooks.demoCapture(region: CGRect(x: 0, y: 0, width: 160, height: 100)).image
        var imported: ScreenshotEditorController?
        if let data = ScreenshotRenderer.pngData(from: picture, scale: 2) {
            try? data.write(to: url)
            ScreenshotService.shared.editImage(at: url)
            // The import reads and decodes off the main thread first.
            for _ in 0..<20 {
                wait(0.25)
                imported = ScreenshotService.shared.lastEditor
                if imported != nil { break }
            }
        }
        check("L10d 导入的图片在完整编辑窗口里打开", imported != nil && imported?.isInline == false
              && imported?.window?.isVisible == true)
        imported?.discardAndClose()
        try? FileManager.default.removeItem(at: url)
    }

    /// 悬停的窗口要挖亮、按下保持、拖拽交还框选：绘制与自测读同一条规则。
    private static func testWindowHoverPunch() {
        let hovered = ScreenshotSupport.PickableWindow(
            windowID: 11, frame: CGRect(x: 100, y: 100, width: 400, height: 300))
        let pressed = ScreenshotSupport.PickableWindow(
            windowID: 12, frame: CGRect(x: 600, y: 100, width: 400, height: 300))
        check("W1 悬停的窗口被挖亮",
              ScreenshotSupport.punchedWindow(hovered: hovered, pressed: nil,
                                              isDragging: false) == hovered)
        check("W1b 按下后继续挖亮（不先暗一帧）",
              ScreenshotSupport.punchedWindow(hovered: hovered, pressed: pressed,
                                              isDragging: true) == pressed)
        check("W1c 拖拽开始后不再挖窗口",
              ScreenshotSupport.punchedWindow(hovered: hovered, pressed: nil,
                                              isDragging: true) == nil)
        check("W1d 没有悬停窗口时整屏压暗",
              ScreenshotSupport.punchedWindow(hovered: nil, pressed: nil,
                                              isDragging: false) == nil)
    }

    /// 窗口录制按窗口矩形裁显示器画面，浮层才会入镜；跨屏/出屏时退回只取窗口。
    private static func testWindowRecordCrop() {
        let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        check("R1 完整落在屏内的窗口按显示器裁切",
              RecorderSupport.windowFitsDisplay(
                window: CGRect(x: 100, y: 100, width: 800, height: 600), display: screen))
        check("R1b 跨屏或出屏的窗口退回只取窗口",
              !RecorderSupport.windowFitsDisplay(
                window: CGRect(x: 2400, y: 100, width: 800, height: 600), display: screen)
              && !RecorderSupport.windowFitsDisplay(
                window: CGRect(x: -50, y: 100, width: 800, height: 600), display: screen))
    }

    /// macOS 26 的 SCScreenshotConfiguration 默认忽略窗口阴影；显示风格截图必须
    /// 显式关闭，否则透明悬浮白卡等依赖原生阴影的窗口会在白底上丢失轮廓。
    private static func testScreenshotShadowConfiguration() {
        if #available(macOS 26.0, *) {
            let rect = CGRect(x: 12, y: 34, width: 320, height: 200)
            let config = ScreenshotCaptureEngine.displayScreenshotConfiguration(
                width: 640, height: 400, showsCursor: true, sourceRect: rect)
            check("SH1 显示截图配置显式保留窗口原生阴影",
                  !config.ignoreShadows
                      && config.width == 640 && config.height == 400
                      && config.showsCursor
                      && config.sourceRect == rect
                      && !config.ignoreClipping
                      && config.includeChildWindows)
            let minimal = ScreenshotCaptureEngine.displayScreenshotConfiguration(
                width: 0, height: 0, showsCursor: false, sourceRect: nil)
            check("SH2 显示截图配置尺寸下限与光标开关",
                  minimal.width == 1 && minimal.height == 1 && !minimal.showsCursor)
        }
    }

    /// 点击特效的选项：样式与颜色枚举齐全，默认值已注册（不读用户当前选择）。
    private static func testClickHighlightOptions() {
        check("C1 点击特效提供三种样式",
              ClickHighlightStyle.allCases.count == 3)
        check("C1b 点击特效提供五种颜色",
              ClickHighlightColor.allCases.count == 5)
        check("C1c 点击特效的默认值已注册",
              UserDefaults.standard.object(forKey: DefaultsKey.recorderClickHighlightEnabled) != nil
              && UserDefaults.standard.object(forKey: DefaultsKey.recorderClickHighlightColor) != nil
              && UserDefaults.standard.object(forKey: DefaultsKey.recorderClickHighlightStyle) != nil)
        check("C1d 只有胶囊与描边被排除，点击层留在画面里",
              RecorderSupport.exceptedOwnWindowIDs(ownWindowIDs: [7, 8, 9],
                                                   protectedWindowIDs: [8]) == [7, 9])
    }

    /// The GIF pieces are pure enough to check headlessly: the writer's own
    /// round trip, and the arithmetic that sizes and paces an export.
    private static func testRecorderGIF() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("selftest-recorder-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: url) }
        var written = false
        if let writer = try? RecorderGIFWriter(url: url, fps: 6) {
            written = true
            for index in 0..<6 {
                let color = CGColor(red: CGFloat(index) / 6, green: 0.4, blue: 0.8, alpha: 1)
                guard let frame = solidImage(size: CGSize(width: 32, height: 24), color: color) else {
                    written = false
                    break
                }
                do { try writer.append(frame) } catch { written = false; break }
            }
            do { try writer.finish() } catch { written = false }
        }
        var frames = 0
        var loop = -1
        var size = CGSize.zero
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            frames = CGImageSourceGetCount(source)
            if let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any],
               let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
                loop = gif[kCGImagePropertyGIFLoopCount] as? Int ?? -1
            }
            if let first = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                size = CGSize(width: first.width, height: first.height)
            }
        }
        check("RG1 GIF 写入回读：6 帧、32×24、无限循环",
              written && frames == 6 && loop == 0 && size == CGSize(width: 32, height: 24))
        check("RG2 帧数向下取整：1.9s × 12fps = 22，2.0s × 8fps = 16",
              RecorderGIFExporter.frameCount(duration: 1.9, frameRate: 12) == 22
              && RecorderGIFExporter.frameCount(duration: 2.0, frameRate: 8) == 16)
        let big = RecorderGIFExporter.outputSize(source: CGSize(width: 1200, height: 800),
                                                 size: .medium)
        let small = RecorderGIFExporter.outputSize(source: CGSize(width: 400, height: 300),
                                                   size: .medium)
        let odd = RecorderGIFExporter.outputSize(source: CGSize(width: 401, height: 301),
                                                 size: .large)
        check("RG3 导出尺寸：长边封顶、不放大、双边偶数",
              big == CGSize(width: 800, height: 534)
              && small == CGSize(width: 400, height: 300)
              && odd == CGSize(width: 400, height: 300))
    }

    /// The playhead must track playback inside a track that is inset by the
    /// handle radius, so neither end of the bar overhangs the content edge.
    private static func testRecorderPlayhead() {
        let mid = RecorderTrimSlider.playheadX(current: 5, duration: 10,
                                               width: 214, inset: 7)
        let end = RecorderTrimSlider.playheadX(current: 99, duration: 10,
                                               width: 214, inset: 7)
        let begin = RecorderTrimSlider.playheadX(current: -3, duration: 10,
                                                 width: 214, inset: 7)
        check("RP1 播放头落在轨道内并按进度取值",
              abs(mid - 107) < 0.01 && abs(end - 207) < 0.01 && abs(begin - 7) < 0.01)
    }

    private static func solidImage(size: CGSize, color: CGColor) -> CGImage? {
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(color)
        context.fill(CGRect(origin: .zero, size: size))
        return context.makeImage()
    }

    private static func makeKeyEvent(keyCode: Int, characters: String,
                                     flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                         timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: 0, context: nil,
                         characters: characters,
                         charactersIgnoringModifiers: characters,
                         isARepeat: false, keyCode: UInt16(keyCode))!
    }
}

/// The clipboard's items as they were, to put back once the tests are done.
private struct ClipboardBackup {
    private let items: [[NSPasteboard.PasteboardType: Data]]

    init() {
        items = NSPasteboard.general.pasteboardItems?.map { item in
            var entry: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types { entry[type] = item.data(forType: type) }
            return entry
        } ?? []
    }

    func restore() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        for entry in items {
            let item = NSPasteboardItem()
            for (type, data) in entry { item.setData(data, forType: type) }
            pasteboard.writeObjects([item])
        }
    }
}

private extension CGRect {
    func equalTo(_ other: CGRect, within tolerance: CGFloat) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance
            && abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }

    func contains(_ other: CGRect, within tolerance: CGFloat) -> Bool {
        other.minX >= minX - tolerance && other.maxX <= maxX + tolerance
            && other.minY >= minY - tolerance && other.maxY <= maxY + tolerance
    }
}
