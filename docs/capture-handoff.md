# 捕获交接闪屏

适用于全部交接点：选区 → 就地编辑器 / 滚动截图 / 录制，滚动结束 → 结果卡，编辑器 → 滚动 / 录制切换。

## 问题

框选松手瞬间，整屏瞬暗一帧：**变暗**、**整屏均匀**、与画面是否动态无关、**每次必现**。

## 原因

旧遮罩窗口 `orderOut` 后 AppKit 仍会把它淡出；淡出期间新遮罩（同为 0.35 暗度）已经在它下面，
两层暗幕叠加，整屏多暗一帧。`animationBehavior = .none` 不能阻止这个淡出。

## 解决方案

隐藏任何遮罩前，先把 `alphaValue` 置 0 再 `orderOut`，让移除瞬时完成：

- `ScreenshotSelectionController.retirePanels()`
- `CaptureRegionGuide.hide()`
- `ScreenshotEditorController.retireInlineMask()`
- `ScrollingCapturePreview.hide()`

同时新旧遮罩必须同暗度、同圆角/描边/光晕、同层级、同冻结帧（见 `AGENTS.md` §3）。

## 滚动洞口必须透明

`CaptureRegionGuide` 可以用冻结帧保证交接瞬间洞外像素连续，但冻结帧不能画进洞口：
先绘制洞外冻结底图，再用 clear 混合模式擦除圆角洞口，最后绘制洞外暗幕与描边。
否则从就地编辑器进入滚动截图时，真实页面已经滚动，洞口仍显示旧帧。
