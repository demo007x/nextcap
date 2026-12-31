<div align="center">

# ⛳️ NextCap

**一个菜单栏图标，装下截图、滚动长图与屏幕录制**

框选 → 标注 → 复制，一气呵成；长网页能滚动拼接，动效演示能录成无限循环 GIF 或 MP4 视频。
纯 AppKit + SwiftUI，零第三方依赖，离线可用。

[安装](#-安装) · [功能](#-功能) · [测试](#-测试) · [更新日志](CHANGELOG.log) · [许可](#-许可)

[![Release](https://img.shields.io/github/v/release/demo007x/nextcap?label=release&color=4c8dff)](https://github.com/demo007x/nextcap/releases)
[![Downloads](https://img.shields.io/github/downloads/demo007x/nextcap/total?label=downloads&color=4c8dff)](https://github.com/demo007x/nextcap/releases)
[![Build](https://github.com/demo007x/nextcap/actions/workflows/build.yml/badge.svg)](https://github.com/demo007x/nextcap/actions/workflows/build.yml)
[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20arm64%20%2B%20x86__64-black?logo=apple&logoColor=white)](#-安装)
[![License](https://img.shields.io/badge/license-GPL--3.0--or--later-green)](LICENSE)
[![Stars](https://img.shields.io/github/stars/demo007x/nextcap?label=stars&color=4c8dff)](https://github.com/demo007x/nextcap/stargazers)

**中文** · [English](README.md)

<img src="docs/assets/editor-window.png" alt="NextCap 编辑器：左侧工具栏、中间画布、底部颜色粗细与背景选项"/>

*完整编辑器——左侧工具栏、中间画布、底部选项行。标注与导出文件由同一个渲染器绘制。*

</div>

---

## 🤔 为什么做 NextCap

市面上的截图工具要么塞满订阅制功能，要么长图、GIF、标注各收一份钱。NextCap 把三件最高频的事做进一个免费的菜单栏图标：

- **快**：冻结屏幕 → 框选 → 松手即标注，不用等任何窗口弹起
- **全**：长图拼接、录屏并导出 GIF/MP4、OCR、贴图、15 语言界面，全在本地完成
- **轻**：单文件可执行程序，零依赖、零订阅、零遥测

> NextCap 从 [vorssaint-utils](https://github.com/vorssaint/vorssaint-utils) 的截图核心（约 17,500 行）抽离而来，剥离了十余个功能模块的耦合，作为独立单功能应用继续开发。

## ✨ 功能

### 采集

- **区域截图。** 冻结屏幕后框选，支持窗口吸附高亮、鼠标处像素放大镜与取色。
- **窗口 / 全屏截图。** 窗口读取自身缓冲，圆角完整，不串入邻窗。
- **重复上次选区。** 菜单栏一步按上次区域出图并打开就地编辑器，直接开始标注。
- **离线 OCR。** 用 Vision 在本地识别文字与二维码。

### 标注与编辑

- **就地标注。** 松手后选区钉在原地，胶囊工具条贴边悬浮：15 种工具，颜色 / 粗细 / 样式就地可调，✓ 一键复制；也能一键切到录制或滚动截图，复用当前选区。
- **吸管取色。** 颜色行末的吸管从截图里取色：光标旁像素放大镜给出 HEX / RGB 读数，拖动连续预览、松开落色并留在取色模式，`C` 复制 HEX、`⇧C` 复制 `rgb(...)`，`Esc` 或右键退出；取到的颜色存为自定义色点。
- **选词与平移。** 选中工具下点按或拖动识别出的文字可选中词，`⌘C` 复制文字而不是图片；拖动空白处平移画布，缩放后直接拖动即平移，按住 `⌥` 拖动文字仍可跨词选择；`1` 按钮回到 100%（`⌘1`），选中工具时二级行内直接带缩放滑块；拖动就地选区的任意一条边或角可实时调整选区大小（四边各自伸缩、不越出屏幕），选中工具下拖动画布空白处可在冻结画面上平移整个选区，松手后按新范围重新裁切（标注随内容平移并随新宽度重排）。
- **完整编辑器。** 箭头、形状、画笔、文字、马赛克与模糊、裁剪、水印、背景，带撤销 / 重做与工具快捷键。
- **贴图与历史。** 截图可贴在图钉窗口常驻，也可从历史里重新打开最近任何一张；专门的快捷键可从本地选择一张常见图片（PNG / JPEG / HEIC / TIFF / GIF / BMP / WebP）在完整编辑器里打开。

### 滚动与录制

- **滚动截图。** 自动或手动滚动，逐帧对比拼成长图，固定页头页脚自动去重，选区左侧实时显示已拼接高度；匹配短暂失效会重新锚定继续，而不是中断。
- **GIF 录制。** 倒计时后开录，可暂停 / 继续（暂停时间不计入成片），拖首尾裁剪，选尺寸（540 / 800 / 1200）与流畅度（8 / 12 / 15 fps），导出无限循环 GIF；临时 mp4 用完即删。
- **一次录制，两种导出。** 录完在编辑器里切换 GIF 或 MP4 再保存；录制不包含声音。

### 分享与系统集成

- **分享。** 复制到剪贴板、保存文件，或交给系统分享面板。
- **全局快捷键。** Carbon 注册，可在设置页内录制自定义。
- **15 种语言。** 全量离线字符串表。

<div align="center">

| 浅色 | 深色 |
|---|---|
| ![设置窗口·浅色](docs/assets/settings-light.png) | ![设置窗口·深色](docs/assets/settings-dark.png) |

*原生系统设置风格的偏好窗口，四分类侧边栏，跟随系统外观。*

</div>

## 📥 安装

1. 从 [Releases](https://github.com/demo007x/nextcap/releases/latest) 下载最新的 `NextCap-<版本>-universal.dmg`
2. 打开 dmg，把 NextCap 拖进 Applications
3. 启动后点菜单栏图标即可开始

应用为 ad-hoc 签名、未做公证，首次启动会被 Gatekeeper 拦下：**右键点 Applications 里的图标 → 打开**，或执行：

```sh
xattr -dr com.apple.quarantine /Applications/NextCap.app
```

**环境要求**：macOS 14 Sonoma 或更新，Apple Silicon 或 Intel。

## 🔨 从源码构建

```sh
git clone https://github.com/demo007x/nextcap.git
cd NextCap
./build.sh             # debug
./build.sh -c release  # release
.build/debug/NextCap
```

只需要 Xcode Command Line Tools。

> `build.sh` 默认同时编译 `arm64` 与 `x86_64` 并链接成通用二进制；传 `--arch` 可指定单一架构。脚本显式指定 SDK：CLT-only 环境配新版 SDK 时缺少 SwiftUI 宏插件（`SwiftUIMacros`），脚本已规避。装有完整 Xcode 时也可直接 `swift build`。

## 🧪 测试

```sh
./selftest.sh   # 无头自测，结果写入 .build/selftest/selftest_results.log
```

覆盖就地工具条实测布局（真实排版坐标）、快捷键切换、撤销 / 重做、就地导出逐像素等于原图等核心路径。自测运行在临时 HOME 中，不触碰用户偏好与剪贴板。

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
| `NEXTCAP_SNAPSHOT=/path/x.png` | 离屏渲染窗口到 PNG 后退出——熄屏 / 锁屏时也能出图 |
| `NEXTCAP_OPEN_SETTINGS=1` | 打开设置窗口 |
| `NEXTCAP_OPEN_SETTINGS_TAB=shortcuts\|save\|editor` | 只打开指定分类 |
| `NEXTCAP_SNAPSHOT_SETTINGS=/path/x.png` | 显示设置窗口、等首次绘制后渲染到文件并退出——需要可用显示器（`_TAB` 选页、`_DARK=1` 强制深色） |
| `NEXTCAP_OPEN_RECENT=1` | 打开最近捕捉窗口 |

录制探针：

| 变量 | 作用 |
|---|---|
| `NEXTCAP_RECORD_AUTOEXPORT=/path/x.gif\|mp4` | 真实录制结束后直接导出（无头校验画质） |
| `NEXTCAP_GUIDE_PROBE=1` | 单独显示录制区域描边 |
| `NEXTCAP_RECORD_PROBE=1` | 自建动态窗口 → 真实采集 → 导出 GIF 与 MP4 → 回读校验 |

滚动探针：

| 变量 | 作用 |
|---|---|
| `NEXTCAP_SCROLL_PROBE=down\|up\|up-header` | 真实流程向下 / 向上拼接并逐像素校验，输出 `RESULT MATCH` |
| `NEXTCAP_SCROLL_PROBE_PREVIEW=1` / `_EDITOR=1` | 配合探针截取滚动预览 / 完成后编辑卡 |
| `NEXTCAP_SCROLL_PROBE_WHEEL=1` / `_PAN=middle\|space` / `_SLIDER=1` | 校验滚轮、画布平移、缩放滑块 |

合成截图带 `synthetic` 标记，永远不会写进最近捕捉历史。

</details>

## 🔐 隐私

NextCap 完全离线：没有账号、没有分析、没有遥测，也没有任何网络请求。截图、OCR、滚动拼接全部在这台 Mac 上完成。

## 🔒 权限

| 权限 | 用途 |
|---|---|
| 🖥️ 屏幕录制 | 首次截图时系统弹窗申请 |
| ♿ 辅助功能（可选） | 窗口吸附确认与滚动截图的键盘滚动 |

## 🗑 卸载

在菜单栏退出 NextCap，从 Applications 拖进废纸篓。想连数据一起清掉：

```sh
rm -rf ~/Library/Application\ Support/com.nextcap.app
```

## 📁 项目结构

```
Sources/NextCap/
├── App/            菜单栏入口（MenuBarExtra + Settings）
├── Core/           快捷键角色表、偏好键、本地化（15 语言全量字符串）
├── Services/       采集引擎、区域选择、滚动拼接、编辑器、渲染、分享、OCR、录屏、GIF/视频导出
├── UI/             编辑器视图、系统风格设置窗口、历史窗口
└── Support/        自测、调试钩子与探针
```

## 🗺 设计边界

刻意不做的事，也是这个项目的取舍：

- 不做音频录制——录屏只输出视频，可选无限循环 GIF 或 MP4
- 不做云端同步、账号体系与订阅
- 不内置取色器独立工具、灵动岛与文件暂存架（相关调用点已替换为等价降级实现）

## 📚 文档

| 文档 | 内容 |
|---|---|
| `README.md` / `README.zh-CN.md` | 英文 / 中文使用说明 |
| `AGENTS.md` | 开发规范与硬约束 |
| `docs/capture-handoff.md` | 捕获交接闪屏：问题、原因、解决方案 |
| `CHANGELOG.log` | 每个版本的说明；GitHub Release 正文从这里切出 |
| `release/` | 每个版本的开发过程记录 |

## 🤝 贡献

Issue 与 PR 都欢迎。动手前请先读 [AGENTS.md](AGENTS.md)——它规定了构建验收（`./build.sh` + `./selftest.sh`）、界面交接不闪屏等硬约束；UI 变更需要真机确认。

## 🙏 致谢

截图核心最初是 [Vorssaint](https://github.com/vorssaint) 的 [vorssaint-utils](https://github.com/vorssaint/vorssaint-utils) 的一部分，按同一许可复用至此。

## 📄 许可

[GPL-3.0-or-later](LICENSE)。截图功能原始实现版权归 Vorssaint 所有；本项目的适配与裁剪部分同样以 GPL-3.0 发布。

<div align="center">

**如果 NextCap 帮你省了时间，欢迎点一个 Star ⭐️**

</div>
