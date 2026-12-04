# Debug Session: inline-scroll-wheel

- **Status**: [OPEN]
- **progress_status**: collecting
- **Issue**: 从就地编辑器浮动胶囊进入滚动截图后，选框内真实滚轮不能滚动下方页面；菜单栏直接进入滚动截图正常。
- **Evidence Source**: HTTP Debug Server
- **Evidence Directory**: /tmp/nextcap-inline-scroll-wheel
- **Debug Server**: http://127.0.0.1:7777（health 与 POST probe 已通过）
- **Log File**: /tmp/nextcap-inline-scroll-wheel/trae-debug-log-inline-scroll-wheel.ndjson

## Reproduction Steps
1. 截取页面，松开后进入就地编辑器。
2. 点击编辑工具条中的「滚动截图」。
3. 在框选区域内使用滚轮或触控板，观察下方页面与左侧预览。

## Hypotheses & Verification
| ID | Hypothesis | Likelihood | Effort | Evidence |
|----|------------|------------|--------|----------|
| A | 目标窗口查找发生在编辑器窗口撤下之前，找到 NextCap 自身或错误窗口 | High | Low | REJECTED：第 6–7 行选中 TRAE 窗口 91639 / PID 75721；第 13–14 行编辑器同步关闭 |
| B | 目标 App 未成功成为前台，原生滚轮被系统丢弃 | High | Low | REJECTED：第 15–18 行目标已前台，滚轮 inRegion=true、forwards=false |
| C | 转发事件未到达目标窗口，或目标进程不响应直接投递的滚轮事件 | Medium | Low | REJECTED：本次未进入转发分支，页面实际发生滚动 |
| D | 选框坐标或目标窗口坐标换算错误，事件落在页面之外 | Medium | Low | REJECTED：第 18 行事件坐标位于 regionCG 内 |
| E | Guide 将冻结底图铺满洞口，洞内没有擦成透明 | High | Low | CONFIRMED：CaptureRegionGuide.draw 先整屏 draw(backdrop)，仅洞外压暗；与菜单栏路径 backdrop=nil 的差异一致 |

## Instrumentation Points
- A：编辑器启动/关闭时序；目标查找的 hit、候选、最终 PID/window/bounds；HUD 显示后的前台状态。
- B：目标激活前后 frontmost PID / isActive；每条滚轮的坐标、delta、来源与前台状态。
- C：event tap 创建结果；滚轮转发判定、复制与投递。
- D：滚轮落点、选区 CG 坐标及落点窗口列表。

## Log Evidence
- 第 6–7 行：目标为 TRAE CN 窗口 91639 / PID 75721，命中点位于其 bounds 内。
- 第 13–14 行：编辑器窗口 104477 在滚动会话启动后同步关闭。
- 第 15–17 行：激活后 frontmostPID=75721，targetActive=true。
- 第 18 行起：真实滚轮 inRegion=true、forwards=false，事件直接通过；用户确认下层页面实际滚动。
- 静态根因：`CaptureRegionGuide.RegionGuideView.draw` 先将 backdrop 画满 bounds，再用 even-odd 只给洞外压暗；洞内冻结像素仍保留。菜单栏滚动截图 policy 强制 freeze=false，因此没有 backdrop，路径正常。

## Verification Conclusion
Pending.

## Final Evidence Gate
- **Evidence Sources**: pending
- **progress_status**: collecting
- **Hypothesis Conclusions**: Pending
