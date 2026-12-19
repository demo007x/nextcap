// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Standalone history window for recent captures, replacing the original
// app's shared menu panel section. The panel carries the real window chrome
// (titlebar, traffic lights, shadow — see RecentCaptureService.ensurePanel).
//
// Layout: a three-column masonry of fixed-width tiles, each keeping its own
// aspect ratio — the point of the panel is spotting one capture among many,
// so the pictures get the room and nothing else competes with them.
// Clicking a tile opens it large in the same window with the actions under
// it, so a capture can be checked at full size before acting on it.
// Double-clicking a screenshot goes straight to the editor.
// Keyboard: arrows move over the grid, ⏎/space opens, ⏎ again copies,
// ⌫ removes, Esc steps back (RecentCaptureService.handleHistoryKey).

import AppKit
import SwiftUI

struct RecentCapturesWindowView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var recent = RecentCaptureService.shared

    private var strings: RecentCaptureStrings {
        FeatureStrings.recentCaptures(l10n.language)
    }

    private var previewingEntry: RecentCaptureEntry? {
        guard let id = recent.previewingID else { return nil }
        return recent.entries.first { $0.id == id }
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                header
                Divider()
                if recent.entries.isEmpty {
                    ContentUnavailableView(
                        strings.title,
                        systemImage: "camera.viewfinder",
                        description: Text(strings.empty))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    masonry
                }
            }
            if let entry = previewingEntry {
                RecentCapturePreviewView(entry: entry)
                    .transition(.opacity)
            }
        }
        .frame(width: 700, height: 660)
        .ignoresSafeArea(edges: .top)
        .animation(.easeOut(duration: 0.14), value: recent.previewingID)
        // 选中要么有效要么回到第一张：首次打开 selectedID 是 nil 也要有
        // 焦点（键盘与高亮都靠它）；条目被清出后同理。
        .onChange(of: recent.entries, initial: true) { _, newEntries in
            let stillValid = recent.selectedID.flatMap { id in
                newEntries.first { $0.id == id }
            }
            if stillValid == nil {
                recent.selectedID = newEntries.first?.id
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(strings.title)
                .font(.headline)
            if !recent.entries.isEmpty {
                Text("\(recent.entries.count)")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
            }
            Spacer()
            if !recent.entries.isEmpty {
                Button(strings.clear) {
                    recent.clear()
                }
                .buttonStyle(.borderless)
                .font(.callout)
                .help(strings.clear)
            }
        }
        // 红绿灯占的宽度：标题从灯位右侧起排。
        .padding(.leading, 78)
        .padding(.trailing, 14)
        .padding(.vertical, 12)
    }

    // MARK: 瀑布流

    /// 每列宽固定，图按原比例落位，高度各不相同——截图本来就是长短不一的。
    /// 分配用最短列优先，整体高度最省；一屏能看九到十二张。
    private var masonry: some View {
        ScrollViewReader { proxy in
            ScrollView {
                HStack(alignment: .top, spacing: Self.tileSpacing) {
                    ForEach(0..<RecentCaptureService.historyColumnCount, id: \.self) { column in
                        LazyVStack(spacing: Self.tileSpacing) {
                            ForEach(columns[column]) { entry in
                                RecentCaptureTileView(entry: entry, width: Self.tileWidth)
                                    .id(entry.id)
                            }
                        }
                    }
                }
                .padding(Self.gridPadding)
            }
            .onChange(of: recent.selectedID) { _, id in
                guard let id, recent.previewingID == nil else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }

    /// 列分配由服务算：键盘方向键要用同一份结果，否则"下一张"跳到的格子
    /// 和眼睛看到的相邻格不是同一个。
    private var columns: [[RecentCaptureEntry]] { recent.gridColumns() }

    // MARK: 瓦片尺寸

    static let historyColumnCount = RecentCaptureService.historyColumnCount
    private static let gridPadding: CGFloat = 12
    private static let tileSpacing: CGFloat = 12
    /// 700 宽窗口：两侧内边距 24 + 两条列距 24，剩 652 分三列。
    private static let tileWidth: CGFloat = (700 - gridPadding * 2 - tileSpacing * 2) / 3
    /// 图太高（长截图）时封顶，超出的部分在瓦片里按等比缩放显示，不撑满一屏。
    private static let tileImageMaxHeight: CGFloat = tileWidth * 1.35

    static func tileHeight(for entry: RecentCaptureEntry, width: CGFloat) -> CGFloat {
        let imageHeight = Self.tileImageHeight(for: entry, width: width)
        return imageHeight + 22   // 时间行 + 间距
    }

    static func tileImageHeight(for entry: RecentCaptureEntry, width: CGFloat) -> CGFloat {
        guard let width0 = entry.anchorWidth, let height0 = entry.anchorHeight,
              width0 > 0, height0 > 0 else {
            return width * 0.625           // 录屏等没有几何信息的：16:10 占位
        }
        let natural = width * CGFloat(height0 / width0)
        return min(max(natural, 40), tileImageMaxHeight)
    }

    /// 条目的实际像素尺寸（元数据行与预览标题共用）。
    static func pixelSize(of entry: RecentCaptureEntry) -> CGSize? {
        guard let scale = entry.scale, scale > 0,
              let width = entry.anchorWidth, let height = entry.anchorHeight else { return nil }
        return CGSize(width: width * scale, height: height * scale)
    }
}

/// 瀑布流里的一格：图片按固定宽、原比例落位；选中格加描边。点击整格
/// 打开大图预览。缩略图可直接拖进任何接受图片的应用。
private struct RecentCaptureTileView: View {
    let entry: RecentCaptureEntry
    let width: CGFloat

    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var recent = RecentCaptureService.shared

    private var isSelected: Bool { recent.selectedID == entry.id }

    var body: some View {
        let imageHeight = RecentCapturesWindowView.tileImageHeight(for: entry, width: width)
        VStack(alignment: .leading, spacing: 5) {
            Group {
                if let image = recent.thumbnail(for: entry) {
                    // fit 而不是 fill：瓦片高度已按原图比例算好，normal 情况
                    // 下正好铺满；长截图撞到高度上限时按比例缩小完整显示，
                    // 绝不把图裁掉一截——看图就是为了认内容。
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: entry.kind == .recording ? "video" : "photo")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: width, height: imageHeight)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.14),
                                  lineWidth: isSelected ? 2 : 1))

            HStack(spacing: 4) {
                Text(entry.createdAt, format: .dateTime.month().day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer(minLength: 0)
                if entry.kind == .recording {
                    Image(systemName: "video")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
        }
        // 只留单击：SwiftUI 里 onDrag 与 onTapGesture 同挂一处会互相抢
        // mouseDown，单击时而打开时而只选中（实测复现）。瓦片的第一职责
        // 是"点开看大图"，拖拽让位；需要把图交出去用预览里的分享/拷贝。
        //
        // 这里**不能**再挂 `.onTapGesture(count: 2)`：同挂单击与双击时，
        // SwiftUI 要等一个双击间隔才敢发单击，点开大图会白等半秒。双击由
        // 预览侧接住——第一下开预览、第二下落在预览上，服务里的鼠标监视器
        // 按 clickCount 把它还原成"双击直接进编辑器"（见
        // RecentCaptureService.doubleClickContinuesPreview）。
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture {
            recent.selectedID = entry.id
            recent.previewStepDirection = 0
            recent.previewingID = entry.id
        }
    }
}

/// 大图预览：盖住整个面板，图按比例放到最大，下方一条动作。点空白或 Esc
/// 退回网格；⏎ 拷贝、⌫ 删除（键盘逻辑在服务里，与按钮共用同一套动作）。
private struct RecentCapturePreviewView: View {
    let entry: RecentCaptureEntry

    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var recent = RecentCaptureService.shared
    @State private var shareAnchor = ShelfSharePickerAnchor.Anchor()
    @State private var fullImage: NSImage?
    /// The entry the image in `fullImage` belongs to. Kept apart from
    /// `entry.id` so the old picture can stay on screen while the next one
    /// loads, then hand over through the slide.
    @State private var shownID: UUID?

    var body: some View {
        let captureStrings = FeatureStrings.screenshot(l10n.language)
        ZStack {
            // 深色底，图之外的地方一眼区分"这是放大看的"。
            Color.black.opacity(0.62)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { recent.previewingID = nil }

            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Text(entry.createdAt, style: .date)
                    Text(entry.createdAt, style: .time)
                    if let size = RecentCapturesWindowView.pixelSize(of: entry) {
                        Text("\(Int(size.width.rounded())) × \(Int(size.height.rounded()))")
                    }
                    if let position {
                        // 3 / 11：翻到第几张、一共几张，左右键的进度感。
                        Text(position)
                            .foregroundStyle(.white.opacity(0.6))
                            .monospacedDigit()
                    }
                    Spacer()
                    Button {
                        recent.previewingID = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .buttonStyle(.borderless)
                    .help(captureStrings.cancel)
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(.white)

                // 原图（缩略图放大会糊）；在后台读，全屏 PNG 有几十毫秒。
                ZStack {
                    if let image = fullImage {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
                            .id(shownID ?? entry.id)
                            .transition(stepTransition)
                    } else {
                        ProgressView()
                    }

                    // 两侧的翻页箭头：鼠标停下来就能换下一张，不用先选中再点。
                    HStack {
                        stepButton("chevron.left", enabled: canStepBackward) { step(-1) }
                        Spacer()
                        stepButton("chevron.right", enabled: canStepForward) { step(1) }
                    }
                    .padding(.horizontal, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.easeInOut(duration: 0.18), value: shownID)

                actionBar
            }
            .padding(18)
        }
        .task(id: entry.id) {
            let loaded = await Task.detached(priority: .userInitiated) { [entry] in
                RecentCaptureService.shared.fullImage(for: entry)
            }.value
            guard let loaded else {
                fullImage = nil
                return
            }
            withAnimation(.easeInOut(duration: 0.18)) {
                fullImage = loaded
                shownID = entry.id
            }
        }
    }

    /// A quiet sideways hand-off: the incoming picture enters from the side
    /// the step came from, the outgoing one leaves the other way.
    private var stepTransition: AnyTransition {
        let forward = recent.previewStepDirection >= 0
        let slide: CGFloat = 20
        return .asymmetric(
            insertion: .offset(x: forward ? slide : -slide).combined(with: .opacity),
            removal: .offset(x: forward ? -slide : slide).combined(with: .opacity))
    }

    /// 动作条：**优先把所有动作直接摆出来**，只有放不下才把低频动作收进 ⋯。
    /// 用户明确说过空间够就该展示出来——ViewThatFits 按可用宽度自动在
    /// "全展开"与"折叠版"之间选，不需要手写宽度算术。
    private var actionBar: some View {
        let captureStrings = FeatureStrings.screenshot(l10n.language)
        let historyStrings = FeatureStrings.recentCaptures(l10n.language)
        return HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                // ① 全展开：拷贝 / 编辑 / 分享 / 存储 / 贴图 / 访达
                HStack(spacing: 4) {
                    copyButton(captureStrings)
                    if entry.kind == .screenshot {
                        editButton(captureStrings)
                        shareButton(captureStrings)
                        saveButton(captureStrings)
                        pinButton(historyStrings)
                        revealButton(historyStrings)
                    }
                }
                .fixedSize()

                // ② 放不下就把后三个收进 ⋯
                HStack(spacing: 4) {
                    copyButton(captureStrings)
                    if entry.kind == .screenshot {
                        editButton(captureStrings)
                        shareButton(captureStrings)
                        previewMenu
                    }
                }
                .fixedSize()
            }
            Spacer(minLength: 8)
            previewButton("trash", title: historyStrings.remove) {
                recent.previewingID = nil
                recent.removeFixingSelection(entry)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        // 浅色实底卡片，不是半透明材质：动作条压在深色遮罩上，材质会把
        // 底下的网格透成一层脏灰，白字也跟着发虚。实底 + 深色字与本应用
        // 其他浮动控件（就地工具条）是同一套语言，也最清楚。
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.28), radius: 14, y: 5))
    }

    private func copyButton(_ strings: ScreenshotFeatureStrings) -> some View {
        previewButton("doc.on.doc", title: strings.copyButton) {
            if entry.kind == .screenshot { recent.copyScreenshot(entry) }
            else { recent.openRecording(entry) }
        }
    }

    private func editButton(_ strings: ScreenshotFeatureStrings) -> some View {
        previewButton("pencil.tip.crop.circle", title: strings.editButton) {
            recent.editScreenshot(entry)
        }
    }

    private func shareButton(_ strings: ScreenshotFeatureStrings) -> some View {
        previewButton("square.and.arrow.up", title: strings.shareButton) {
            if let url = recent.fileURL(for: entry) { shareAnchor.present([url]) }
        }
        .background(ShelfSharePickerAnchor(anchor: shareAnchor))
    }

    private func saveButton(_ strings: ScreenshotFeatureStrings) -> some View {
        previewButton("square.and.arrow.down", title: strings.saveButton) {
            recent.saveScreenshot(entry)
        }
    }

    private func pinButton(_ strings: RecentCaptureStrings) -> some View {
        previewButton("pin", title: strings.pinShort) {
            recent.pinScreenshot(entry)
        }
    }

    private func revealButton(_ strings: RecentCaptureStrings) -> some View {
        previewButton("folder", title: strings.revealInFinder) {
            recent.revealInFinder(entry)
        }
    }

    // MARK: 翻页

    private var currentIndex: Int? {
        recent.entries.firstIndex { $0.id == entry.id }
    }

    private var canStepBackward: Bool { (currentIndex ?? 0) > 0 }
    private var canStepForward: Bool {
        guard let currentIndex else { return false }
        return currentIndex + 1 < recent.entries.count
    }

    private var position: String? {
        guard let currentIndex, recent.entries.count > 1 else { return nil }
        return "\(currentIndex + 1) / \(recent.entries.count)"
    }

    private func step(_ offset: Int) {
        recent.stepPreview(by: offset)
    }

    private func stepButton(_ icon: String,
                            enabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white.opacity(enabled ? 0.9 : 0.25))
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.black.opacity(enabled ? 0.42 : 0.16)))
                // 命中区放大到 56 见方：箭头贴着图片边缘，点偏一点就会落到
                // 遮罩上把预览关掉（实测踩过），点得到比看起来大更重要。
                .frame(width: 56, height: 56)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
    }

    private func previewButton(_ icon: String,
                               title: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.callout)
            // 收紧到刚好放得下全部动作：整个动作条的目标是"不折叠"。
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(title)
    }

    @ViewBuilder
    private var previewMenu: some View {
        let captureStrings = FeatureStrings.screenshot(l10n.language)
        let historyStrings = FeatureStrings.recentCaptures(l10n.language)
        Menu {
            Button(captureStrings.saveButton) { recent.saveScreenshot(entry) }
            Button(captureStrings.pinButton) { recent.pinScreenshot(entry) }
            Button(historyStrings.revealInFinder) { recent.revealInFinder(entry) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.callout)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
