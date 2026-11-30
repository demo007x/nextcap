<div align="center">

**中文** · [English](README.md)

# ⛳️ NextCap

**一个菜单栏图标，装下截图、滚动长图与 GIF 录制的独立 macOS 工具**

框选 → 标注 → 复制，一气呵成；长网页能滚动拼接，动效演示能录成无限循环 GIF。
纯 AppKit + SwiftUI，零第三方依赖，离线可用。

[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-black?logo=apple&logoColor=white)](#-快速开始)
[![Arch](https://img.shields.io/badge/arch-arm64%20%2B%20x86__64-orange?logo=apple&logoColor=white)](#-快速开始)
[![Swift](https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white)](Package.swift)
[![Dependencies](https://img.shields.io/badge/dependencies-0-success)](#-项目结构)
[![i18n](https://img.shields.io/badge/languages-15-lightgrey)](#-功能)
[![Tests](https://img.shields.io/badge/selftest-passing-brightgreen?logo=githubactions&logoColor=white)](#-测试)
[![License](https://img.shields.io/badge/license-GPL--3.0--or--later-green)](#-许可)

<img src="docs/assets/editor-inline-arrow.png" alt="NextCap 就地标注:框选后选区钉在原地,胶囊工具条贴边悬浮" width="720"/>

*框选完成，选区钉在原地——15 种标注工具、颜色粗细样式就地可调，✓ 一键复制。*

</div>

---

## 🤔 为什么做 NextCap

市面上的截图工具要么塞满订阅制功能，要么长图、GIF、标注各收一份钱。NextCap 把三件最高频的事做进一个免费的菜单栏图标：

- **快**：冻结屏幕 → 框选 → 松手即标注，不用等任何窗口弹起
- **全**：长图拼接、GIF 录制、OCR、贴图、15 语言界面，全在本地完成
- **轻**：单文件可执行程序，零依赖、零订阅、零遥测

> NextCap 从 [vorssaint-utils](https://github.com/vorssaint/vorssaint-utils) 的截图核心（约 17,500 行）抽离而来，剥离了十余个功能模块的耦合，作为独立单功能应用继续开发。

## ✨ 功能

| | 功能 | 一句话 |
|---|---|---|
| 📸 | **区域截图** | 冻结屏幕 → 框选，窗口吸附高亮、像素放大镜、取色 |
| 🪟 | **窗口 / 全屏截图** | 点击窗口捕获其自身缓冲，圆角完整、不串入邻窗 |
| 🧵 | **滚动截图** | 自动/手动滚动，逐帧对比拼接成长图，向上向下都支持 |
| 🎥 | **录制 GIF** | 框选区域，倒计时后录制，裁剪后导出无限循环 GIF（≤60 秒） |
| 🖍️ | **就地标注** | 框选后选区钉在原地，胶囊工具条贴边悬浮，标注完成直接复制 |
| ✏️ | **编辑标注** | 箭头、形状、画笔、文字、马赛克/模糊、裁剪、水印、背景 |
| 📌 | **贴图 / 历史** | 贴图（Pin）、快速预览、最近截图历史窗口 |
| 🔗 | **分享** | 复制到剪贴板、保存文件、系统分享面板 |
| 🔍 | **OCR 文字识别** | 离线 Vision 识别 + 二维码检测 |
| ⌨️ | **全局快捷键** | Carbon 注册，可在设置页内录制自定义 |
| 🌐 | **多语言** | 15 种语言界面，离线字符串表 |

<details open>
<summary><strong>🖍️ 就地标注——默认主路径</strong></summary>

- 胶囊工具条：撤销 / 15 种标注工具 / 溢出菜单（存储、贴图、分享）/「录制」「滚动截图」一键切换（复用当前选区）/ ✕ 取消 / ✓ 复制完成
- 上下文选项行：颜色、粗细、样式；选区贴近屏幕底部时工具条自动移到上方
- 开启自动拷贝/自动存储时仍先执行动作并弹短暂确认浮窗；事后重编（贴图右键编辑、编辑最新截屏、剪贴板/文件导入）走完整编辑窗口

</details>

<details>
<summary><strong>🧵 滚动截图——长网页一屏收下</strong></summary>

- 逐帧对比拼接，固定页头/底栏自动去重；匹配短暂失效会重锚继续
- 滚动中选区左侧实时预览拼接进度，深色控制胶囊显示已拼接高度
- 完成后长图在屏幕中央打开编辑卡：卡内滚动、捏合缩放、缩放条、空格/中键平移

</details>

<details>
<summary><strong>🎥 GIF 录制——动效演示直接成片</strong></summary>

- 框选后 3 秒倒计时开录（可取消），选区描边保留、点击穿透
- 暂停/继续、重新开始、停止、删除悬浮胶囊；暂停的时间不计入成片
- 预览编辑器：拖首尾裁剪，尺寸（540/800/1200）× 流畅度（8/12/15 fps），导出无限循环 GIF
- 临时 mp4 即用即删，不录声音、不导出视频、开始前检查磁盘余量

</details>

<div align="center">

| 浅色 | 深色 |
|---|---|
| ![设置窗口·浅色](docs/assets/settings-light.png) | ![设置窗口·深色](docs/assets/settings-dark.png) |

*原生系统设置风格的偏好窗口，五分类侧边栏，跟随系统外观。*

</div>

## 🚀 快速开始

**下载安装**

1. 从 [Releases](https://github.com/demo007x/nextcap/releases) 下载最新的 `NextCap-<版本>-universal.dmg`
2. 打开 dmg，把 NextCap 拖进 Applications
3. 应用为 ad-hoc 签名、未做公证，首次启动会被 Gatekeeper 拦下：在 Applications 里**右键点图标 → 打开**，或执行
   `xattr -dr com.apple.quarantine /Applications/NextCap.app`

**从源码构建**：macOS 14+ · Apple Silicon 与 Intel（产通用二进制）· Xcode Command Line Tools

```sh
git clone https://github.com/demo007x/nextcap.git
cd NextCap
./build.sh             # debug
./build.sh -c release  # release
.build/debug/NextCap
```

启动后常驻菜单栏，点图标即可开始；首次截图时系统会请求屏幕录制权限。

> `build.sh` 默认同时编译 `arm64` 与 `x86_64` 并链接成通用二进制；传 `--arch` 可指定单一架构。脚本显式指定 SDK：CLT-only 环境配新版 SDK 时缺少 SwiftUI 宏插件（`SwiftUIMacros`），脚本已规避。装有完整 Xcode 时也可直接 `swift build`。

## 🧪 测试

```sh
./selftest.sh   # 无头自测,结果写入 .build/selftest/selftest_results.log
```

覆盖就地工具条实测布局（真实排版坐标）、快捷键切换、撤销/重做、就地导出逐像素等于原图等核心路径；自测运行在临时 HOME 中，不触碰用户偏好与剪贴板。

<details>
<summary><strong>🪝 调试钩子（环境变量，<code>Support/DebugHooks.swift</code>）</strong></summary>

编辑器 / 选区：

| 变量 | 作用 |
|---|---|
| `NEXTCAP_SELFTEST=1` | 运行自测并退出（自动在临时 HOME 里重启自身） |
| `NEXTCAP_DEMO_INLINE=1` | 用合成截图打开就地编辑器 |
| `NEXTCAP_DEMO_WINDOWED=1` | 打开完整编辑窗口 |
| `NEXTCAP_DEMO_POS=bottom` | 选区贴近屏幕底部（验证工具条翻到上方） |
| `NEXTCAP_DEMO_REGION=x,y,w,h` | 指定选区（Cocoa 全局坐标） |
| `NEXTCAP_DEMO_TOOL=arrow,text,…` | 预选工具（可多个） |
| `NEXTCAP_DEMO_TEXT=x,y,文字` | 画布上建文字标注并进入编辑；`_COMMIT=1` 直接提交，`_KEYS=1` 合成按键输入 |
| `NEXTCAP_SELECT_RECT=x,y,w,h` | 配合 `NEXTCAP_DEMO_REAL`：程序化确认为滚动截图，验证松手交接 |
| `NEXTCAP_SELECT_CAPTURE=x,y,w,h` | 同上，按普通截图确认 |
| `NEXTCAP_DEMO_REAL=1` | 打开真实框选面板（完整编排路径）；`NEXTCAP_DEMO_REAL_TOOL=recording\|scrolling` 预选工具 |

窗口 / 设置：

| 变量 | 作用 |
|---|---|
| `NEXTCAP_SNAPSHOT=/path/x.png` | 离屏渲染窗口到 PNG 后退出——熄屏/锁屏时也能出图 |
| `NEXTCAP_OPEN_SETTINGS=1` | 打开设置窗口 |
| `NEXTCAP_OPEN_SETTINGS_TAB=shortcuts\|save\|editor\|share` | 只打开指定分类 |
| `NEXTCAP_SNAPSHOT_SETTINGS=/path/x.png` | 离屏渲染设置窗口（`_TAB` 选页、`_DARK=1` 强制深色） |
| `NEXTCAP_OPEN_RECENT=1` | 打开最近捕捉窗口 |

录制探针：

| 变量 | 作用 |
|---|---|
| `NEXTCAP_RECORD_AUTOEXPORT=/path/x.gif` | 真实录制结束后直接导出（无头校验画质） |
| `NEXTCAP_GUIDE_PROBE=1` | 单独显示录制区域描边 |
| `NEXTCAP_RECORD_PROBE=1` | 自建动态窗口 → 真实采集 → 导出 GIF → 回读校验 |

滚动探针：

| 变量 | 作用 |
|---|---|
| `NEXTCAP_SCROLL_PROBE=down\|up\|up-header` | 真实流程向下/向上拼接并逐像素校验，输出 `RESULT MATCH` |
| `NEXTCAP_SCROLL_PROBE_PREVIEW=1` / `_EDITOR=1` | 配合探针截取滚动预览 / 完成后编辑卡 |
| `NEXTCAP_SCROLL_PROBE_WHEEL=1` / `_PAN=middle\|space` / `_SLIDER=1` | 校验滚轮、画布平移、缩放滑块 |

合成截图带 `synthetic` 标记，永远不会写进最近捕捉历史。

</details>

## 🔐 权限

| 权限 | 用途 |
|---|---|
| 🖥️ 屏幕录制 | 首次截图时系统弹窗申请 |
| ♿ 辅助功能（可选） | 窗口吸附确认与滚动截图的键盘滚动 |

## 📁 项目结构

```
Sources/NextCap/
├── App/            菜单栏入口（MenuBarExtra + Settings）
├── Core/           快捷键角色表、偏好键、本地化（15 语言全量字符串）
├── Services/       采集引擎、区域选择、滚动拼接、编辑器、渲染、分享、OCR、录屏/GIF 导出
├── UI/             编辑器视图、系统风格设置窗口、历史窗口
└── Support/        自测、调试钩子与探针
```

| 文档 | 内容 |
|---|---|
| `AGENTS.md` | 开发规范与硬约束 |
| `docs/capture-handoff.md` | 捕获交接闪屏：问题、原因、解决方案 |

## 🗺 设计边界

刻意不做的事，也是这个项目的取舍：

- 不做音频录制与视频导出——录屏只保留 GIF 这一个出口
- 不做云端同步、账号体系与订阅
- 不内置取色器独立工具、灵动岛与文件暂存架（相关调用点已替换为等价降级实现）

## 🤝 贡献

Issue 与 PR 都欢迎。动手前请先读 [AGENTS.md](AGENTS.md)——它规定了构建验收（`./build.sh` + `./selftest.sh`）、界面交接不闪屏等硬约束；UI 变更需要真机确认。

## 📄 许可

[GPL-3.0-or-later](LICENSE)，与上游一致。截图功能原始实现版权归 [Vorssaint](https://github.com/vorssaint/vorssaint-utils) 所有；本项目的适配与裁剪部分同样以 GPL-3.0 发布。

<div align="center">

**如果 NextCap 帮你省了时间，欢迎点一个 Star ⭐️**

</div>
