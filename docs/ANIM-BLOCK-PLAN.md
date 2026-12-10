# ANIM-BLOCK-PLAN — 笔记里的分步演示（```anim 块）

> 2026-11-13。用户：「学习的时候有时需要可视化的教程、动态演示……比如对比数据链路层可靠传输的几种方案：停等、滑动窗口、回退 N 步、选择重传；或者数据结构的可视化。」
> 拍板：**自绘画布 + DSL**（不用 WebKit 显示 Agent 生成的 HTML）。
> 2026-11-13 用户确认方案与 §0 三条默认，A1 已写（实现记录见 §7）。

## 现状摘要（2026-12-01 对照代码核对，2026-12-10 再核对一次）

**是什么**：Markdown 笔记里语言为 `anim` 的围栏块，用「语义级」DSL 描述元素与按步动作，App 画成可逐步播放的演示（上一步 / 播放 / 下一步 / 进度 / 速度）。文字是唯一真源，Obsidian 里只是普通代码块。不用 WebKit、不执行脚本、不写色值（颜色只有语义状态 `normal active done wrong muted new`）（§0~§2、§6）。

**硬规则**
- 每一步画面 = 初始状态依次执行前面所有动作的结果（纯函数）；动画只是两步之间的插值；播放中高度不变（取所有步里最高的一帧）（§2、§4.3）。
- 播放到第几步**不写回**块里（§6）。
- 套件（`kit …`）在**解析前展开**成普通 anim 文字（`AnimKits.expand`），之后的执行 / 布局 / 绘制不变；展开的行记在 kit 那一行上（§9）。
- 🔴 跨端：解析 / 套件 / 执行改了，要重新生成 `spike/anim-vectors.txt`，让安卓 `AnimVectorsTest` 通过（§11）。
- 2026-12-02 换引擎（markdown-engine-native）后，anim 块是引擎包的**自定义块**（`MDCustomBlocks`）：引擎按 `AnimBlockProvider` 报的高度给块留出地方——编辑区（`MarkdownEditorView`）里**不画静态图**，直接放能播放的 `AnimBlockView`（带控制条，外面套一条能收起 / 展开的标题栏 `FoldableBlockView`）；只读处（`MarkdownStaticView`：批注气泡、Agent 回复、习题）画第 0 步静态图（不带控制条，缓存在 `AnimImageCache`）。§7「实测修正」里的「静态图只占位不画」是旧引擎时的绕法，现在不需要了。

**代码（Mac）**：模块 `Packages/UniReaderKit/Sources/UniAnim/`（`AnimText` 解析、`AnimReference` 写法全文、`AnimEngine` 执行、`AnimStructures` 链表 / 树 / 图 / 二维表 / 指针 / 竖式、`AnimBTree` B 树、`AnimLayout(+Structures)`、`AnimKits.swift` ~ `AnimKits7.swift`）；App 里 `Sources/Anim/`（`AnimPainter` 绘制与 `AnimSnapshot` 出图、`AnimBlockView` 实时视图）；`Sources/Markdown/FencedBlocks.swift`（`NoteCustomBlocks` 给引擎装两种块、`AnimBlockProvider` / `GrapherBlockProvider`、`FoldableBlocks` 标题栏，与 grapher 块共用）与 `AnimBlocks.swift`（`AnimImageCache` 第 0 步静态图缓存）；MCP `get_anim_reference` / `render_anim`（`Sources/MCP/MCPTools+Anim.swift`，`render_anim` 用套件时多给 `expanded`）；skill `skills/unireader-anim-block`。

**元素与套件现状**
- 元素：`lanes` `seq` `array` `stack` `queue` `var` `text` `row`、`scene` 对比（A1）；`list` `tree` `graph` `pointer` `grid`（A2）；`sheet` 竖式（§10）；`bits` 首部格式图 / `packet` 分组图、树的 `dir=` 与 `layers=` 手动分层（§14）；树动作 `label` / `color` / `splice`（§16）；`btree` 与动作 `split` / `merge` / `borrow` / `insert … into`（§17）。
- 套件：停等 / GBN / SR、排序、`crc`、四种遍历、`bfs` / `dfs` / `dijkstra`（§9）；`page` `disk` `cache` 等 408 四门课（§12，`AnimKits2`）；定点数乘除（§13，`AnimKits3`）；`header` `encap` `frag`（§14，`AnimKits4`）；`ipclass` `ipaddr` `supernet` `subnet` `lpm`（§15，`AnimKits5`）；`bst` `avl` `rbt`（§16，`AnimKits6`）；`btree` `bplus`（§17，`AnimKits7`；B+ 按 408 写法、只做查找 + 插入）。

**各端**
- Mac：A1~A3、§10~§17 全部已写。
- 安卓模式1：`shared/anim/`（`AnimText` / `AnimKits` ~ `AnimKits7` / `AnimEngine` / `AnimBTree` / `AnimLayout` / `AnimPainter` / `AnimBlockView`）逐行照抄，`MdNotes.segments` 切出 `Segment.Anim`；测试 `AnimVectorsTest`、`AnimLayoutTest`（§11）。
- 安卓模式2 / 网页阅读器 / PDF 页面上的演示批注：未做；模式2 不显示笔记正文里的 anim（§11）。
- Agent 面板：anim 块显示第 0 步静态图（§4.2）。

**测试**：模块测试 `UniAnimTests/AnimTests`（原 `spike/anim-test.swift`，505 项）、`AnimVectorsTests` 与仓库里的 `spike/anim-vectors.txt` 比对（原生成器 `anim-vectors.swift`；改了解析 / 套件 / 执行设 `UNIREADER_WRITE_VECTORS=1` 重写）、界面测试 `SampleSheetsTests.testAnimExamples`（出图目检，示例不许有错；`scripts/uitest.sh --samples <目录>`）、`anim-compare.anim`（用户认可的三场景样例）。

**未实测（状态保留原样）**：§7 A1、§13、§14、§16.4、§17.8 都写着「待用户实测」（清单已登记在 `MANUAL-CHECKS.md` M-031）；§0 三条默认（只放笔记里 / 安卓先只显示文字 / 不做 HTML 通道）原写「待用户确认」，其中安卓一条已被 §11 超过。

### 核对发现（待用户确认）
- §4.1 表和 §4.2 里写的 `AnimBlockOverlay`、`GrapherBlockScan` 已不存在，实际是 `FencedBlockOverlay` / `FencedBlockScan`（§7 的表本来就写了新名字）；已在 §4.1 加更正。
- 2026-12-10 再核对：`FencedBlockOverlay` / `FencedBlockScan` / `NoteFencedRenderer` / `AnimFencedRenderer` 也都随 2026-12-02 换引擎去掉了，现在是 `NoteCustomBlocks` + `AnimBlockProvider`（`FencedBlocks.swift`），§4.1、§4.2、§7 已逐处加「现状」。


## 0. 已按默认处理、待用户确认的三件事

| 问题 | 默认 | 理由 |
|---|---|---|
| 放在哪 | 只放在 Markdown 笔记里（和 ```grapher 块一样） | 文字即真源，同步、搜索、Obsidian 都不受影响；PDF 页面上的批注以后再说 |
| 安卓 / 网页阅读器 | 第一阶段只显示文字（安卓模式1 2026-11-14 已能播放，见 §11） | 与 grapher 块同样处理；写法定稳后再各自实现渲染 |
| HTML 备用通道（```html 块 + WKWebView） | 不做 | 与「App 不带网页」的约定冲突；等 DSL 确实不够用再议 |

## 1. 它是什么

Markdown 笔记里写一个语言为 `anim` 的围栏块，里面是几十行文字：先声明场景里有什么（时序图、序号条、数组、树……），
再写一步步发生了什么。App 把它画成一块**可以逐步播放的演示**：

- **光标不在块里**：源码折起来，显示成一张图（第 1 步的画面 + 底下一行步骤说明 + 控制条的位置）。
- **实时视图**盖在图上（同 grapher 的覆盖层做法）：控制条一直可见——上一步 / 播放·暂停 / 下一步、进度滑块（按步对齐）、
  播放速度；点画布空白处 = 下一步；键盘 ← → 空格（视图有焦点时）。步与步之间的变化做成补间动画（位置、颜色、出现 / 消失）。
- **「编辑文字」**把光标放进块里，源码露出来；光标出来图又盖上。
- **文字是唯一真源**：文件里就是这几行字；Obsidian、安卓、网页阅读器里看到的是普通代码块。
- 写错的行：能跳过的跳过并在图下方列出「第 n 行：原因」；整块都解析不了时显示一张只有错误列表的图（不退回成代码块，免得用户不知道为什么）。

Agent 侧：MCP `get_anim_reference` 给写法全文，`render_anim` 把文字画成图（可指定第几步，或一次出所有步的缩略图）并按行报错，
写完先自查再 `edit_markdown` 写进笔记。另配 skill `skills/unireader-anim-block`。

## 2. 为什么是「语义级」DSL

绘图指令级（矩形、线、坐标）的 DSL 要 Agent 自己算坐标，容易重叠错位，风格也不统一。
这里的演示本质都是**离散状态一步步变化**，所以 DSL 只描述「有什么」「发生了什么」，**布局、配色、动画全由引擎决定**：

- 元素按声明顺序自上而下排（`row` 可以把几个元素横排）；元素内部的布局（树的层次、时序图的时间轴）引擎自动算。
- 颜色只有语义状态，不写色值：`normal` `active` `done` `wrong` `muted` `new`，映射到系统动态色（深浅色自动跟随）。
- 每一步的画面 = 初始状态依次执行前面所有动作后的结果（**纯函数**）；动画只是两步画面之间的插值。
  于是静态图、MCP 出图、实时播放、拖进度条跳到任意一步都是同一套代码，结果必然一致。

## 3. 写法（草案；实现后以 `AnimText.reference` 为准，MCP 原样提供）

### 3.1 总体

````
```anim
title 回退 N 步：窗口 4，帧 2 丢失
<元素声明…>

step <这一步的说明>
  <动作…>
step <说明>
  <动作…>
```
````

- 一行一条；`#` 后是注释；缩进只为好看，不影响含义（`step` 之后到下一个 `step` 之前的行都属于这一步）。
- 名字（元素名、节点名）：字母数字下划线或中文，不含空格；带空格的文字一律加双引号。
- `step` 之前的状态就是第 0 步（初始画面）。

### 3.2 元素（第一阶段）

| 声明 | 画出来 | 例 |
|---|---|---|
| `lanes A B …` | 时序图：几条竖线，时间向下走；消息是两线之间的斜箭头 | `lanes 发送方 接收方` |
| `seq S 0..7 window=4 [mod=8] [at=A]` | 序号条：一排格子 + 窗口框；`at=` 把它挂在某条竖线的上方 | `seq SW 0..7 window=4 at=发送方` |
| `array A = [3, 1, 4]` | 一排格子，下标在下方 | |
| `stack S = [a, b]` / `queue Q = [a, b]` | 竖着的栈（顶在上）/ 横着的队列（头在左） | |
| `var i = 0` | 一个带名字的小方框 | `var 期望序号 = 0` |
| `text "…"` | 一行说明文字 | |
| `row X Y …` | 把已声明的几个元素横排成一行 | `row SW RW` |

第二阶段（A2，已实现）：

| 声明 | 画出来 |
|---|---|
| `list L = a -> b -> c` | 链表；箭头按每个节点的「下一个」画（相邻往右是直线，跳过的从上面绕、往回指的从下面绕），空就是 ∅ |
| `tree T = (8 (3 1 6) (10 _ 14))` | 树：`(值 孩子 孩子 …)`，`_` 是空孩子；二叉时第一个 = 左、第二个 = 右；横向按中序排 |
| `graph G [layout=circle\|layers] = A-B:4, B-C, A->C` | 图：`-` 无向、`->` 有向、`:w` 权；`circle` 排一圈（≤ 8 个节点时挑边交叉最少的顺序），`layers` 从第一个节点按层排 |
| `grid D [rows=[…]] [cols=[…]] = 3x4` 或 `= [[1, 2], [3, 4]]` | 二维表（动态规划），可带行 / 列标题，可留空格 |
| `pointer p -> A[0]` / `pointer p` | 带名字的小箭头：数组下标（可以是末尾之后一格）、链表 / 树 / 图节点、表格的格（框住那一格） |

目标写法：链表按位置 `L[0]`；树按**节点的值** `T[8]`（先序第一个）；图 `G[A]`、`G[A-B]`、`G[A->B]`；表格 `D[行,列]`、`D[0..2,1]`。
动作：`insert L 2 x` / `remove L 2` / `link L[2] -> L[0]`（或 `-> null`）；`insert T 5 under 6 left|right` / `insert T 5`（空树的根）/
`remove T 14`（连子树）/ `rotate T 8 left|right` / `swap T[8] T[3]`（交换值，堆用）；`set G[A] = "d=3"`（节点下的小字）/ `set G[A-B] = 7`（权）；
`set D[1,2] = 5`（范围就是都填）；`move p -> A[3]` / `move p -> null`。

### 3.3 动作

通用：

| 动作 | 含义 |
|---|---|
| `mark <目标> <状态>` | 改颜色状态；目标：`A[2]`、`A[1..3]`、`SW[5]`、`i`、某条消息的编号 |
| `unmark <目标>` | 回到 `normal` |
| `set <目标> = <值>` | 改值：`set A[2] = 9`、`set i = 3` |
| `swap A[i] A[j]` | 两格交换（动画是两个值互相换位） |
| `push S v` / `pop S` / `enqueue Q v` / `dequeue Q` | |
| `say "…"` | 画面上临时出现的一句提示（只在这一步） |

时序图 / 序号条：

| 动作 | 含义 |
|---|---|
| `send A -> B "DATA 2" [as=d2] [lost] [state=…]` | A 发一条消息给 B；同一步里的多条依次错开（流水线）；`lost` = 走到半路打叉 |
| `slide SW to=2` / `slide SW by=1` | 窗口框滑动 |
| `timer A "T2" start` / `stop` / `expire` | 竖线旁的计时器标记；`expire` 画成超时标志 |
| `deliver B "2"` / `discard B "3"` / `buffer B "3"` | 接收方交付 / 丢弃 / 缓存（画在竖线旁） |
| `note B "…" [state=…]` | 竖线旁的其他说明 |

一步的时间：时序图里每一步占一段纵向时间，本步发出的消息在本步内到达；想画「还在路上」的消息，用 `send … arrive=next`
（下一步才到）。这条规则让 Agent 不必算时间坐标。

### 3.4 对比：一块里放几个场景

````
```anim
title 三种方案对比：帧 2 丢失
scene 停等协议
  lanes 发送方 接收方
  step …
scene 回退 N 步
  lanes 发送方 接收方
  seq SW 0..7 window=4 at=发送方
  step …
scene 选择重传
  …
```
````

- 有 `scene` 时，每个场景自带元素与步骤；场景并排（宽度不够时上下排），**共用一套控制条**，按步号同时前进；
  步数少的场景停在最后一步。这正是「同一时刻 SR 只重发 2、GBN 重发 2~5」的对比方式——写的人负责让各场景的步一一对应。

### 3.5 完整示例（回退 N 步）

````
```anim
title 回退 N 步：窗口 4，帧 2 丢失
lanes 发送方 接收方
seq SW 0..7 window=4 at=发送方
var 期望序号 = 0

step 连续发出 0~3，不等确认
  send 发送方 -> 接收方 "0"
  send 发送方 -> 接收方 "1"
  send 发送方 -> 接收方 "2" lost
  send 发送方 -> 接收方 "3"
  timer 发送方 "T0" start
step 接收方收下 0、1 并确认；3 不是期望的 2，丢弃并重复确认 1
  deliver 接收方 "0"
  deliver 接收方 "1"
  set 期望序号 = 2
  discard 接收方 "3"
  send 接收方 -> 发送方 "ACK 0"
  send 接收方 -> 发送方 "ACK 1"
  send 接收方 -> 发送方 "ACK 1"
step 收到 ACK 1，窗口滑到 2~5，再发 4、5
  slide SW to=2
  send 发送方 -> 接收方 "4"
  send 发送方 -> 接收方 "5"
step 帧 2 超时：回退，2~5 全部重发
  timer 发送方 "T2" expire
  mark SW[2..5] active
  send 发送方 -> 接收方 "2"
  send 发送方 -> 接收方 "3"
  send 发送方 -> 接收方 "4"
  send 发送方 -> 接收方 "5"
```
````

### 3.6 套件（A3，已实现，见 §9）

把常考题型写成一行展开成步骤、由引擎模拟保证结果正确，例如 `protocol gbn window=4 frames=8 lose=2 [lose-ack=…]`、
`sort quick A=[…]`。每个套件都是领域代码，**等某类内容反复出现再加**，第一阶段不做。

## 4. 实现

### 4.1 代码放哪

| 位置 | 内容 |
|---|---|
| `UniAnim/AnimText.swift` | 解析：文字 → 场景描述 + 按行的错误；`reference`（写法全文，MCP 直接给） |
| `UniAnim/AnimEngine.swift` | 状态与动作：`state(at: step)` 纯函数；动作作用到不存在的目标时报错（带行号） |
| `UniAnim/AnimLayout.swift` | 布局：状态 + 画布宽度 → 每个可见物件的位置大小（文字量宽经注入的测量函数，便于测试） |
| `Sources/Anim/AnimPainter.swift` | Core Graphics 绘制：`draw(from: 第 k 步布局, to: 第 k+1 步布局, t: 0…1, in: CGContext, dark:)`；物件按身份配对插值，新出现的淡入、消失的淡出 |
| `Sources/Anim/AnimBlockView.swift` | 实时视图（AppKit）：画布 `NSView` + 步骤说明 + 控制条（系统 `NSButton` / `NSSlider` / `NSPopUpButton`，不自绘）；动画用 `NSView.displayLink` 驱动 |
| `Sources/Markdown/AnimBlocks.swift` | `AnimFencedRenderer`（静态图 + 缓存）；编辑区里盖实时视图的是公共的 `FencedBlockOverlay`（`FencedBlocks.swift`，见 §4.2、§7）（2026-12-01 核对更正）。现状：只剩 `AnimImageCache`；接引擎的是 `FencedBlocks.swift` 的 `AnimBlockProvider`（引擎包的自定义块），`FencedBlockOverlay` 已没有 |
| `Sources/MCP/MCPTools+Anim.swift` | `get_anim_reference`、`render_anim` |

解析 / 状态 / 布局只依赖 Foundation / CoreGraphics / CoreText，2026-12-06 起在 `UniAnim` 模块（清理方案第 50 项），测试 `swift test --package-path Packages/UniReaderKit --filter AnimTests`。

### 4.2 和 grapher 块共用的部分（顺带整理）

- 引擎的 `services.fencedBlocks` 只能放一个渲染器：新增 `NoteFencedRenderer`，按语言分派给 `GrapherFencedRenderer` / `AnimFencedRenderer`，
  `fittingLatex(to:)` 改装它；指纹合并两者。
- `GrapherBlockScan` 改成按语言找块（`FencedBlockScan.blocks(in:language:)`），两种块共用。
- 覆盖层：`GrapherBlockOverlay` 的「找文字视图 / 跟随滚动与改动 / 视口内才建视图 / 光标进块就拆」抽成通用的
  `FencedBlockOverlay<View>`，grapher 与 anim 各给一个建视图的闭包；`MarkdownDocView` 挂一个就够。
  **这一步会动 grapher 现有代码，改完要按 `GRAPHER-BLOCK-PLAN.md §5` 的项目再验一遍。**
- 现状（2026-12-02 换 markdown-engine-native 后）：上面三条都不需要了。引擎包有自定义块接口（`MDCustomBlocks`），`NoteCustomBlocks.make` 给每个引擎注册 `GrapherBlockProvider` 与 `AnimBlockProvider` 两个，按语言分派由引擎做；块的位置、跟随滚动、光标进块显示源码也都由引擎管，不再有覆盖层和找块的扫描。
- Agent 面板（`StaticMarkdownView`）：anim 块显示第 0 步的静态图，和 grapher 一样只读。

### 4.3 画面纪律

- 只用系统动态色（`systemBlue` 等）与系统字体；深浅色跟随笔记主题（判定沿用 `GrapherFencedRenderer.isDark`；现状：由引擎出静态图时传进来的 `NSAppearance` 判，`AnimBlockProvider.snapshot`）。
- 补间时长默认 0.45 秒，缓入缓出；拖进度条时不做补间，直接跳到那一步的画面。
- 一块的宽度夹在 280～720 点之间（时序图需要比 grapher 更宽）；高度由内容算出，播放中**高度不变**（取所有步里最高的那一帧），免得正文跟着跳。

### 4.4 MCP

- `get_anim_reference`：写法全文 + 三个示例（GBN、数组冒泡一趟、栈）。
- `render_anim(text, step?, width?, format?)`：给 `step` 出那一步的图；不给就出一张「所有步的缩略图拼板」（每格标步号与说明），
  方便 Agent 一次看完整个过程；同时返回 `errors: [{line, message}]` 与 `steps`。只读、不需要写入开关。
- `MCPTools+Markdown.swift` 的写作说明加一句 anim 块（像 `graphWriting` 那样）。

## 5. 分期

| 期 | 内容 | 验收 |
|---|---|---|
| A1 | 解析 / 状态 / 布局 / 绘制；元素 `lanes` `seq` `array` `stack` `queue` `var` `text` `row`；`scene` 对比；静态图 + 实时视图 + 控制条；`NoteFencedRenderer` 与通用覆盖层；MCP 两个工具；skill；spike 测试 | 用户的例子：停等 / GBN / SR 三场景对比块，在 Debug 包里逐步播放、拖进度、深浅色、光标进出块、撤销；grapher 块回归 |
| A2 | `list` `tree` `graph` `pointer` `grid` 及其动作（插入、删除、旋转、遍历标记） | BST 插入 + 一次旋转；BFS 一遍；链表反转（已写，见 §8） |
| A3 | 套件（§3.6、§9） | GBN / SR / 停等推演、四种排序、CRC、四种遍历、BFS / DFS、Dijkstra（已写） |
| 以后 | 安卓 / 网页阅读器渲染；PDF 页面上的演示批注 | — |

## 6. 不做

- 不执行任何脚本，不支持自定义坐标与色值（表达不了的先记下来，评估后加元素，而不是开放绘图指令）。
- 不把播放到第几步写回块里（没有学习价值，还会让文件频繁变动、触发同步）。

## 7. 实现记录（A1，2026-11-13）

| 文件 | 内容 |
|---|---|
| `UniAnim/AnimText.swift` | 词法 + 解析（按行报错）；`AnimReference.swift` 是写法全文 `reference` 与 4 个示例（MCP 原样给） |
| `UniAnim/AnimEngine.swift` | `AnimEngine.run`：逐步执行出每一步的状态；时序图时间用单位记（`travel` 6、`gap` 1.6、两步间 1） |
| `UniAnim/AnimLayout.swift` | 状态 → 物件（框 / 字 / 线 / 叉，带稳定 id），高度取所有步的最大，各场景时间轴对齐 |
| `Sources/Anim/AnimPainter.swift` | 按 id 配对插值（新线「长出来」、横向换位走弧线、改字交叉淡入淡出）；`AnimBlockMetrics`（画布 + 错误行 + 控制条 32pt）；`AnimSnapshot`（单步图 / 拼板） |
| `Sources/Anim/AnimBlockView.swift` | 实时视图：不透明底（盖住下面的静态图）、控制条用系统按钮与滑块、`displayLink` 驱动补间与自动播放（每步停 1.4 秒） |
| `Sources/Markdown/FencedBlocks.swift` | `NoteFencedRenderer`（按语言分派）、`FencedBlockScan`、`FencedBlockOverlay`（原 `GrapherBlockOverlay` 抽成通用，grapher 与 anim 共用） |
| `Sources/Markdown/AnimBlocks.swift` | `AnimFencedRenderer` + `AnimImageCache`（第 0 步静态图，底部写「▶ 0 / N」占控制条位置） |
| `Sources/MCP/MCPTools+Anim.swift` | `get_anim_reference`、`render_anim`；`MCPGuidance.animations`（原 `MCPTools.animWriting`） 进 MCP 说明与 App 内 Agent 上下文 |
| `Sources/Markdown/StaticMarkdownView.swift` | Agent 面板里 anim 块显示第 0 步静态图 |
| `skills/unireader-anim-block/SKILL.md` | Agent 操作说明 |

> 现状（2026-12-02 换引擎后）：表里 `FencedBlocks.swift` 那一行的三样（`NoteFencedRenderer` / `FencedBlockScan` / `FencedBlockOverlay`）和 `AnimBlocks.swift` 的 `AnimFencedRenderer` 都已去掉，改成 `NoteCustomBlocks` + `AnimBlockProvider`（引擎包的自定义块）；`AnimBlocks.swift` 只剩 `AnimImageCache`。`StaticMarkdownView` 不再自己处理 anim 块，静态图由引擎来问 `AnimBlockProvider.snapshot`。解析 / 执行 / 布局 2026-12-06 起在 `UniAnim` 模块。

与草案的差别：去掉 `size`（高度按内容算）；加了 `note LANE "…"`；`timer … start` 记在这条竖线上一件事的时刻（写在哪条 `send` 后面就从哪条开始）。

已验证：`spike/anim-test.swift` 57 项（解析、执行、时序、布局不越界 / 各步等高 / id 不重复、示例无错）；`spike/anim-look.swift` 出图目检
（深浅色、拼板、补间中途帧）；Debug 包编译通过。

**待用户实测**（清单已登记在 `MANUAL-CHECKS.md` M-031；Debug 包 + 真实窗口）：笔记里放块后静态图 → 实时视图盖上不错位；播放 / 上一步 / 下一步 / 拖进度 / 点画布 / ← → 空格；
光标进出块；深浅色切换；grapher 块回归（`GRAPHER-BLOCK-PLAN.md §5` 各项，覆盖层是改过的）；MCP `render_anim`。

**2026-11-13 实测修正**：编辑区文字视图是透明底（引擎 `textView.backgroundColor = .clear`），实时视图取不到能盖住静态图的颜色，
播到第 2 步时第 0 步的窗口框、「▶ 0 / 3」从下面透出来（两个窗口框叠着）。改为：整篇笔记编辑区里（`fittingLatex(to:liveBlocks: true)`，
只有 `MarkdownDocEditor` 传）anim 块的静态图**只占位不画**，内容全由透明底的 `AnimBlockView` 画；气泡 / Agent 面板照旧是完整静态图。
覆盖层找文字视图时只读的也认（否则只读笔记里只剩空白占位）。
现状：这套绕法随旧引擎去掉了。新引擎的编辑区里本来就不画静态图，块的地方直接放 `AnimBlockView`；只读处画完整的第 0 步静态图（见文首现状摘要）。

**2026-11-13 实测修正（二）**：格子的值、步骤说明变化时，旧字前半程淡出、新字后半程淡入，不再同时交叉淡化（同时出现会在一格里叠成「01」）；
说明文字的物件 id 不再带步号，才能走这条规则。用户认可的三场景对比样例存为 `spike/anim-compare.anim`。

## 8. 实现记录（A2，2026-11-13）

- `UniAnim/AnimStructures.swift`：链表 / 树 / 图 / 二维表 / 指针的状态与动作（`applyStructure`，目标是这几种元素时由它处理）。
  节点有稳定 id；树的值另有 `valueID`，`swap` 时跟着值走（画面上两个值互相飞过去）；节点删了，指着它的指针变成不指。
- `UniAnim/AnimLayout+Structures.swift`：各结构的高度与物件、指针（`AnimAnchor`：每种元素登记可被指的位置，同一处几个指针错开排）。
- 目标 `AnimTarget` 改成「方括号里原样记 `key`」，执行时按元素种类解释；词法里方括号内的 `->` 不拆（`G[A->B]`）。
- 动画上的两处讲究（出图目检时发现的）：树的边记成「连着哪两个节点」（`AnimItem.link`），补间时端点按节点此刻的位置现算，
  旋转时边一直连在节点上；链表箭头的 id 带上指向谁，改指向 = 旧箭头淡出、新箭头长出来（直线硬插值成弧线会缩成一团）。
- 写法说明加了 4 个示例（反转链表、BST 插入 + 右旋、BFS、编辑距离表）；`spike/anim-test.swift` 109 项（含所有示例在三种宽度下的布局检查）。

## 9. 实现记录（A3 套件，2026-11-13）

一行 `kit 名字 参数…` 由引擎推演出整套步骤（`UniAnim/AnimKits.swift`）。做法：**解析前展开**（`AnimKits.expand`）成普通 anim 文字，
之后的执行 / 布局 / 绘制不变；展开出来的行都记在 kit 那一行上（报错行号指它）。顶层的 kit 没有标题时补一行 `title`；放在 `scene` 里就填满那个场景。
说明文字跟系统语言，`lang=zh|en` 可指定。MCP `render_anim` 用了套件时多给一份 `expanded`（展开后的文字，Agent 想在套件外改几步就拿它改）。

| 套件 | 参数 | 推演规则 |
|---|---|---|
| `stopwait` / `gbn` / `sr` | `frames` `window` `lose` `loseack` `timeout` `mod` | 按「轮」：发送方（收 ACK → 滑窗口 → 超时重发 → 发新帧）、接收方（收帧 → 交付 / 丢弃 / 缓存 → 回 ACK）交替；一帧发出 `timeout` 轮（默认停等 1、其余 2）未确认即超时。`lose` / `loseack` 只丢第一次。GBN 累积确认、单计时器（确认推进就从新起点重计）；SR 逐个确认、接收方缓存、每帧一个计时器；`mod` 时检查窗口上限（GBN ≤ mod−1，SR ≤ mod/2） |
| `bubble` `selection` `insertion` `quick` | `A=[…]`（2～8 个） | 每次比较一步（指针 + 标色），全是数字就按数字比；冒泡一趟无交换提前结束；快排 Lomuto 划分（枢轴取末尾） |
| `crc` | `data` `gen` | 补 r 个 0，逐位：首位 1 异或、首位 0 跳过；最后标出余数 |
| `preorder` `inorder` `postorder` `levelorder` | `T=(…)`（值不能重复） | 指针走一遍 + 输出序列 |
| `bfs` `dfs` | `G="…"` `from` | 邻居按边的书写顺序；BFS 显示队列，DFS 递归、栈显示当前路径 |
| `dijkstra` | `G="…"`（权 ≥ 0）`from` | 节点下写距离；每轮先「确定最近的点」再「经它更新」；被取代的路径边取消标色，最短路径树标绿 |

测试：`spike/anim-test.swift` 161 项（含各套件的推演结果：GBN 丢 2 重发 2~5、SR 只重发 2、停等丢 ACK 后重复帧丢弃、累积确认盖住丢失的 ACK、
排序结果、CRC 余数、遍历序列、BFS / DFS 顺序、Dijkstra 距离，以及套件生成画面的布局检查）。

## 10. 竖式 `sheet` 与 CRC 竖式（2026-11-13）

用户实测 CRC 套件后指出：一排格子原地改数字看不出每个数是怎么算出来的，要像教材（王道《计算机网络考研复习指导》图 3.8）那样
一层一层写出来；这类竖式计算数据结构里也用得到。于是加一个**通用元素**，而不是给 CRC 做特例：

- `sheet S`：按列对齐的草算纸，一格一个字符。动作 `write S[行,列] "文字"`（空格 = 跳过）、`rule S[行,列1..列2] [above]`（行下 / 行上的横线）、
  `arrow S[行1..行2,列]`（落下的虚线箭头）、`label S[行] "…"`（行尾注释）；`mark` / `set` 照二维表的写法。
- 写在第一个 `step` 之前的 `write` / `rule` / `arrow` / `label` / `mark` / `unmark` 是第 0 步的内容（`AnimSceneDecl.setup`；只认竖式、链表、树、图、二维表的动作，其余报错）。
- 列宽统一（最宽 16 点，放不下就缩，字号跟着变），行高 22 点；新写的字淡入、横线和箭头「长出来」。
- `kit crc` 改用它：左边除数、`)`、被除数（上方横线）；商写在最上一行、对齐窗口的最后一位；每步两行（减数 + 横线、异或结果）+ 落下下一位的箭头；
  最后余数标绿并注明「作为 FCS」。`spike/anim-test.swift` 对 101001 / 1101 逐行核对与图 3.8 一致（商 110101、余数 001）。
- 2026-11-13 用户追问「商为什么是 0 / 1、为什么 r = 3」：CRC 套件开头加两步讲原理（G 对应的多项式与最高次幂 → r；补 r 个 0 = M × 2ʳ、留给余数），
  每一步说明写出「取 r+1 位，首位 1 够除商 1 / 首位 0 不够除商 0」，并用提示条逐位写出异或（`1⊕1=0  0⊕1=1 …`）与「首位必为 0 所以去掉」。

## 11. 安卓模式1 播放（2026-11-14）

用户定「在安卓用 Kotlin 做」。安卓仓库 `android/app/src/main/java/com/xvan/unireader/shared/anim/`：

| Kotlin | 对应 Swift | 说明 |
|---|---|---|
| `AnimText.kt` | `AnimText.swift` | 类型、词法、解析，逐条照抄 |
| `AnimKits.kt` | `AnimKits.swift` | 套件，生成的每一行文字、说明中英两份逐字相同 |
| `AnimEngine.kt` | `AnimEngine.swift` + `AnimStructures.swift` | 执行；Swift 是值类型，这边可变对象 + 每步存档深拷贝 |
| `AnimLayout.kt` | `AnimLayout.swift` + `AnimLayout+Structures.swift` | 布局，文字大小经 `AnimMeasure` 注入 |
| `AnimPainter.kt` | `AnimPainter.swift` | 插值绘制（弧线换位、字先出后进、线长出来、树边连在节点上）；`StaticLayout` 排字并缓存 |
| `AnimBlockView.kt` | `AnimBlockView.swift` | 画布 + 文字按钮 / `SeekBar` 控制条，`ValueAnimator` 补间 |

接入：`MdNotes.segments` 把关上的 ```anim 块切成 `Segment.Anim`（没关上的照旧是文字），`MdNoteController` 阅读态放 `AnimBlockView`。
模式2 不显示笔记正文，没有这一项。

**跨端一致**：`spike/anim-vectors.swift` 用 Mac 参照实现跑 51 组写法（说明里全部示例、每种套件中英两份、对比块、报错、`arrive=next`、
各种结构），写出 `spike/anim-vectors.txt`：展开后的文字、标题、步数、报错原文、时序图长度、每个场景每一步的状态摘要。安卓 `AnimVectorsTest`
逐行比对，第一次跑就全部一致。坐标不比（字体不同），布局与绘制规则照抄、观感真机看。改 Swift 的解析 / 套件 / 执行 → 重生成向量 → 安卓跟改。

## 12. 套件第二批：408 四门课（2026-11-14）

用户：「最近就是数据结构、计算机组成原理、计算机网络、操作系统这几个；操作系统的 cache 缓存的替换可以做一下可视化，其他的你看着都可以多加些」。
Mac `UniAnim/AnimKits2.swift`，安卓 `shared/anim/AnimKits2.kt`（逐行照抄，跨端向量扩到 99 组）。

| 套件 | 科目 | 内容 | 核对过的教材答案 |
|---|---|---|---|
| `page` | 操作系统 | FIFO / LRU / OPT / CLOCK，「访问序列 × 内存块」表、缺页打 √、每次换出谁与为什么、缺页率 | 同一串访问 FIFO 15、LRU 12、OPT 9 次缺页 |
| `disk` | 操作系统 | FCFS / SSTF / SCAN / C-SCAN / LOOK / C-LOOK，磁头在排好序的磁道上移动、累计与平均寻道长度 | 100 起：FCFS 498、SSTF 248、LOOK 250、C-LOOK 322 |
| `cache` | 组成原理 | 直接映射 / 全相联 / 组相联，块号 mod 行数（组数）定位、标记、命中 / 缺失、LRU / FIFO 替换、命中率 | 直接映射冲突全缺失、2 路组相联命中 |
| `base` | 组成原理 | 除基取余竖式（`sheet`），余数一列，最后从下往上读 | 156 = (10011100)₂、255 = (FF)₁₆ |
| `kmp` | 数据结构 | next / nextval（下标从 1，王道写法），i、j 指针每一步 | ababaa：011234 / 010104；abaabcac：01122312 / 01021302 |
| `hash` | 数据结构 | 除留余数 + 线性 / 平方探测，冲突标红、比较次数、成功 ASL | — |
| `heap` | 数据结构 | 建堆（最后一个非叶结点起向下调整，树与数组同步），可接堆排序 | 53 17 78 9 45 65 87 32 → 87 45 78 32 17 65 53 9 |
| `bsearch` | 数据结构 | low / high / mid 三个指针，成功与失败 | — |
| `tcp` | 计算机网络 | 每轮 cwnd（蓝慢开始 / 绿拥塞避免 / 红出事）、超时与 3 个重复确认（快恢复） | 16 起：…23 超时 → ssthresh 11 |

顺带改了两处布局（两端同步）：表格格子最小 16 → 11（窄屏放 20 列）、行标题宽按最长的那个量（原先写死 28，「模式串」「nextval」「cwnd」被挤成两行）。
spike `anim-test.swift` 231 项。

## 13. 套件第三批：定点数的乘除运算（2026-11-14）

用户：「动画组件做一下计算机组成原理的『定点数的乘除运算』支持」。Mac `UniAnim/AnimKits3.swift`，安卓 `shared/anim/AnimKits3.kt`（逐行照抄，跨端向量扩到 115 组）。

| 套件 | 参数 | 画法与规则 |
|---|---|---|
| `mul` | `method=orig\|booth`（默认 orig）`x=-0.1101` `y=0.1011`（二进制定点小数，小数点后 1～8 位，位数不同补 0） | 原码一位乘：部分积 n+1 位（小数点前一位放进位），看乘数最低位加 \|x\| 或 0，再与乘数一起逻辑右移，共 n 次，符号 xs ⊕ ys。Booth：部分积双符号位、乘数 n+1 位补码 + 附加位，看 yᵢyᵢ₊₁（00/11 不加、01 加 [x]补、10 加 [−x]补），算术右移；加 n+1 次、移 n 次 |
| `div` | `method=restore\|nonrestore\|comp`（默认 nonrestore）`x` `y`（要求 \|x\| < \|y\|；restore 最多 6 位，竖式 40 行的上限） | 原码恢复余数法 / 原码加减交替法（最后余数为负再加 \|y\|）/ 补码加减交替法（第一次同号减异号加、余数与 y 同号上商 1、末位恒置 1）；最后给出商与余数 × 2⁻ⁿ |

- 画法照教材运算表格，用 `sheet`：「+」行是加数、下面一条横线、再下一行是和；移位单独一行；行尾注明做了什么；判断用的位（乘数末位 / 附加位、余数符号位）标蓝，结果标绿。
- **余数一律用双符号位**（教材多用单符号位，左移后 `1.0010` 其实是正数，容易看错）；其余位串与教材相同。
- 中文表头「部分积 / 乘数 / 附加位」「余数 / 商」；英文一个字母占一格会被拉散，表头改用寄存器名 A / Q / E，说明里写明含义。
- 核对：原码一位乘 −0.1101 × 0.1011 = −0.10001111；Booth 同题 [x·y]补 = 1.01110001；加减交替 −0.1011 ÷ −0.1101 商 0.1101、余数 −0.0111 × 2⁻⁴；
  补码除法 0.1000 ÷ −0.1011 得 [x÷y]补 = 1.0101、余数 0.0111 × 2⁻⁴（王道例题）。`spike/anim-test.swift` 另对 1～3 位的全部组合穷举：
  乘法两种结果精确，原码除法商与余数精确，补码除法误差 ≤ 2⁻ⁿ（共 255 项）。

**2026-11-14 补：乘法支持定点整数**（用户：「booth 做一下支持整数的，不强制要求小数」）。`x` / `y` 不带小数点（`x=-1101 y=1011`）就按定点整数算，
两个必须同一种（混用报错）；原码一位乘与 Booth 都支持，除法仍只认小数（整数除法的溢出条件不同，没做）。算法与小数完全相同（数值本来就按整数算），
只是位串按教材写成逗号分开符号位（`11,0011`）、位数不同在左边补 0、真值写成 `-10001111`。测试穷举加了整数一份（258 项），跨端向量 119 组。

**待用户实测**：Debug 包里播放这几种块的观感（表格高度：Booth 8 位约 680 点、恢复余数 6 位约 840 点）、安卓模式1 真机显示。


## 14. 网络首部 / 分组 + 树与分层图的方向（2026-11-17）

用户：「可视化帮我做一下 IP TCP UDP IPV6 的头和包的可视化支持方便学习」，随后追问「树状接口支持控制方向吗，比如 SDN 网络结构就很需要方位的控制」。
用户选定：方向 + 手动分层；首部格式图、十六进制解析、逐层封装 / 拆封、IP 分片四项都做；Mac 与安卓一起做。

**两个新的通用元素**（不是给网络做特例：指令格式、页表项、任意「按位排的格式」都能用）：

| 声明 | 画出来 | 动作 |
|---|---|---|
| `bits H [width=32] = 版本:4, 首部长度:4, 总长度:16, 选项:*` | 首部格式图：每行 `width` 位，上方位号、左侧字节偏移，字段按位数占格；跨整行的字段连成一个高框（128 位地址 = 4 行一个框），跨行的切段；`名字:N=值` 初值，`名字:*` 长度可变（虚线，占到行末），`名字:*24` 长度可变但画 24 位宽 | `set H[字段名] = 60` / `H[3]`（名字优先，否则第几个，0 起；名字带空格的只能用下标）、`mark H[6..11] active`、`label H[0] "45 00 00 3C"`（行尾注释，放原始字节） |
| `packet P [unit=B] = 首部:20, 数据:100` | 分组图：横向一条，段宽 = 名字宽 + 余量按长度的平方根分（20 字节首部和 1000 字节数据都看得见），比例尺按所有步里最长那帧定（封装时一条越加越长），段下方写长度 + 单位 | `insert P 0 "TCP首部:20"`、`remove P 0`、`set P[1] = "数据:50"`、`mark P[1] done`、`group P[0..1] "TCP 报文段"`（下方括号；从短到长排层，有重叠就往下一层；括号按两端那段的 id 记，端点段被删括号就没了——拆封时自然消失） |

画法上的讲究：哪一步给字段填了值，就**从第 0 步起**按「名字在上、值在下」排（否则补间时名字会闪一下）；1 位宽的控制位放不下名字时像教材那样一个字母一行竖排。

**方向**：`tree T dir=down|up|right|left = (…)`（默认 down；横着长时指针标签放在节点上方，兄弟间距被指过时 50、否则 40）；
`graph G layout=layers dir=right|left|down|up layers=[[控制器], [S1, S2, S3], [H1, H2]] = …`（默认 right = 原来的从左往右分层；`layers=` 隐含 `layout=layers`，
每层按写的顺序排，只在 `layers=` 里出现的节点补成孤立节点，边里有而 `layers=` 没列的报错）。同一层里隔着别的节点的边往外弯（控制点偏移 2 ×（半径 + 12）），不从中间节点身上穿过。
名字放不进圆（「控制器」「交换机S1」）的节点拉成两头圆的长条，边从框边出发（`nodeExit`：直边 + 半圆的精确交点）。

**套件**（`UniAnim/AnimKits4.swift`，安卓 `AnimKits4.kt`；原有 `tcp` 已是拥塞控制，所以首部叫 `header`）：

| 套件 | 参数 | 内容 |
|---|---|---|
| `header` | `proto=ipv4\|ipv6\|tcp\|udp` `hex="45 00 …"`（可选） | 不给 hex：逐字段讲含义与长度（TCP 六个控制位一步、选项 + 填充一步），最后一步讲固定 / 可变部分。给 hex：逐字段从字节里取值换算（首部长度 × 4、DF / MF、片偏移 × 8、协议 / 下一个首部名、常见端口名、点分十进制、IPv6 按 RFC 5952 压缩），行尾标原始字节；IPv4 首部长度 > 5 时多出可选字段那几行；IPv4 再验算首部检验和（16 位反码和 = 0xFFFF 标绿，否则标红）；TCP 认出第一 / 第二次握手、FIN、RST |
| `encap` | `data=100` `transport=tcp\|udp` `net=ipv4\|ipv6` `mode=both\|encap` | 应用数据 → 加运输层首部（括号「TCP 报文段 120 B」）→ 加 IP 首部（「IP 数据报」）→ 加以太网首部 14 + FCS 4（「以太网帧」；IP 数据报不足 46 字节补填充到最短帧 64；超过 1500 提示要分片）→ 物理层前同步码 8；`both` 再逐层拆封，每层说清按哪个字段交给上一层 |
| `frag` | `total=4000`（或 `data=3980`）`mtu=1500` `header=20` `df=0\|1` `id=…` | 每片数据 = ⌊(MTU − 首部) / 8⌋ × 8；逐片把「剩余数据」切成「首部 + 本片数据」并加括号「片k：字节 a~b」，表格逐行填总长度 / 数据长度 / MF / DF / 片偏移；`df=1` 演示丢弃 + ICMP；最多 8 片 |

核对：Wikipedia 的 IPv4 样例首部（`45 00 00 3c 1c 46 40 00 40 06 b1 e6 …`）检验和为 0xFFFF、172.16.10.99 → 172.16.10.12；4000 / 1500 → 1480、1480、1020，片偏移 0、185、370；
3980 字节数据过 MTU 576 → 8 片，每片 552、末片 116、偏移 483；1 字节 UDP 数据 → IP 数据报 29 字节，补 17 字节填充成 64 字节帧；IPv6 压缩写法 6 组用例（含同长取前）。

**跨端**：向量 `spike/anim-vectors.txt` 扩到 159 组（新增 `el` 行：新几种声明的解析结果——方向、分层、字段、分段，老组不多出行；状态摘要加 `bits:` / `packet:`）；
安卓 `AnimVectorsTest` 第一次跑全部一致。安卓 Kotlin 取字段值用 Long（序号 / 确认号是 32 位无符号，Kotlin 的 Int 会溢出）。
布局另加安卓 JVM 测试 `AnimLayoutTest`（假的字宽量法，查各步等高、不越界、id 不重复）。

验证：`spike/anim-test.swift` 372 项（含新元素 / 套件的推演结果与三种宽度下的布局）；`spike/anim-look` 式出图目检（深浅色、窄宽、补间中途帧）；
Mac Debug 包编译通过；安卓 `AnimVectorsTest` + `AnimLayoutTest` 通过。写法说明（`AnimReference.swift`，MCP 原样给）加了两种元素、方向 / 分层、三个套件和一个 SDN 示例；
`skills/unireader-anim-block/SKILL.md` 同步。

**待用户实测**：Debug 包笔记里播放 `kit header … hex=…`、`kit encap`、`kit frag`、SDN 分层图与 `dir=right` 的树；安卓模式1 真机上的同样几块（字体不同，看字段名是否挤、竖排控制位）。

## 15. IP 地址分类与 CIDR（2026-11-17）

用户：「然后就是 IP 地址分类的可视化支持 ABCDE 和 CIDR」。只加套件（`UniAnim/AnimKits5.swift`，安卓 `AnimKits5.kt`），元素沿用 §14 的 `bits` 与 §10 的竖式 `sheet`：
一个地址在竖式里占 35 列（第 p 位在第 p + p/8 列，每 8 位后一列写点），教材「按位与」的竖式照原样画。

| 套件 | 参数 | 内容 |
|---|---|---|
| `ipclass` | — | 五个 `bits` 图（A `0:1, 网络号:7, 主机号:24` … E），一类一步：前导位、第一个字节范围、默认掩码、可指派网络数（A 2⁷−2、B 2¹⁴−1、C 2²¹−1，按谢希仁口径）、主机数；最后一步特殊地址与私有地址 |
| `ipaddr` | `ip=172.16.37.200/20`，或 `ip=… mask=255.255.240.0`，或只给 `ip=`（按类别的默认掩码；D / E 类只讲类别） | 逐字节写二进制 → 前导位判类别（给了 /n 时说明 CIDR 不看类别）→ 掩码一行 → 横线 + 按位与得网络地址 → 主机位全 1 得广播地址 → 可用主机 2ʰ − 2 与范围；/31、/32 单独说；地址恰是网络 / 广播地址、私有 / 环回地址会提一句 |
| `supernet` | `nets=172.18.129.0/24,…`（2~8 个，必须是网络地址） | 上下对齐写二进制，共同前缀标绿、第一位不同的标红，补 0 得聚合地址；算出 /n 比原网络（重叠只算一次）多包含多少地址 |
| `subnet` | `net=192.168.1.0/24` + `n=4`（子网个数）或 `hosts=50`（每个子网的主机数） | 借几位、新前缀与掩码，逐个子网写网络地址（子网号几位标蓝）、可用范围、广播；最多 16 个；说明 CIDR 下全 0 / 全 1 子网号可用（RFC 950 老口径不用） |
| `lpm` | `dst=192.168.1.37` `routes="192.168.1.0/24 R1, 192.168.1.32/27 R2, 0.0.0.0/0 R3"`（1~8 条，下一跳可省） | 每条路由只写前缀那几位，与目的地址逐位比：相同标绿、第一位不同标红；取最长前缀；都不匹配 → 丢弃 + ICMP |

顺带改了竖式的格子下限：9 → 6（字号跟着变小），否则 35 列在 300 点宽里放不下（只影响原先就越界的窄宽度）；首部格式图里名字用最小字号也放不下的窄字段，有值时只显示值（`子网号` 2 位在窄屏上会和值叠在一起）。

核对：172.16.37.200/20 → 172.16.32.0 / 172.16.47.255 / 4094 台；王道例题 172.18.129/130/132/133.0/24 → 172.18.128.0/21（多包含 1024 个地址）；192.168.1.0/24 每子网 50 台 → /26 四个子网；
172.16.0.0/16 分 5 个 → 借 3 位 /19；192.168.1.37 在 /24、/27、/26、/0 里取 /27。`spike/anim-test.swift` 428 项，跨端向量 194 组（安卓全一致），安卓 `AnimLayoutTest` 加了这几个套件。

## 16. 查找树：二叉排序树 / AVL / 红黑树（2026-11-30）

用户：「做一下 AVL 树等树的动画，特别是涉及到旋转的，要比较详细支持」，随后补「还有比如红黑树这些」。

**三个通用的树动作**（不只给套件用，手写也能用；Mac `AnimStructures.swift`、安卓 `AnimEngine.kt`）：

| 动作 | 含义 | 画法 |
|---|---|---|
| `label T[8] "-1"` | 结点右上角的小字（平衡因子、高度…）；`""` 清掉；也能写在第一个 `step` 之前 | 竖着长的树在右上角、横着长的在右下角，小号粗体 + 白底（压住经过的边）；结点标了色时字跟着变色；有小字时树顶多留 8 点 |
| `color T[8] red\|black\|none` | 红黑树结点的颜色，与 `mark` 互不影响；也能写在第一个 `step` 之前 | 实心底（红 = 系统红，黑 = 浅色模式近黑 / 深色模式深灰，免得和背景混在一起）、白色粗体字；`mark` 画成 3 点粗的外圈 |
| `splice T 8` | 只删这一个结点（至多一个孩子），孩子顶上它的位置；有两个孩子报错 | 节点淡出、孩子子树滑上来；指着它的指针变成不指 |

两个孩子的删除用 `swap T[k] T[后继]`（两个值互相飞过去）+ `splice T k`，与教材「用直接后继替代，再删去后继」一致。

**套件**（Mac `UniAnim/AnimKits6.swift`，安卓 `AnimKits6.kt`，逐行照抄）：套件里自带一份二叉树模型，按算法推演，同时写出对应的 anim 动作。

| 套件 | 参数 | 每次操作的步骤 |
|---|---|---|
| `bst` | `insert=[…]` `delete=[…]` `init=[…]`（整数、不重复、树里最多 15 个）`replace=succ\|pred` | 插入：比较路径逐个写出（`50 < 60，往左；…`）→ 插为谁的哪个孩子。删除：找到 → 叶结点直接删 / 只有一棵子树孩子顶上 / 两棵子树：标出直接后继（前驱）的路径 → 交换 → 删去 |
| `avl` | 同 `bst` | 每个结点右上角写平衡因子（左高 − 右高）。插入后一步「自下而上更新平衡因子」（列出变化，自下而上排）并标出最小不平衡子树的根；失衡时：判类型（指针 A / B / C，说明新结点在哪棵子树里 → LL / RR / LR / RL）→ 每次旋转单独一步（说清谁上升、谁下降、哪棵子树改挂到哪，改挂的子树根标橙）→ 更新平衡因子 + 子树高度（插入：恢复为插入前，结束）。删除：从删除位置往上更新，B 取较高的孩子、B 两边一样高按单旋转；旋转后子树变矮就继续往上检查，可能连着调整几次 |
| `rbt` | `insert=[…]` `init=[…]` | 新结点染红 → 父黑：结束；叔红：父、叔染黑，祖父染红，把祖父当新的 z 向上；叔黑（空结点算黑）：LR / RL 先对父旋转转成 LL / RR，再对祖父旋转、交换父与祖父的颜色；z 到根就染黑。指针 z / p / u / g。删除不做（408 只考插入） |

`init=` 先按同一算法静默建好，作为第 0 步。说明文字中英两份。

**核对**：50 30 40 20 10 60 70 65 依次插入 → LR、LL、RR 三次调整，根 40；10 20 15 → RL；8 5 11 3 7 10 12 2 4 6 9 1 删 12 → 先在 11 处 LL、子树变矮后在根 8 处再 LL，根变成 5；
红黑 10 20 30 15 25 5 1 → 一次 RR 旋转 + 两次变色上移；10 5 7 → LR，根 7。`spike/anim-test.swift` 458 项：上面这些 + 每种套件随机 120 组（插入 + 删除），
查最后的树中序有序、AVL 每个结点 |平衡因子| ≤ 1 且写的小字正是平衡因子、红黑树根黑 / 无红红相连 / 各路径黑结点数相同。

**跨端**：向量 210 组（新增 14 组套件 + 树动作 / 报错两组；状态摘要里树结点有小字 / 颜色时多写 `[小字]` / `!red`，老组不变；只有动作与套件列表那两条报错文字因多了新名字而变）。
安卓 `AnimVectorsTest`、`AnimLayoutTest`（加了三条套件）通过。

### 16.4 待用户实测

1. Mac 笔记里放 `kit avl insert=[50, 30, 40, 20, 10, 60, 70, 65] lang=zh`：平衡因子位置是否压到边 / 相邻结点；旋转时结点滑动、边跟着走是否看得清；A / B / C 指针是否挤。
2. `kit avl init=[8, 5, 11, 3, 7, 10, 12, 2, 4, 6, 9, 1] delete=[12]`（连着两次旋转）、`kit bst … delete=[…]`（交换 + 删去）的观感。
3. `kit rbt insert=[10, 20, 30, 15, 25, 5, 1]`：深浅色下红 / 黑结点与标色外圈是否分得清。
4. 窄宽度（笔记栏窄时 11 个以上结点）小字是否挤成一团。
5. 安卓模式1 同样几块（字体不同）。


## 17. B 树 / B+ 树（2026-12-01）

用户：「unireader 的 B 树和 B+ 树有动画支持吗？」→ 现状没有（§16 的 `BTree` 是二叉树模型）→ 用户：「补充上」。

### 17.1 为什么另起一种元素，不扩展 `tree`

B 树结点里有**多个关键字**，演示的要点正是关键字的去向：分裂时中间关键字上升、借关键字时父子交换、合并时分隔关键字下降。
现有 `tree` 一个结点只有一个值、按值找结点，`swap` 只能交换两个结点的值；硬塞进去要改 `AnimTreeNode` 与树的状态摘要格式，
§16 那 210 组跨端向量会跟着变。所以新加元素 `btree`，`tree` 一行不动，老向量不变。

### 17.2 元素 `btree`

```
btree T [order=3] [leaves=linked] [dir=down|up] = (30 (10|20) (40|50))
```

- 括号写法同 `tree`（复用 `parseTree`）：结点值里用 `|` 分隔多个关键字，`(30 (10|20) (40|50))` = 根 30，两个孩子 10|20、40|50。不写 `=` 就是空树。
- `order=m`：阶数，只用来校验写法（关键字不超过 m−1 个；`leaves=linked` 不超过 m）；不写 = 不校验。阶数写在套件的标题里（「3 阶 B 树：…」），元素名旁不另标。
- `leaves=linked`：叶子之间画从左到右的横向箭头（B+ 树）。原定的「头指针」小标记没做：顺序查找的说明里写了从最左边的叶子开始，画面上逐个标亮叶子。
- 关键字有稳定身份（值相同的两个关键字是两个身份，B+ 树里内部结点的索引和叶子里的同值关键字互不干扰）。

**画法**：一个结点 = 一行圆角格子，每个关键字一格（格宽按最长关键字定，全树统一）；孩子的边从格子之间的缝里引出
（第 i 个孩子接第 i 个缝，B+ 的 408 写法接第 i 格的正下方，见 17.4）。层与层的间距沿用 `treeLevel`；宽度不够时格子缩到最小字号，
再不够就像 `tree` 一样整体缩放。关键字飞到别的结点时按身份配对，画成「从旧格子滑到新格子」，结点本身按结点 id 配对、宽度跟着变。

### 17.3 动作

目标写法（实现时定稿）：`T[25]` = 关键字 25（同值有多个时取**离根最近**的、同层取最左），`T[25/2]` = 第 2 层（根是第 0 层）的那个
（B+ 树里分支结点的索引与叶子同值，套件一律带层号）；`T[@25]` = 关键字 25 所在的**整个结点**；`T[@<30]` / `T[@>30]` = 关键字 30 左边 / 右边的孩子
（B 树删到结点空了，空结点里没有关键字可写，只能借父结点里的关键字指过去）。动作参数里的结点也照这套写（`borrow T <20 right`）。

| 动作 | 含义 |
|---|---|
| `mark` / `unmark` / `label` | 同别的元素；`T[k]` 标一格，`T{k}` 标整个结点（查找路径一层亮一个结点、结点里再亮比较到的那一格） |
| `insert T 25 into 20` | 把 25 按大小插进 20 所在的结点；空树时 `insert T 25` 建根 |
| `remove T 25` | 从所在结点删去 25（只删关键字，结点空了也留着，等 `merge` 收拾） |
| `split T 20 at 30 [copy]` | 把 20 所在的结点在 30 处一分为二：30 左边的留下、右边的成为新的右兄弟，30 上升到父结点（没有父结点就长出新根）；`copy` = 30 同时留在右半边（B+ 叶子分裂） |
| `merge T 20 40` | 20 所在结点与右兄弟 40 所在结点合并，父结点里夹在中间的分隔关键字降下来（B+ 叶子合并加 `drop`：分隔关键字直接删掉）；父结点是根且被拿空 → 合并出的结点成为新根 |
| `borrow T 20 left\|right` | 20 所在结点向左 / 右兄弟借一个：父结点的分隔关键字降下来，兄弟的边上一个升上去；内部结点连带把兄弟的那棵子树改挂过来 |
| `set T[30] = 35` | 改关键字的值（B+ 树更新索引） |

### 17.4 套件

| 套件 | 参数 | 每次操作的步骤 |
|---|---|---|
| `btree` | `order=3~7` `insert=[…]` `delete=[…]` `search=[…]` `init=[…]`（整数、不重复、最多 30 个） | 查找：自根而下，每层写出「k 在 a 与 b 之间 → 第 i 棵子树」，到叶子仍没有 = 查找失败。插入：先查找定位到叶子 → 插入 → 关键字数超过 m−1 时分裂（写出中间位置 ⌈m/2⌉），上升后父结点也满了就继续分裂，到根则树长高一层。删除：在内部结点时先换成直接前驱 / 后继（同 `bst` 的 `replace=`）→ 叶子删去后不足 ⌈m/2⌉−1 个时：兄弟够借就借（写出为什么能借），都不够就与兄弟合并，父结点因此不足时继续往上，根被拿空则树变矮 |
| `bplus` | 同上（写法见 17.5 待定） | 查找两种都演示：自根随机查找（到叶子才算找到）、从叶子头指针顺序查找；插入：叶子分裂（`split … copy`），索引跟着改；删除：见 17.5 |

`init=` 先静默建好作为第 0 步；说明文字中英两份；生成的文字与安卓 `AnimKits7.kt` 逐字相同。
借关键字先看右兄弟、再看左兄弟；都借不了时与右兄弟合并（没有右兄弟才与左兄弟）。

### 17.5 用户拍板（2026-12-01，三条都按默认）

1. **B+ 树按哪种定义**：
   - (a) **408 / 国内教材写法**：结点里关键字个数 = 子树个数，分支结点里每个关键字是对应子树的**最大值**；
   - (b) **国外教材写法（CLRS / 维基）**：n 个关键字、n+1 棵子树，和 B 树一样夹在缝里，叶子分裂时把右半边第一个关键字复制上去。
   408 考的是 (a)；默认按 (a)。
2. **B+ 树删除做不做**：408 一般只考 B+ 的概念与两种查找，插入偶尔考，删除几乎不考；默认 `bplus` 做查找 + 插入，删除先不做（同 `rbt` 只做插入）。
3. **B 树删除**：内部结点的关键字默认换成**直接前驱**（王道书的写法），可用 `replace=succ` 改成后继。

### 17.6 实现与验证

- Mac：`AnimText`（解析 `btree`、新动作、`T{k}` 目标）、`AnimStructures`（`AnimBTreeState` + 动作）、`AnimLayout+Structures`（格子 / 缝里引边 / 叶子链）、
  `AnimReference`（写法全文）、新文件 `AnimKits7.swift`；skill `skills/unireader-anim-block` 补一节。
- 安卓：`AnimText.kt` / `AnimEngine.kt` / `AnimLayout.kt` / `AnimPainter.kt` 逐行照抄，新文件 `AnimKits7.kt`。
- 测试：`spike/anim-test.swift` 加核对（每种套件随机 120 组：每个结点关键字数在界内、中序有序、所有叶子同层、B+ 叶链串起全部关键字且有序、
  分支关键字 = 子树最大值）；`spike/anim-vectors.txt` 加 btree / bplus 若干组，安卓 `AnimVectorsTest`、`AnimLayoutTest` 通过。
- 核对用的经典例子：3 阶 B 树依次插入 1~10、5 阶 B 树王道例题的插入 / 删除（借、合并、根变矮各一次）。

### 17.7 实现记录（2026-12-01）

**文件**：Mac `UniAnim/AnimBTree.swift`（状态 `AnimBTreeState` / `AnimBNode` / `AnimBKey` + `applyBTree`，在 `applyStructure` 最前面先过一遍）、
`AnimLayout+Structures.swift` 的 `btreeItems`、`AnimKits7.swift`（`BKitGen`：结点、关键字都是对象，身份与画面上的 id 一致）、`AnimReference` 补元素 / 动作 / 套件三处；
安卓 `shared/anim/AnimBTree.kt`、`AnimKits7.kt`，`AnimText` / `AnimEngine` / `AnimLayout` 对应处逐条照抄（本端状态是就地改的，每个动作都先校验完再动手，出错时状态不变）。

**画法**：边的两端各挂一个看不见的零大小框（`ga父.子` / `ta子`），补间时端点跟着框走，结点变宽、分裂时边始终连在缝上；叶子链同理（`lr` / `ll`）。
关键字有自己的身份：分裂时上升的关键字、借关键字时上下交换的两个、合并时降下来的分隔关键字，画面上都是飞过去。删空的结点画成虚线框。

**核对**：3 阶 B 树依次插入 1~10 → 根 4、第二层 [2] [6, 8]；删 4 → 前驱 3 替换 → 合并 → 向右兄弟借，根 6；5 阶 B 树（王道例题的 20 个关键字）删 16 → 连着两次合并、根变矮成 [4, 7, 13, 20]；
3 阶 B+ 树插入 10 20 30 40 50 60 70 25 80 → 根 [40, 80]，插 50 / 60 / 70 / 80 时沿途索引改成新的最大值。
`spike/anim-test.swift` 505 项：手写动作（插入 / 分裂 / 留空结点 / 借 / 合并 / B+ 分裂 copy / 层号写法 / 16 条报错）+ 上面的例子 + 每种套件随机 120 组
（B 树：关键字个数在界内、叶子同层、中序有序；B+ 树：叶子同层、叶子链有序、分支关键字 = 子树最大值、非根分支至少 ⌈m/2⌉ 棵子树；`init=` 静默建的树与逐个插入相同）。

**跨端**：向量 224 组（新增 12 组套件 + 手写动作 / 报错两组；状态摘要多一行 `btree:`，只在有 btree 时写，老组不变；只有动作与套件列表那两条报错文字因多了新名字而变）。
安卓 `AnimVectorsTest`（逐行比 224 组）、`AnimLayoutTest`（加了四条）通过。

### 17.8 待用户实测

1. Mac 笔记里放 `kit btree order=3 insert=[1, 2, 3, 4, 5, 6, 7, 8, 9, 10] delete=[4] lang=zh`：分裂时关键字飞上去、结点变宽时边跟着走是否看得清；删空的虚线框是否明显。
2. `kit bplus order=3 insert=[10, 20, 30, 40, 50, 60, 70, 25, 80] search=[25, 35] lang=zh`：叶子链箭头、两种查找的标亮顺序。
3. 窄宽度下 30 个关键字的大树（整体缩小）字是否还看得清。（2026-12-10 用户定修：320 宽时下层相邻结点的两位数关键字压在一起——缩小后关键字字号按格宽定、在 10 与 8 之间，字框不再往格子外多给 4 点；Mac / 安卓同改，模块测试 `AnimCrowdingTests`、安卓 `AnimLayoutTest.narrowBTreeKeysDoNotOverlap`。布局坐标不进跨端向量，向量重生成无变化。「看得清」的观感仍归用户）
4. 结点在水平方向滑动时会像数组交换那样稍微走一点弧线（与现有的树一致），若觉得晃可以单独给 B 树关掉。
5. 安卓模式1 同样几块（字体不同）。
