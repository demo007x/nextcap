<div align="center">

# ⛳️ NextCap

**一个菜单栏图标，装下截图、滚动长图与 GIF 录制的独立 macOS 工具**

从 [vorssaint-utils](https://github.com/vorssaint/vorssaint-utils) 的 Swift 工具集中抽离截图（Screenshot）与滚动截图（Scrolling Capture）核心，剥离十余个功能模块的耦合，保留约 17,500 行截图主干的单功能应用。

[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-black?logo=apple&logoColor=white)](#构建)
[![Arch](https://img.shields.io/badge/arch-Apple%20Silicon-orange?logo=arm&logoColor=white)](#构建)
[![Swift](https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white)](Package.swift)
[![UI](https://img.shields.io/badge/UI-AppKit%20%2B%20SwiftUI-blue)](#结构)
[![Dependencies](https://img.shields.io/badge/dependencies-0-success)](#结构)
[![i18n](https://img.shields.io/badge/languages-15-lightgrey)](#-功能)
[![License](https://img.shields.io/badge/license-GPL--3.0--or--later-green)](#-许可)

</div>

---

## ✨ 功能

| | 功能 | 一句话 |
|---|---|---|
| 📸 | **区域截图** | 冻结屏幕 → 框选，支持窗口吸附高亮、像素放大镜、取色 |
| 🪟 | **窗口 / 全屏截图** | 点击窗口捕获其自身缓冲，圆角完整、不串入邻窗 |
| 🧵 | **滚动截图** | 自动/手动滚动，逐帧对比拼接成长图，向上向下都支持 |
| 🎥 | **录制 GIF** | 框选区域，倒计时后录制，裁剪后导出无限循环 GIF（≤60 秒） |
| 🖍️ | **就地标注** | 框选后选区钉在原地，胶囊工具条贴边悬浮，标注完成直接复制 |
| ✏️ | **编辑标注** | 箭头、形状、画笔、文字、马赛克/模糊、裁剪、水印、背景 |
| 📌 | **贴图 / 历史** | 贴图（Pin）、快速预览、最近截图历史窗口 |
| 🔗 | **分享** | 复制到剪贴板、保存文件、系统分享面板 |
| 🔍 | **OCR 文字识别** | 离线 Vision 识别 + 二维码检测 |
| ⌨️ | **全局快捷键** | Carbon 注册，可在设置页内录制自定义 |
| ⚙️ | **原生设置窗口** | 对齐 macOS 系统设置风格，侧边栏五分类 |
| 🌐 | **多语言** | 沿用原项目全部 15 种语言的字符串表 |

### 就地标注

- 胶囊工具条：撤销 / 15 种标注工具 / 溢出菜单（存储、贴图、分享）/「录制」「滚动截图」一键切换（复用当前选区，放弃当前截图）/ ✕ 取消 / ✓ 复制完成
- 上下文选项行：颜色、粗细、样式；选区贴近屏幕底部时工具条自动移到上方
- 这是默认动作"无"与"编辑"时的主路径；开启自动拷贝/自动存储时仍先执行动作并弹短暂确认浮窗
- 事后重编（贴图右键编辑、编辑最新截屏、最近捕捉、剪贴板/文件导入）走完整编辑窗口

### 滚动截图

- 逐帧对比拼接，带固定页头/底栏去重；匹配短暂失效会自动重锚继续
- 滚动中选区左侧固定尺寸预览（宽固定、高同选区，随拼接实时更新）
- 控制条为与录制胶囊同款外观的深色小胶囊：区域图标 + 已拼接高度 + ✕/完成，无说明文案
- 位置在选区下方居中：下方没空间翻到上方、再不行收进内侧（同一规则）；指针恰好压住时退回顶部
- 选区吞点击只放行滚轮，Esc 随时取消
- 完成后选区关闭、整屏遮罩保留（无亮洞），长图以页面原宽（不超过屏宽 46%）在屏幕中央打开编辑卡（每次同一位置）
- 编辑卡：超长部分卡内滚动、可捏合缩放；右下角 −/滑块/百分比/+/适配 缩放条（滑块连续，−/+ 每次 5%）；空格+拖动或中键拖动平移画布，工具条随卡

### 录制 GIF

- 入口：菜栏「屏幕录制」或选区工具条录制模式
- 框选区域后 3 秒倒计时再开录（倒计时中可 Esc 取消），录制上限 60 秒，开始前检查磁盘余量
- 选区描边保留、点击穿透；选区下方居中悬浮胶囊（位置规则同滚动截图）带计时与 暂停/继续、重新开始、停止、删除 四个控制；暂停的时间不计入成片；Esc = 停止
- 完成后打开预览编辑器：循环播放所选片段、拖首尾裁剪、尺寸（小/中/大长边 540/800/1200，默认大、不放大，编辑器里直接显示实际输出尺寸）× 流畅度（8/12/15 fps），导出为无限循环 GIF
- mp4 只是临时中间文件：关窗/退出立即删除，下次开录前再扫一遍残留；不录声音、不导出视频

### 设置窗口

- 侧边栏五分类：通用 / 快捷键 / 保存 / 编辑工具 / 临时链接，分类互不重叠、无重复项
- 配色、间距、卡片布局对齐 macOS 系统设置（白底页面 + 近白 16pt 圆角卡、行内说明文字、右对齐开关）
- 覆盖原版全部偏好项：快捷键、自动拷贝、存储位置与文件名模式、隐藏自身窗口、延迟、编辑工具快捷键排序（1–9）、临时链接与隐私

> 原项目的录屏只保留「录制 GIF」这一子集（预览 + 首尾裁剪 + 导出参数）；音频、视频导出、自动缩放、模糊遮挡、文字标注与指针轨迹不在范围内。取色器（独立工具）、灵动岛、文件暂存架同样不在范围内；相关调用点已替换为等价的降级实现（见 `Sources/NextCap/Support/`）。

## 🛠 构建

需要 **Apple Silicon + macOS 14+** 与 Xcode Command Line Tools：

```sh
./build.sh             # debug
./build.sh -c release  # release
./selftest.sh          # 对 debug 产物跑自测（先 ./build.sh）
.build/debug/NextCap
```

`build.sh` 会显式指定 macOS 26.5 SDK：CLT-only 环境配 macOS 27 SDK 时缺少 SwiftUI 宏插件（`SwiftUIMacros`），旧 SDK 不受影响。装有完整 Xcode 时可直接 `swift build`。

脚本以**退出码**报告成败（swift 的诊断输出带色码，grep `: error:` 会漏报顶层解析错误，退出码是唯一可信的信号），成功后打印产物路径、时间戳和大小；若仍有源文件比二进制新会给出警告——验收任何 UI 改动前先核对这行时间戳。

## 🧪 自测

`./selftest.sh` 运行无头自测（`Support/EditorSelfTest.swift`），结果写 `.build/selftest/selftest_results.log`，逐项 `[PASS]/[FAIL]`，覆盖：

- 就地工具条的**实测布局**（读取真实排版出的坐标）：窄选区/宽选区/贴底翻转 × 每个工具状态下，画布精确覆盖选区、✕✓ 完整、二级胶囊不越界不重叠
- 数字键 1–9 切工具、撤销/重做/删除、Esc 分级取消、回车=复制并关窗
- 就地导出**逐像素等于原图**（不受背景/圆角设置影响）
- 就地关闭请求直接放行（不弹确认）；贴图「编辑」与导入图片走完整编辑窗口

自测在一个临时 HOME 里运行，不触碰用户偏好、最近捕捉与复制文件，结束后还原剪贴板。

## 🪝 调试钩子

调试钩子均由环境变量触发（`Support/DebugHooks.swift`）：

<details>
<summary><strong>编辑器 / 选区</strong></summary>

| 变量 | 作用 |
|---|---|
| `NEXTCAP_SELFTEST=1` | 运行自测并退出（自动在临时 HOME 里重启自身） |
| `NEXTCAP_DEMO_INLINE=1` | 用合成截图打开就地编辑器 |
| `NEXTCAP_DEMO_WINDOWED=1` | 打开完整编辑窗口 |
| `NEXTCAP_DEMO_POS=bottom` | 选区贴近屏幕底部（验证工具条翻到上方） |
| `NEXTCAP_DEMO_REGION=x,y,w,h` | 指定选区（Cocoa 全局坐标） |
| `NEXTCAP_DEMO_TOOL=arrow,text,…` | 预选工具（可多个） |
| `NEXTCAP_DEMO_TEXT=x,y,文字` | 在画布点上建一段文字标注并进入编辑（检查输入框宽度/换行/边界）；`_COMMIT=1` 直接提交，`_KEYS=1` 合成 Shift+回车→输入→回车 |
| `NEXTCAP_SELECT_RECT=x,y,w,h` | 配合 `NEXTCAP_DEMO_REAL`：把当前选区按给定矩形程序化确认为滚动截图（走真实 finish 路径），用于逐帧录制验证松手交接 |
| `NEXTCAP_SELECT_CAPTURE=x,y,w,h` | 同上，但按普通截图确认（进入就地编辑器），用于对照验证截图松手交接 |
| `NEXTCAP_DEMO_REAL=1` | 打开**真实**框选面板（完整编排路径，可配合 CGEvent 脚本做端到端）；`NEXTCAP_DEMO_REAL_TOOL=recording\|scrolling` 预选工具 |

</details>

<details>
<summary><strong>窗口 / 截图</strong></summary>

| 变量 | 作用 |
|---|---|
| `NEXTCAP_SNAPSHOT=/path/x.png` | 离屏渲染窗口到 PNG 后退出——**熄屏/锁屏时也能出图** |
| `NEXTCAP_OPEN_SETTINGS=1` | 打开设置窗口（侧边栏五分类，级联排开） |
| `NEXTCAP_OPEN_SETTINGS_TAB=shortcuts\|save\|editor\|share` | 只打开指定分类的设置窗口（配合 CGEvent 脚本验证滚轮/点击） |
| `NEXTCAP_SNAPSHOT_SETTINGS=/path/x.png` | 离屏渲染设置窗口到 PNG 后退出（锁屏/熄屏可用）；`_TAB=shortcuts\|save\|editor\|share` 选页，`_DARK=1` 强制深色 |
| `NEXTCAP_OPEN_RECENT=1` | 打开最近捕捉窗口 |

</details>

<details>
<summary><strong>录制探针</strong></summary>

| 变量 | 作用 |
|---|---|
| `NEXTCAP_RECORD_AUTOEXPORT=/path/x.gif` | 真实录制结束后不弹保存面板，按编辑器当前设置直接导出（无头校验画质） |
| `NEXTCAP_GUIDE_PROBE=1` | 单独显示录制区域描边（检查遮罩与描边观感） |
| `NEXTCAP_RECORD_PROBE=1` | 自建动态窗口 → 真实采集/写入 → 按 0.2–2.0s 导出 GIF → 回读校验帧数、循环、尺寸与画面变化 |

</details>

<details>
<summary><strong>滚动探针</strong></summary>

| 变量 | 作用 |
|---|---|
| `NEXTCAP_SCROLL_PROBE=down\|up\|up-header` | 自建长页窗口，用真实滚动截图流程向下/向上拼接并逐像素校验，输出 `RESULT MATCH` 后退出 |
| `NEXTCAP_SCROLL_PROBE_PREVIEW=1` | 配合探针：滚动中截屏到 `/tmp/probe-preview-*.png`（检查实时预览卡） |
| `NEXTCAP_SCROLL_PROBE_EDITOR=1` | 配合探针：完成后打开编辑卡并截屏到 `/tmp/probe-inline-*.png` |
| `NEXTCAP_SCROLL_PROBE_WHEEL=1` / `_WHEEL_WINDOWED=1` | 配合探针：向卡片 / 完整窗口发一枚合成滚轮并校验滚动生效 |
| `NEXTCAP_SCROLL_PROBE_PAN=middle\|space` | 配合探针：用合成中键拖动 / 空格+左键拖动校验画布平移 |
| `NEXTCAP_SCROLL_PROBE_SLIDER=1` | 配合探针：点滑块中段打印百分比、再步进一次，校验滑块连续与 −/+ 5% 步进 |

</details>

合成截图带 `synthetic` 标记，永远不会写进最近捕捉历史。

## 🔐 权限

| 权限 | 用途 |
|---|---|
| 🖥️ 屏幕录制 | 首次截图时系统弹窗申请 |
| ♿ 辅助功能（可选） | 用于吸附窗口确认与滚动截图的键盘滚动 |

## 📁 结构

```
Sources/NextCap/
├── App/            菜单栏入口（MenuBarExtra + Settings）
├── Core/           快捷键角色表、偏好键、本地化（含 15 语言全量字符串）
├── Services/       采集引擎、区域选择、滚动拼接、编辑器、渲染、分享、OCR、录屏/GIF 导出（Recorder/）
├── UI/             编辑器视图、系统风格设置窗口（侧边栏五分类）、历史窗口
└── Support/        自测、调试钩子与探针（含被剥离功能的等价桩）
```

| 文档 | 内容 |
|---|---|
| `README.md` | 功能与调试钩子 |
| `AGENTS.md` | 开发规范与硬约束 |
| `docs/capture-handoff.md` | 捕获交接闪屏：问题、原因、解决方案 |

## 📄 许可

GPL-3.0-or-later，与上游一致。截图功能原始实现版权归 Vorssaint 所有；本项目的适配与裁剪部分同样以 GPL-3.0 发布。
