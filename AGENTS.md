# AGENTS.md

本文件是代理在本仓库开发时必须遵守的规范、约束与指导。
分工：规范以本文件为准；功能、开关与调试钩子以 `README.md` 为准。
关键词：**必须** = 不可协商；**禁止** = 违反即视为缺陷。

## 1. 项目边界与结构

- 本项目是独立的 macOS 截图 / 滚动截图 / 录屏 GIF 应用：SwiftPM 可执行目标，AppKit + SwiftUI。
  禁止引入第三方依赖。
- 目录职责固定：`Core` = 默认值/快捷键/多语言字符串；`Services` = 选区/编辑器/录制/滚动/HUD 等；
  `UI` = 视图与样式；`Support` = 自测/调试钩子/探针。新代码必须放进语义正确的目录。
- 关键文件职责（改动前必须先读对应文件）：
  - `Services/ScreenshotSupport.swift`：全应用共享常量与几何（暗度、描边、层级、摆放、快捷键语境）。
  - `Services/ScreenshotRenderer.swift`：标注与导出画面共用的唯一绘制入口。
  - `Services/ScreenshotSelectionController.swift`：框选面板（shielding 层级、冻结帧、遮罩、描边）。
  - `Services/ScreenshotEditorController.swift`：就地编辑器与完整编辑器、就地遮罩。
  - `Services/Recorder/*`：录制管线、暂停时间线、GIF 导出、控制胶囊。
  - `Services/CaptureRegionGuide.swift`：选区结束后常驻的区域描边 + 遮罩。
  - `Services/QuickToolHUD.swift`：倒计时、滚动控制胶囊、提示浮窗。

## 2. 完成标准（必须）

一次修改仅在以下全部满足时才算完成：

1. `./build.sh` 成功且无 Swift 编译警告（链接器的 SDK 搜索路径告警属环境噪声，不计入）。
   禁止绕过脚本直接 `swift build` 当作验收（脚本负责 pin SDK）。
2. `./selftest.sh` 全部通过（日志在 `.build/selftest/`）。
3. UI 变更由用户在真机确认；自测不替代视觉验收，回复中必须说明哪些是"未由人验证"的。
4. 相关文档同步到新现状。

## 3. 松手切换界面不得闪屏（硬约束）

场景：框选完成后松开鼠标的一瞬间，屏幕要从「选区界面」换成「下一步的界面」——就地编辑器、
滚动截图的控制界面、或录制界面。这一步不允许出现任何闪烁。

一句话规则：**新界面先画好，再显示；外观和层级与选区完全一致；旧面板最后才关。**
以下每条都是强制要求：

- 必须在选区结束的同一处理内同步完成切换（`finish()` 的 completion 里创建并显示新界面，
  如录制走的 `MainActor.assumeIsolated`）；禁止用 `Task` / 队列延后一帧。
- 新界面显示前必须完成首次绘制，并关闭窗口出现动画：AppKit 用
  `layoutSubtreeIfNeeded()` + `display()`；SwiftUI 宿主另加 `CATransaction.flush()`；
  设 `animationBehavior = .none` 后再 `orderFrontRegardless()`。选区的面板必须最后才撤。
- 撤旧遮罩前必须先把它的 `alphaValue` 置 0 再 `orderOut`：AppKit 会在 orderOut 后淡出窗口，
  淡出期间新旧两层暗幕叠加，整屏会瞬暗一帧（`animationBehavior = .none` 拦不住）。
  选区面板、区域遮罩、编辑器遮罩、滚动预览的隐藏都按此处理。
- 新界面的遮罩层级必须是 `ScreenshotSupport.captureMaskLevel`(88)，其上的按钮/胶囊是
  `captureControlsLevel`(89)；禁止用 `statusBar` 系（24/25）——它们在菜单栏和 Dock 之下，
  切换瞬间那两条会突然变亮。（选区面板自身仍是 shielding 层级，不受此条约束。）
- 遮罩外观必须与选区完全一致，只能复用共享常量：暗度 `selectionDimBlack`、圆角/描边/光晕
  `CaptureRegionChrome`、相同的洞口形状；禁止方角、自定蓝色或另设暗度。
- 就地编辑器、滚动截图与录制的遮罩必须继续显示松手前的冻结截图（`backdropImage` /
  选区面板的 `frozenImage`），不能只盖一层半透明黑；滚动截图的洞内保持实时（页面要滚动）。
  会话结束或"编辑器 → 滚动/录制"切换时，必须先让下一层遮罩（同一张冻结帧）上屏，再撤上一层的窗口。
- 适用位置（改任一处都必须逐条核对本节）：`CaptureRegionGuide`、
  `ScreenshotEditorController.installInlineMask`、`ScrollingCapturePreview`、
  `QuickToolHUD`（滚动胶囊 / 倒计时）、`RecorderIndicator`。
- 根因与解决方案见 `docs/capture-handoff.md`。

## 4. 浮层与控件

- 浮层形态必须统一：录制胶囊、滚动控制条、标注浮动胶囊共用同一形状语言
  （圆角 `InlineToolbarStyle.pillRadius`、发丝线、视觉等价的投影）。
- 底色按角色固定：标注浮动胶囊为实心白（`InlineToolbarStyle.surface`，墨色内容）；
  录制 / 滚动胶囊与滚动预览卡为深灰（灰 0.12 / 0.94，浅色内容）。禁止给同类浮层另造形态，
  禁止预览卡用白底。
- 新增浮层前必须检查是否已有同类形态与层级可复用；禁止引入平行样式参数。
- 跨表面共享的常量必须放进共享类型（`InlineToolbarStyle`、`ScreenshotSupport` 等）并在使用处引用；
  单文件内部常量必须就近命名，禁止魔法数字。宽度算术与排版必须共用同一组常量，
  改一处必须同步自测断言。
- 一行禁止塞多组控件；错误信息必须独立成行。

## 5. 渲染与导出

- 标注与导出画面必须只通过 `ScreenshotRenderer` 绘制；禁止为标注另写一套绘制路径
  （选区面板、区域描边、胶囊等自身 UI 自绘，不属于此约束）。
- 屏幕所见必须等于导出所见：改渲染必须同时验证就地画布与导出文件。

## 6. 自测

- 新增功能或修复必须附断言，或在回复中说明为何无法自测并给出替代验证。
- 断言必须确定：依赖偏好的断言必须在 `EditorSelfTest.run()` 开头把偏好钉为默认值；
  禁止让断言依赖用户真实偏好。
- 自测大面积失败时必须按"先环境后代码"排查：核对二进制时间戳、失败项语义、偏好透传
  （cfprefsd），再判断是否回归。
- 禁止把自测结果当作视觉验收。

## 7. 验证工具（硬约束）

- 验证"松手交接"必须用录屏逐帧看：`screencapture -v` 能拍到选区与遮罩（含 shielding 层）。
  录完用 ffmpeg `signalstats` 逐帧量整屏亮度，相邻帧突变 > 2 即为异常；
  正常只应有"选区出现"一次变化，交接处不得出现变亮或变暗的中间帧。
  程序化触发交接用 `NEXTCAP_DEMO_REAL=1` + `NEXTCAP_SELECT_RECT=x,y,w,h`（滚动截图）
  或 `NEXTCAP_SELECT_CAPTURE=x,y,w,h`（普通截图）。
- 禁止用 osascript / System Events 发送按键（会触发 TCC 授权弹窗且按键不达）。
  键盘合成必须用应用内 CGEvent（见 `DebugHooks.typeKeys` / `NEXTCAP_DEMO_TEXT_KEYS`）。
- 点击优先 AXPress；合成点击对普通窗口不可靠，不得作为唯一证据。
- GUI 验证前必须 `pkill` 旧进程；需要时先 `caffeinate`。
- 像素类结论必须有证据：截图裁切（sips）、亮度统计（ffmpeg signalstats）、回读校验（ImageIO）
  至少其一；禁止只凭印象下结论。

## 8. 代码

- 注释只写"为什么"（不变量、反直觉、曾踩的坑）；禁止写"是什么"，禁止写变更叙事。
- 禁止为 IDE 便利修改代码或构建配置；开发体验问题用编辑器设置解决。
- 禁止向后兼容垫片（改名占位变量、re-export、`// removed` 注释）；确认无用即删。
- 禁止留下 TODO / FIXME 或半成品实现。

## 9. 文档

- 文档只描述现状，不留变更叙事；禁止写机器绝对路径。
- `README.md` 记录功能、开关、调试钩子与结构；本文件记录规范与约束；两份禁止互相抄写。

## 10. 环境约束

- 构建：仅装 Command Line Tools 时缺 SwiftUIMacros 插件，必须用 `build.sh`（已 pin macOS 26.5 SDK）；
  装完整 Xcode 时普通 `swift build` 亦可。
- 界面验证需要屏幕录制（SCK）与辅助功能（AX）权限，按运行机器授权，不属于代码规范。

## 11. 版本记录与发版

- 版本号的唯一来源是 git tag（`v0.2.0`）。app 内版本在打包时由 tag 派生写入 `Info.plist`，
  禁止在源码里手填版本号；`package.sh` 里的 `0.1.0` 只是无 tag 的本地构建兜底。
- `release/v<版本>.md`：开发过程的改动记录，中文正文，按 `Added` / `Changed` / `Fixed` 分类组织，
  无该类的实际改动时省略整节，禁止为凑结构写空内容；读者是代理。文件名必须与 tag 同名
  （tag `v0.2.0` → `release/v0.2.0.md`）。
- `CHANGELOG.log`：仓库根，英文正文，同一组三节，读者是 Release 页面的用户。
  内容必须由对应的 `release/v<版本>.md` 取舍、简化而来，禁止逐条搬运，禁止与其独立手写。
  新版本段落必须置于文件最上方。
- `CHANGELOG.log` 的版本标题必须独立成行且与 tag 完全一致（`## v0.2.0`，其后只允许空格、日期或换行）；
  段内禁止出现其他 `## ` 标题。CI 以 `## <tag>` 为唯一锚点切段；切不到时只告警并回退到
  GitHub 按提交自动生成的发布说明，不阻断发版，但正常发版仍必须补齐该段落。
- 发版顺序：更新 `release/v<版本>.md` → 归纳进 `CHANGELOG.log` → 提交 → 打 tag → 推 tag。
  `CHANGELOG.log` 的提交必须早于 tag，否则 tag 指向的提交里没有该版本的发布说明。
