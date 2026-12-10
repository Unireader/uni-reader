# GRAPHER-BLOCK-PLAN — 笔记里的函数图形（```grapher 块）

> 2026-10-14。用户：「能不能把绘图能力集成到 UniReader 里……阅读数学公式时让 AI 创建一个函数图形，我会理解得更多。」
> 拍板：**围栏代码块 + 点击进入操作 + 保存视角**（方案 B），之后再做 PDF 页面上的图形批注（方案 C，复用同一份文字与渲染）。

## 现状摘要（2026-12-01 对照代码核对，2026-12-10 再核对一次）

**是什么**：Markdown 笔记里语言为 `grapher` 的围栏块，一行一个图层（`space`、`param`、`view:`、`surface`、`point`、`tangent-plane`…）；光标不在块里时画成图，点一下进入操作（转 / 缩放 / 参数滑块 / 播放），「保存视角」只回写 `view:` 与 `param` 行的数，「编辑文字」露出源码。文字是唯一真源，安卓端只显示文字（§1）。

**代码落点**
- 本仓库：2026-12-02 换引擎（markdown-engine-native）后，grapher 块是引擎包的**自定义块**（`MDCustomBlocks`）：`Sources/Markdown/FencedBlocks.swift` 的 `GrapherBlockProvider`（`NoteCustomBlocks.make` 注册，与 anim 块共用这一套）——编辑区（`MarkdownEditorView`）里在块的地方放 `GrapherBlockView`（外面套能收起 / 展开的标题栏 `FoldableBlockView`，§8），只读处（`MarkdownStaticView`：批注气泡、Agent 回复、习题）画静态图；`Sources/Markdown/GrapherBlocks.swift` 只剩 `GrapherBlock` 与静态图缓存 `GrapherImageCache`（24 张封顶）。原来的 `GrapherFencedRenderer`、`FencedBlockScan` / `FencedBlockOverlay` / `NoteFencedRenderer`、表格右键菜单 `TableEditMenu` 都随旧引擎去掉了。skill `skills/unireader-grapher-block`（§2、§3）。
- MCP（2026-12-07）：`get_graph_reference` / `render_graph`（`Sources/MCP/MCPTools+Graph.swift`），Agent 不用再另接 grapher-ng 的 MCP（§7）。
- 依赖：同级目录 `../grapher-ng`（`GrapherKit` / `GrapherRender` / `GrapherEmbed` 三个 framework，`project.yml` 用工程引用）（§2、§4）；Markdown 引擎是自家的 markdown-engine-native（版本钉在 `scripts/build-mdcore.sh` 的 `MDCORE_TAG`），原来那个引擎 fork 与它的 `FencedBlockRenderer` / `renderedBlockFrames` 已不用。

**硬规则 / 坑**
- 块在哪、什么时候建视图、光标进块露出源码，都由引擎管（源码一改引擎就换一个新块、新视图）；本仓库只报高度、给视图、给静态图（§3 的扫描与覆盖层是旧引擎时的做法）。
- 「保存视角」回写经引擎的 `context.replaceSource`，一步撤销（§3 写的文字视图标准流程是旧引擎时的做法）。
- 高 = 宽 / `aspect:`（默认 3:2），由静态图的尺寸算（§3）。
- 只有整篇笔记编辑区有交互，批注框 / 气泡是静态图；安卓不支持（§3）。
- 发布前：`../grapher-ng` 必须与本仓库同级；许可证 GPL-3.0-or-later 与 AGPL-3.0 合并后按 AGPL 发布，发布日志写一句；Release 包多三个 framework（§4）。

**没做**：PDF 页面上的图形批注（方案 C）、气泡 / 批注框里可点、导出 PDF / HTML 时块的处理（§6）。

**已验证**（2026-10-14，Debug 包）：§5 各项。覆盖层后来抽成公共的（ANIM-BLOCK-PLAN §4.2），2026-12-02 又整个换成引擎的自定义块；按新接法把 §5 各项重新走一遍的结果本文档没有记录。

### 核对发现（待用户确认）
- §2 表与 §3 里的 `GrapherBlockScan` / `GrapherBlockOverlay` 已改成公共的 `FencedBlockScan` / `FencedBlockOverlay`（见 ANIM-BLOCK-PLAN §4.2），已在 §2 加更正。
- 2026-12-10 再核对：那两样连同 `GrapherFencedRenderer` 都已随换引擎去掉，现在是 `GrapherBlockProvider`（`FencedBlocks.swift`），§2、§3 已加「现状」。
- 「§4 发布前必须做」第 2、4 条（同级仓库、三个 framework 打进包）在本次没有去跑打包脚本确认。


## 1. 它是什么

Markdown 笔记里写一个语言为 `grapher` 的围栏块，里面是几行文字，一行一个图层：

````
```grapher
space
param s = 0.8 [-2, 2]
view: azimuth=30 elevation=30
surface S: (x^2 + y^2)/4; opacity=0.6
point P: s; 0.5; (s^2 + 0.25)/4
tangent-plane: of=S; at=s, 0.5; color=orange
```
````

- **光标不在块里**：源码折起来，显示成一张图（暗 / 亮跟着笔记）。**点一下**图进入操作状态：描边、右上角小工具条、
  底下每个参数一根滑块（带播放）；拖动转（3D）/ 平移（2D），滚轮 / 捏合缩放，双击回到文字里写的视角。点块外或 Esc 退出。
- **「保存视角」**把当前视角和参数值写回块里（只改 `view:` 行与 `param` 行的数，别的字不动；可撤销）。
- **「编辑文字」**把光标放进块，源码露出来，随便改；光标出来图又盖上。
- 文字是**唯一的真源**：文件里就是这几行字，Obsidian 里看到的是一个普通代码块；安卓端（没有 Grapher）也只会看到文字。
- 写法全文：Grapher NG 的 `GrapherText.reference`（它的 MCP `get_text_reference`）。AI 写完用它的 `render_text` 看图、查错。

## 2. 谁做什么（三个仓库）

| 仓库 | 改了什么 |
|---|---|
| `grapher-ng` | `GrapherKit`：`GrapherText`（文字 ↔ 文档、按行报错、`patch` 回写）；`GrapherRender`：`GraphSnapshot.image(text:…)`；新 framework `GrapherEmbed`：`GrapherBlockView`（见 `../grapher-ng/docs/embedding.md`）；MCP `get_text_reference` / `render_text` |
| `swift-markdown-engine`（fork） | `FencedBlockRenderer`（某种语言的围栏块画成图，光标进去露出源码）、`NSTextView.renderedBlockFrames`（查图画在哪，好盖实时视图）；2026-10-20 并进 `xvan` 分支，tag `0.14.0-xvan.7` |
| `uni-reader`（本仓库） | `Sources/Markdown/GrapherBlocks.swift`：`GrapherFencedRenderer`（静态图 + 缓存）；找块与在编辑区每张图上盖 `GrapherBlockView` 的覆盖层现在是公共的 `FencedBlockScan` / `FencedBlockOverlay`（`Sources/Markdown/FencedBlocks.swift`，与 anim 块共用，原名 `GrapherBlockScan` / `GrapherBlockOverlay`）（2026-12-01 核对更正）；`MarkdownDocView` 挂上它；`fittingLatex` 顺带让批注框、气泡也显示静态图；MCP 说明加一句；技能 `skills/unireader-grapher-block`。现状：换 markdown-engine-native 后是 `FencedBlocks.swift` 的 `GrapherBlockProvider`（引擎包的自定义块），`GrapherBlocks.swift` 只剩 `GrapherImageCache`；引擎 fork 那一行也不再适用 |

## 3. 实现要点

- **引擎只画静态图**，所以气泡 / 批注框里看到的是静态图（`GrapherImageCache`：文字 + 宽度 + 深浅色为键，24 张封顶）。
  引擎在翻转坐标里用 `image.draw(in:)`；用小程序实测过：普通位图图片与「翻转」包装的图片画出来都是正的，代码里保留了包装（无害）。
- **实时视图盖在图上**：`GrapherBlockOverlay` 是整篇笔记编辑区（`MarkdownDocView`）的辅助，不是 SwiftUI。找到编辑区的 `NSTextView`，
  用 `renderedBlockFrames(in: 视口范围)` 查每张图的位置，只给视口里的块建 `GrapherBlockView`（几十个 Metal 视图太重），
  滚出去拆掉；光标进块 → 引擎露出源码 → 查询里没有这块 → 视图拆掉。视图是 `NSTextView` 的子视图，跟着文字一起滚。
  刷新触发：文字变、选区变、文本视图尺寸变、滚动、`box.$text` 变（外部改动 / MCP 写入）；合并成一次，再补一次等排版落定。
- **改回正文走文字视图的标准流程**（`shouldChangeText` → `replaceCharacters` → `didChangeText`）：可撤销，绑定与自动存盘照常。
- **块的定位**不用字符偏移存（打字会挪）：每次按当前正文重新扫（`GrapherBlockScan`，配对规则同引擎——开：以 ``` 开头的行；关：之后第一个以 ``` 开头的行）。
- **宽度**：文本容器宽夹在 200～640pt，高 = 宽 / `aspect:`（默认 3:2）。宽度变 → 渲染器指纹变 → 引擎重排。
- **只在整篇笔记编辑区有交互**；批注框 / 气泡是静态图。安卓端不支持（文字原样显示）。

> 现状（2026-12-02 换 markdown-engine-native 后）：上面的覆盖层、`renderedBlockFrames` 查位置、按正文重扫找块、走文字视图标准流程回写都随旧引擎去掉了。
> 现在引擎按 `GrapherBlockProvider.height` 给块留地方，编辑区里放 `makeView` 给的视图（`GrapherBlockView`，套可折叠标题栏），只读处画 `snapshot`；「保存视角」经 `context.replaceSource` 写回（一步撤销）。「只在编辑区有交互、只读处是静态图」这一条不变。

## 4. 🔴 发布前必须做的事

1. ~~引擎依赖是本地路径~~：2026-10-20 已做——`feat/fenced-block-renderer` 接到 `xvan` 最新之后（多带进 Perch 那边 24 个提交：
   表格就地编辑等，App 补了表格右键菜单 `TableEditMenu`），`swift test` 759 项全过，推送并打 `0.14.0-xvan.7`，`project.yml` 已换回 `url` + `exactVersion`。
2. `project.yml` 用工程引用 `../grapher-ng/GrapherNG.xcodeproj`：两个仓库必须在同一级目录。`scripts/package.sh` / `release.sh` 在干净机器上要先能构建 `grapher-ng`。
3. **许可证**：Grapher NG 是 GPL-3.0-or-later，本项目 AGPL-3.0。两者可以合并（GPLv3 §13 / AGPLv3 §13），合并后的整体按 AGPL 发布；
   两个仓库版权人都是你。发布日志里写一句。
4. Release 包里会多三个 framework（GrapherKit / GrapherRender / GrapherEmbed）和它们的本地化文字；签名公证照常。

## 5. 已验证（2026-10-14，Debug 包，测试工作区 + 真实窗口）

- 3D / 2D 块折成图；深色笔记里深色图；点一下进入操作状态（描边、工具条、滑块）；拖动转视角；「保存视角」把
  `view: azimuth=-25.0039 elevation=11.6654` 写进块（`read_markdown` 读得到），重启 App 后视角还在；
  「编辑文字」露出源码；平面图 `width=8` 取景正确、刻度文字不再上下颠倒。
- Grapher NG 里 `GrapherBlockViewTests`（模拟点击 / 拖动 / 存回）、`GrapherTextTests`、`GrapherTextRenderTests`；引擎里 `FencedBlockRendererTests`。

## 6. 没做 / 之后

- 方案 C：PDF 页面位置上的图形批注（复用 `GrapherText` 与 `GrapherBlockView`，批注模型要加一种）。
- 气泡 / 批注框里也能点（目前静态图）。
- 导出 PDF / HTML 时块的处理（现在导出的是文字）。
- 块里 `view:` 的 2D `width` 保存后，窗口宽度很不一样时看到的范围也会变（按宽度定，不是按像素）。

## 7. Agent 写块用的 MCP 工具（2026-12-07）

原先 Agent 要另接 Grapher NG 自己的 MCP（`get_text_reference` / `render_text`，Grapher NG 得开着）才能读写法、出图查错；
没接时 `MCPGuidance.graphs` 只让它写最简单的一两行。App 本来就链接了 GrapherKit / GrapherRender，现在 UniReader 自己的 MCP 直接给两个工具：

| 工具 | 做什么 |
|---|---|
| `get_graph_reference` | `GrapherText.reference` 原文，前面加一段 UniReader 里的说明；原文里的 `render_text` 换成 `render_graph`（`get_reference` 是 Grapher NG 的公式写法全文，这边没有，开头说明） |
| `render_graph(text, width?, dark?, step?)` | 出图走笔记静态图同一条路（`GraphSnapshot.image(text:…)`，倍率 2，`quality: .full`）；按行报错（公式错的那行仍算一个图层，只是画不出）；`step` 从 1 起画讲解那一步（笔记里不分步，一般不用） |

- 提示词：`MCPGuidance.graphs`（MCP `instructions` 与 App 内 Agent 面板上下文共用）改成「先 `get_graph_reference`、写完 `render_graph` 看图、再 `edit_markdown`」；技能 `skills/unireader-grapher-block` 同步改。
- 测试：界面测试 `Tests/UniReaderTests/GraphToolTests.swift`（写法说明里没有 `render_text`；心形线出图有红色曲线像素、尺寸 = 宽×2 / 3:2；错行按行号报；无讲解时要第 1 步报参数错；两个工具登记进服务）。
- 缺口（Grapher NG 那边）：公式写法全文（函数表、易错点）在 Grapher NG 的 App 目标里（`MCPTools.reference`），GrapherKit 里只有图层写法，所以这边给不了函数全表；Agent 写错公式靠 `render_graph` 按行报错改。

## 8. 块的折叠（2026-12-07）

用户：「做一下 grapher 和动画的折叠支持，点卡再完全显示，不然很占位置」。定：**默认展开、记住状态**；只读处（气泡、Agent 回复）不折叠。

- 状态：`FencedBlockFold`（`UniCore/Markdown/`），只记收起的块，放 UserDefaults（`noteBlocks.collapsed`，最多 2000 块），不改正文、不同步。
  块按「语言 + 规整后的文字」的 SHA-256 认；grapher 去掉 `view:` / `param` 行再认（存视角不让块自己展开）；文字相同的两块一起收起展开。模块测试 `FencedBlockFoldTests`。
- 视图：`FoldableBlockView`（`Sources/Markdown/`），标题栏 24pt = 系统展开三角 + 标题（anim 用 `title`，否则「函数图形」/「分步演示」），点标题栏任何地方切换，收起时内容只藏不拆。界面测试 `FoldableBlockViewTests`。
- 接法（`FencedBlocks.swift` 的 `FoldableBlocks`）：编辑区的两个提供者（`GrapherBlockProvider(foldable: true)`、`AnimBlockProvider(withControls: true)`）`makeView` 包一层 `FoldableBlockView`，
  `height` 按状态报（收起 = 标题栏 24pt，展开 = 标题栏 + 图）；点标题栏 → 记状态 → `context.remeasure()`（引擎 v0.37.0 起：重新问高度、重排，**视图保留**，下面的内容跟着移）。
  只读处（`live: false`）不套标题栏、高度照旧。
- 界面测试 `FoldableBlockViewTests.testEditorFoldMovesContentBelowAndRemembers`：真编辑区里点标题栏 → 块缩成 24pt、下面的 anim 块上移同样的量、视图是原来那个、状态记下；再点复原；重开编辑区仍是收起的。
- 引擎按「语言 + 源码」给块编号：一篇里两块源码完全相同时是同一个编号；折叠状态这边本来也按文字认，两块一起收起展开，与之一致（引擎会话说需要分开可以改，目前不需要）。
