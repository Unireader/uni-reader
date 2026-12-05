# 阅读区（`Sources/Reader/`）只读审查报告

审查日期：2026-12-05，分支 `perf/round1`（提交 6275f2c）。范围：`Sources/Reader/` 全部 34 个文件（12352 行）。
只读，没有改仓库里任何文件。下面每条都给了文件:行号；「证据」一栏是实际跑过的 grep。
`docs/CLEANUP-NOTES.md` 里已经记过的不重复展开，只在相关处写「见 CLEANUP-NOTES x.y」。

性能这轮刻意做的几样（`relayout { }`、`isWheelZooming`、`realize` 里视口外的页后台画笔迹、`PageInkLayer.append`、
`PageLayerGroup.layoutLive` 的整像素对齐）本身不算补丁，下面只在发现**真实缺口**时提到（见 G.1、G.2）。

---

## A. 没用的代码 / 调试遗留（17 条）

| # | 位置 | 问题 | 证据 | 建议 |
|---|---|---|---|---|
| A1 | `ReaderView+Actions.swift:475` `revealNoteBubble(_:)` | 没有任何调用。同样的事由 `ReaderView.revealNote(_:)`（`ReaderView.swift:779`）做 | `grep -rn 'revealNoteBubble' Sources spike` → 只有定义这一行 | 删 |
| A2 | `ReaderView.swift:155` `activeHighlight` + `ReaderSupportTypes.swift:28-33` `HighlightTap` | 只写不读：`ReaderView+Menus.swift:86/98/319` 三处都是赋值或清空，没有一处读它 | `grep -rn 'activeHighlight\|HighlightTap' Sources` → 4 处赋值 + 定义，无读取 | 连同类型一起删 |
| A3 | `ReaderLayers.swift:237` `PageLayerGroup.pageIndex` | 只写不读（`ReaderView.swift:590` 写、`ReaderLayers.swift:360` 复位） | `grep -rnw 'pageIndex' Sources/Reader Sources/SelfTest`（排除 `TOCEntry.pageIndex`）→ 只有这 3 行 | 删 |
| A4 | `ReaderSupportTypes.swift:159` `LassoHandle.isCorner` | 没人用（`ReaderView+Lasso.swift:87`、`ScratchPadNSView.swift:1088` 都是直接写 `case .tl, .tr, .bl, .br`） | `grep -rn 'isCorner' Sources` → 只有定义 | 删，或让两处 switch 改用它 |
| A5 | `ReaderScrollView.swift:31,82` `shouldSwallowWheel` | 从没被赋值，注释还写着「第 2 步」 | `grep -rn 'shouldSwallowWheel' Sources` → 只有声明与调用处 | 删 |
| A6 | `Pane/ReaderPaneController.swift:812-817` `PopoverCloseRelay` | 整个类没人用 | `grep -rn 'PopoverCloseRelay' Sources spike` → 只有定义 | 删 |
| A7 | 笔迹「快速描边」整条路径：`ReaderLayers.swift:44-46` `PageInkLayer.fast`（恒为 false）→ `ReaderLayers.swift:187-189` 分支、`InkRenderCG.swift:142-185` `drawStrokesFast`、`InkRenderCG.swift:203-222` `thinnedScreenPoints`、`InkRenderCG.swift:23-34 / 63-74 / 107-118` `drawStroke(fast:)` 的三段分支 | 约 85 行死代码。`fast` 从来没被设成 true；`drawStroke` 的 6 个调用方（含 MCP、草稿纸、spike）都不传 `fast: true` | `grep -rn 'fast: true\|\.fast = \|fast = true' Sources spike` → 无结果；`grep -rn 'drawStrokesFast\|thinnedScreenPoints' Sources spike` → 只在这条死路径里互相引用 | 整条删掉，`drawStroke` 去掉 `fast` 参数（见 C 里 `drawStroke` 的拆分） |
| A8 | `ScrollFollower.swift:10,14` `ObservableObject` + `@Published isActive` | 没有任何订阅者（注释说「View 据此挂/摘 TimelineView 帧驱动」，那是 SwiftUI 时代） | `grep -rn '\$isActive\|follower\.\$' Sources spike` → 无结果 | 改成普通 `final class` + `private(set) var isActive` |
| A9 | `ReaderView.swift:51-52` `scrollerBottomInset`、`Rack/PenRackNSView.swift:263` `place(…bottomInset:)` | 外面从没设过，恒为 0（注释自己写着「恒为 0；留着给将来」） | `grep -rn 'scrollerBottomInset' Sources`（排除 ReaderView.swift）→ 无结果；`ReaderPaneController.swift:655,657` 两处调用都传 `bottomInset: 0` | 删参数（为「将来」留的口子不留） |
| A10 | `ReaderView.swift:50` `panelInset` 及其整条路径（`applyInsets` 的 right、`ReaderPaneController.swift:617-623`、`ReaderView+Overlay.swift:359` 的 `trailingInset`、`ReaderView+Canvas.swift:26-28` 的扣减、`ReaderClipView` 的 right） | 注释与 `APPKIT-REWRITE-PLAN.md` 现状摘要都写明 Inspector 是真分栏、「`contentInsets.right` 恒为 0」；这条路「留着，将来再有叠在阅读区上的面板可以直接用」 | `ReaderPaneController.swift:619-622` 注释原文；`APPKIT-REWRITE-PLAN.md:18` | 由用户定：要么删干净，要么在文档里写成正式的扩展点（现在每处注释都还写「右侧 AI 面板」，见 E2） |
| A11 | `ReaderBubbleViews.swift:4` `import SwiftUI` | 文件里没用到任何 SwiftUI 符号；红线 2 规定 SwiftUI 只许出现在 `Sources/Settings/` | `grep -n 'Color\b\|some View\|@State\|Binding\|NSHostingView' Sources/Reader/ReaderBubbleViews.swift` → 无；`grep -rln '^import SwiftUI' Sources/Reader` → 只有这一个文件 | 删这一行（在 Mac 上编一次确认） |
| A12 | `ReaderView+Follow.swift:95` `beginMatchPulse()` | 只是转调 `beginMatchPulseAnimation()`（`ReaderView+Marks.swift:148`），唯一调用方 `ReaderView+Follow.swift:90` | `grep -rn 'beginMatchPulse' Sources` | 合成一个函数 |
| A13 | `ReaderLayers.swift:287-289` `liveFullLayerForDebug`（UserDefaults 键 `debugLiveInkFullLayer`） | 2026-12-05 排查「写几笔闪一下」留的对照开关；而且 `layoutLive` 每来一个笔点都读一次 UserDefaults | `grep -rn 'liveFullLayerForDebug\|debugLiveInkFullLayer' Sources` → 只在 ReaderLayers.swift | 用户已确认不闪（CLEANUP-NOTES 六.1），删 |
| A14 | `ReaderView.swift:96` `nightFlipTo: Bool?` | 存的值从没被读，只看「有没有」（`ReaderView+Render.swift:372-374`） | `grep -rn 'nightFlipTo' Sources` | 改成 `nightFlipPending: Bool` |
| A15 | 网页 AI 入口：`ReaderView+Snip.swift:10`（`aiProviderName`）、`:180-209`（`finishSnipToConsult`）、`:256-292`（`askAIAboutSelection` / `discussPageWithAI`）、`ReaderView+Menus.swift:47-53,70-77`、`ReaderView+Snip.swift:90-93` | `AIPanelModel.available = false`（`Sources/AI/AIPanelModel.swift:262`），这些分支永远走不到。STRUCTURE 写着「代码留着」 | `grep -n 'static let available' Sources/AI/AIPanelModel.swift` | 用户定：确定不再启用就整块删（连同 `aiWebInputHasFocus`、`SnipTarget.consult`） |
| A16 | 自测计数 `ink.layer.px`（`ReaderLayers.swift:67,99`） | 自测没有读这个计数（其余 18 个计数都有人读） | `grep -rhoE '"ink\.[a-zA-Z.]+"' Sources/SelfTest \| sort -u` → 没有 `ink.layer.px` | 不读就删，读就加进自测 |
| A17（范围外，顺带） | `spike/appkit-reader-spike.copy.swift` | 7 月的 spike 复制品，与 `appkit-reader-spike.swift` 几乎一样 | `ls -la spike/appkit-reader-spike*` | 删 |

没有发现被注释掉的代码，也没有 TODO / FIXME / 「临时」标记（`grep -rnE 'TODO\|FIXME\|临时\|暂时' Sources/Reader` 只命中描述用语）。

---

## B. 重复代码（18 条）

**B1 框选（lasso）逻辑写了四份**（价值最高）
- 本机页内：`ReaderView+Lasso.swift:15-37`（选中框 / 手柄命中 / 预览变换）、`:75-98`（缩放预览）、`:118-145`（多边形命中）、`:149-208`（移动 / 缩放提交）、`:289-328`（删除 / 粘贴）；手柄 10pt、框内 8pt 的判定在 `ReaderView+Input.swift:215-220`。
- 本机草稿纸：`Scratch/ScratchPadNSView.swift:1025-1039`（`displayBox` / `ghostPoint`，与上面逐行相同：外扩 6、最小 16）、`:1042-1060`、`:1075-1099`（`updateScaleGhost`，与 `updateLassoScaleGhost` 逐行相同，连夹取 `0.05…20` 都一样）、`:1115-1210`、`:1312-1315`（手柄外框 lo/hi，与 `ReaderView+Lasso.swift:235-237` 相同）、`:1299-1304`（光晕，与 `ReaderView+Lasso.swift:246-258` 相同）。
- 平板页内：`Sources/App/AppModel.swift:704-820`（`applyLassoMove` / `applyLassoScale` / `lassoHits` / `lassoApply`）。
- 平板草稿纸：`Sources/App/AppModel+Scratch.swift:90-135`。
- 用户记忆里「笔迹编辑的三条权威路径」就是这个病。
→ 拆成两层：① 纯几何 `LassoGeometry`（选中框外扩、手柄命中、按手柄算缩放比、预览变换、手柄外框），两个视图共用；
② 模型层操作（命中 / 平移 / 缩放 / 删除 / 粘贴，参数是「页内归一化 + x 区间」或「画布坐标」两种空间），放在 `DocSession`（或 `InkSelectionOps`），本机与平板四条路都调它。

**B2 框选 / 粘贴提交后的收尾两套做法**：本机写 `refreshCanvasMargin()` + `if session.id == app.padSession?.id { app.broadcastStrokes(); app.broadcastNotes() }`（`ReaderView+Lasso.swift:176-177, 206-207, 296-297, 326-327`，`ReaderView+Actions.swift:230`），平板那条写 `s.inkMovedRev &+= 1` + 同样的广播（`AppModel.swift:810,818,855,880`），而阅读区本来就订阅了 `inkMovedRev`（`ReaderView+Follow.swift:140-143`）。
→ 一个 `session.inkEdited()`：自增 `inkMovedRev` + 必要时广播；本机那条不再自己调 `refreshCanvasMargin()`。

**B3 「某页属于哪一章」**：`ReaderView+Snip.swift:242-253` `chapterTitle(page:)` 与 `Sources/App/TOCEntry.swift:53-66` `TOCEntry.chapterLabel(for:in:)` 逐行等价（另有 `Window/Inspector/TOCOutlineView.swift:163` 一份）。
→ 删 `chapterTitle`，改调 `TOCEntry.chapterLabel`。

**B4 页的显示纵横比三份**：`ReaderView+Marks.swift:41-44` `pageAspect(page:)`、`AppModel.swift:885` `pageAspect(of:page:)`（注释自己写着「阅读区那份在视图里…这里是模型侧的同款」）、`ScratchPadNSView.swift:160-164`。
→ 放到 `DocSession.pageAspect(_:)` 一处。

**B5 夜间纸色 / 空隙色三份**：`ReaderView.swift:235-237`、`Ref/RefPageStreamView.swift:109-110`（数值完全相同）、`ScratchPadNSView.swift:156-158`。
→ 一个 `ReaderPalette`（或 `PageBitmap` 旁边）的静态函数。

**B6 「页宽可用宽」规矩两份**：`ReaderView.swift:261-270` `fitAvail` 与 `RefPageStreamView.swift:115-121` `availWidth`（同一条坑，PITFALLS 也把两个名字并列写）。
→ 抽一个纯函数 `FitWidth.available(frameWidth:insets:scrollerStyle:)`（顺带可测，见 F）。

**B7 出图调度三份、三种像素宽策略**：阅读区 `ReaderView+Render.swift:26-43,221-240`（最近 4 档）、参考窗 `RefPageStreamView.swift:283-311`（`LANServer.snapPageWidth` 阶梯）、草稿纸页底图 `ScratchPadNSView.swift:595-625`（固定 5 档）；「宽度变了先顶上、夜间标志要相符」的完成回调写了两遍（`ReaderView+Render.swift:227-239` 与 `RefPageStreamView.swift:301-307`）；`reportHoldings` 两遍（`ReaderView+Render.swift:101-108`、`RefPageStreamView.swift:326-330`）。
→ 一个小的「页图槽位」类型（宽度策略 + 请求 + 迟到守门 + 汇报持有量），三处共用；宽度策略统一成一种（至少阅读区与参考窗一种，缓存才能互相命中）。

**B8 笔迹外框五份**：`App/InkEdit.swift:67` `InkEdit.bounds`、`Scratch/ScratchCanvasNSLayers.swift:89-98`（带 `width*2` 余量）、`Scratch/ScratchInkTiles.swift:390-392`（转调上一个）、`ScratchPadNSView.swift:1015-1022` `strokeBounds`（无余量）、`ReaderLayers.swift:309-315`（`layoutLive` 内联，余量 `width*1.5+4`）。
→ `InkStroke.bounds(padding:)` 一处，余量作参数。

**B9 图钉落点的边距常数**：`12 / 10` 在 `ReaderView+Overlay.swift:15,19,27,177-178`、`ReaderView+Actions.swift:194-195` 各写一遍；`9 / 7`（末端偏移）在 `:17-18,25-26`。`bubbleVisible` 与 `imageBubbleVisible`（`ReaderView+Overlay.swift:41-56`）是同一个 switch。
→ 一个 `PinGeometry`（常数 + 中心点计算 + 夹取），纯函数（见 F）。

**B10 `layoutOverlay` 里文字笔记与图片笔记两段「缩放中 / 出了实化范围只挪位置」几乎逐行相同**：`ReaderView+Overlay.swift:83-97` 与 `:129-143`。→ 见 C 的拆分。

**B11 窗格里五种整页内容同一套摆法**：`ReaderPaneController.swift:629-648` 五段「`frame = NSRect(x: si.left, y: 0, …)`；`topInset = si.top`」，`refresh()` 里 `:264-352` 五段「换了就拆旧建新」。
→ 一个 `PaneContent` 协议（`topInset`、`matches(tab)`），窗格只持有「当前内容」一个槽位。

**B12 从剪贴板 / 拖放读图两份**：阅读区 `ReaderView+Actions.swift:401-410`、`ReaderView+Input.swift:394-408`；草稿纸 `ScratchPadNSView.swift:1362-1368, 1411-1422`。→ `PasteboardImages.read(_:)` 一个函数。

**B13 看大图 sheet 两份**：`ReaderView+Actions.swift:312-328` 与 `ScratchPadNSView.swift:1392-1403`（后者自己管 sheet 生命周期）。→ 一个 `ImageViewerController.present(on:)`。

**B14 「可见区中心」两份**：`ReaderView+Zoom.swift:26-33` `viewportCenterAnchor` 与 `ReaderView+Canvas.swift:26-28` 的回中计算。→ 后者改用前者。

**B15 色板 key → NSColor 两份**：`PageMarksLayer.swift:154-160` `NoteType.nsColor` 与 `Rack/LayerManagerNSView.swift:4-10` `InkLayer.nsColor`（同一张 `NoteType.paletteRGB`）。→ `NoteType.nsColor(key:)` 一处。

**B16 浮动胶囊的外观两份**：`PenRackNSView.swift:79-85` 自己拼了一份与 `Pane/ReaderPaneWidgets.swift:9-26` `CapsuleMaterialView` 完全相同的设置；同一个 `NSShadow`（0.3 / 6 / -2）在 `PenRackNSView.swift:72-78` 与 `ScratchPadNSView.swift:1467-1473` 各写一遍。→ 笔架直接用 `CapsuleMaterialView`，阴影放进它。

**B17 Edit 菜单的通知路由两份**：`ReaderView+Input.swift:46-62` 与 `ScratchPadNSView.swift:206-221`，各自用 `isActiveWindow` / `claims` 过滤。→ 不是合并，而是换机制，见 D1。

**B18 帧驱动三套**：`ReaderView+Zoom.swift:205-224`（`frameLink`，统一驱动）对比 `ScratchPadNSView.swift:532-547`（`followLink`）与 `:661-684`（`animLink`）。→ 草稿纸也收成一个帧驱动、按「还有没有在动的」停。

---

## C. 过长的文件 / 函数

### 文件（> 800 行）

| 文件 | 行数 | 拆法 |
|---|---|---|
| `Scratch/ScratchPadNSView.swift` | 1726 | CLEANUP-NOTES 三写的是「待看」，具体建议：① `ScratchPadNSView.swift`（状态、订阅、刷新、布局，约 1-480）；② `+Viewport.swift`（夹取、`pageTop`、跟随平板、上拉加页、视口动画、滚轮 / 捏合，约 491-625、657-684、778-818）；③ `+Input.swift`（鼠标、键盘监听、光标、右键菜单，约 250-270、746-935）；④ `+Lasso.swift`（1012-1325，B1 抽出共用几何后约剩 150 行）；⑤ `+Images.swift`（1327-1430）；⑥ `+Pages.swift`（937-1010）；⑦ `ScratchToolbarView.swift`（1432-1661）；⑧ `PaperPickerView.swift`（1663-1726） |
| `ReaderView.swift` | 829 | ① 竖滚动条诊断挪出去：`ScrollerLog`（14-23）+ `logScroller`（306-348）+ `retileIfScrollersOverlapContent`（377-387）→ `ReaderView+Scroller.swift`；② 笔迹层那组（612-720：`inkContentsScale` / `configureInkLayer` / `refreshInk` / `refreshLive` / `refreshInkScale`）→ `ReaderView+Ink.swift`；③ `loadLayout`（467-502）挪到 `DocSession` 或 `PageLayout` 旁边（它只碰会话与库，不碰视图）；④ `ZoomAnimState`（817-829）挪到 `+Zoom.swift` |
| `Pane/ReaderPaneController.swift` | 827 | ① `PaneContent` 协议后 `refresh()` 里五种内容各自一个小类型（见 B11）；② 服务器下载占位（426-482）→ `+ServerDownload.swift`；③ 两种确认弹窗 + 跳页框（690-772）→ `+Alerts.swift`；④ `ReaderPaneRootView`（784-809）独立文件 |
| （接近）`Rack/PenRackNSView.swift` | 770 | `PenEditorView` / `EraserEditorView`（621-770）独立成 `PenEditors.swift`；格子类（423-619）独立成 `RackCells.swift` |

### 函数（> 80 行）

| 函数 | 位置 | 行数 | 拆法 |
|---|---|---|---|
| `layoutOverlay()` | `ReaderView+Overlay.swift:63-253` | 191 | 按种类拆成 `placeNotePins` / `placeImagePins` / `placeScratchPins` / `placeBookmarkPins` / `placeReviewPins`，各返回「要留的键」，最后一个 `reconcile(want:)` 删多余的；B10 的「只挪位置」抽成一个通用函数 |
| `refresh()` | `Pane/ReaderPaneController.swift:260-392` | 133 | 见 B11：内容槽位化后只剩「选内容 → 装 → 补刷浮层」三步 |
| `InkRenderCG.drawStroke` | `InkRenderCG.swift:18-140` | 123 | 先删 A7 的 `fast` 分支（约 35 行），再按笔型拆 `drawMarker` / `drawPencil` / `drawPressurePen`，每个 30 行左右 |
| `PageMarksLayer.draw(in:)` | `PageMarksLayer.swift:37-135` | 99 | 拆 `drawOCRDebug` / `drawMarks` / `drawMatches` |
| `BoardPagesPanel.build()` | `Scratch/BoardPagesPanel.swift:57-146` | 90 | 「本页」「所有页」两个分段各一个构建函数 |
| `installInteraction()` | `ReaderView+Input.swift:36-125` | 90 | D1 换成响应者链后前 40 行消失；剩下的会话订阅挪进 `installObservers`（`ReaderView+Follow.swift:99`，现在订阅分散在两个扩展里） |

---

## D. 补丁式写法（14 条，带把握程度）

**D1 Edit 菜单与 Inspector 请求靠「广播 + 各视图认领」**（把握：中高）
`ReaderView+Input.swift:46-62`（`.readerUndo/.readerCut/…` 七个通知，按 `isActiveWindow && openPadID == nil` 认领）、`:64-76`（`.imageNoteEdit` 等三个，按 `sessionID` 认领）、`ScratchPadNSView.swift:206-221`（按 `claims` 认领）；发送方 `Sources/Window/MainMenu.swift:346-391`。
这正是 AGENTS / STRUCTURE 明令禁止的「发通知让各窗口认领」（STRUCTURE:61「🔴 菜单走响应者链」）。两个视图的认领条件还不一样（一个看 `isActiveWindow`，一个看 `window?.isKeyWindow`）。
→ 让阅读区（文档视图）和草稿纸成为真正的第一响应者，直接实现 `cut:` / `copy:` / `paste:` / `delete:` / `undo:` / `redo:` / `selectAll:` + `validateMenuItem`；Inspector 的「编辑 / 查看」走 `AppDelegate.showDocument` 那类定向调用，而不是广播。
连带可以删掉：`ReaderView+Input.swift:131-134` 点击时 `makeFirstResponder(nil)` 的做法（草稿纸 `ScratchPadNSView.swift:824` 恰好相反，是 `makeFirstResponder(self)`），以及 D2。

**D2 单键快捷键靠每个视图各装一个本地事件监听**（把握：中）
`ReaderView+Input.swift:332-384`、`ScratchPadNSView.swift:251-270`；每扇窗口（= 每个标签）一个，按键时每个都跑一遍再自己判断是不是前台。
→ D1 之后用 `keyDown(with:)` / `performKeyEquivalent(with:)`，交给响应者链决定谁接。

**D3 窗格靠 `objectWillChange` 整体刷新**（把握：中）
`Pane/ReaderPaneController.swift:112-115`（`tabs`）、`:142-145`（`app`）、`:209-216`（会话 + 标签）、`:147-149`（任何 UserDefaults 变化）全部进同一个 `queueRefresh()` → `refresh()` 整套重走；靠「只改真的变了的」和 `refreshDeferred` 等特例兜住。与 CLEANUP-NOTES 二.1（侧栏）同一类问题，但窗格这份没记。
→ 按部件订阅具体的发布者（标签内容种类 / 搜索状态 / `openPadID` / 弹窗状态 / 下载进度），各部件只刷自己。

**D4 笔架用 `app.objectWillChange` + 手写签名比较过滤**（把握：中）
`Rack/PenRackNSView.swift:130-131, 160-167`：AppModel 任何变化都进来，再用 6 元组 `lastSig` 判断是不是自己关心的。
→ `app.$pens.combineLatest(app.$padMode, app.$padPenIndex, …)`，只订阅这 6 个。

**D5 「程序化滚动后 0.3 秒内不上报」的时间窗**（把握：中低）
`suppressEmitUntil = CACurrentMediaTime() + 0.3` 写了 6 处（`ReaderView.swift:462,764`，`ReaderView+Zoom.swift:64,93,111,199`）；`ScrollFollower.swift:99-102` 收敛后再用 `asyncAfter(0.1)` 解除抑制，草稿纸也依赖它（`ScratchPadNSView.swift:571`）。`relayout { }` 已经挡住了重排途中的通知，`lastEmitted` 也已经做了去重。
→ 上报只认「用户发起的滚动」（`NSScrollView.willStartLiveScroll` / `didLiveScroll` 与 `scrollWheel`），程序化滚动一律不上报；跟随器在收敛那一帧直接解除抑制。改之前先用 `ProgressLog` 确认 0.3 秒窗口里到底还来哪些通知。

**D6 收笔交接写成「两个订阅各自兜对方」**（把握：中）
`ReaderView.swift:659-665`（`refreshInk` 里替正在写那层清场）与 `:688-692`（`refreshLive` 里替整页层补画），分别由 `$strokes`、`$liveStroke` 两个订阅触发（`ReaderView+Follow.swift:133-150`）。逻辑对，但同一件事写在两处、谁先到谁做。诊断代码见 CLEANUP-NOTES 六.1。
→ 两个发布者合并成一个「笔迹状态变了」处理函数（同一拍合并一次），在一个地方同时算整页层与正在写那层。

**D7 画板页边改变没有走 `relayout { }`**（把握：中）
`ReaderView+Canvas.swift:18-34`：改 `docView.frame`（`layoutDocument`）再补横向滚动，是典型的「重排 + 钉回」，但自己开 `CATransaction`。PITFALLS「阅读进度 / 缩放重排」写着「新增任何『重排 + 钉回』都用它」。途中的 bounds 通知会按半成品几何写 `session.readHFrac`、实化一遍。
→ 包进 `relayout { }`。

**D8 图片气泡跟着全局缩略图版本号整体重排**（把握：中）
`ReaderBubbleViews.swift:409-411`：每个 `ImageBubbleNSView` 都订阅 `ImageThumbCache.shared.objectWillChange`，任何一张缩略图解码完，所有图片气泡都直接 `relayout()`（绕过了 `update` 里的 `sameLayout` 早退，量两遍说明高度）。
→ 只在「自己那张还没拿到、而缓存里已经有了」时换图，不重排；或者缩略图缓存按 URL 回调。

**D9 编辑图片笔记 → 看大图靠下一拍再弹**（把握：中低）
`ReaderView+Actions.swift:305-308`：`dismissSheet()` 后 `DispatchQueue.main.async { openImageViewer }`，因为上一张 sheet 还没摘干净。
→ `presentSheet` 改用 `beginSheet(_:completionHandler:)`，在上一张的完成回调里接着弹下一张。

**D10 浮层宿主的 z 序靠下一拍纠正**（把握：低）
`ReaderScrollView.swift:48-67`：`didAddSubview` 里 `DispatchQueue.main.async` 再把 `floatHost` 挪回 clip view 正上方。注释说明当场纠正会被 NSScrollView 随后的重排盖掉（离屏实测过）。可以试 `tile()` 重写里在 `super.tile()` 之后纠正，但没有把握一定更好，列出来供参考。

**D11 开窗 1.5 秒内不防抖**（把握：低）
`ReaderView.swift:730`：`CACurrentMediaTime() - appearAt < 1.5` 时直接 `refit()`。用时间猜「窗口还在落位」。
→ 以「窗口 / 分栏布局完成」为准（例如 `viewDidEndLiveResize` 之外再看 `window.isVisible` 后的第一次稳定布局），或者干脆一律走防抖（首帧已经由 `setupIfPossible` 同步摆好）。

**D12 跳页框全选靠下一拍**（把握：低）
`Pane/ReaderPaneController.swift:730`：`DispatchQueue.main.async { field.currentEditor()?.selectAll(nil) }`。→ 用 `field.selectText(nil)` 放在 sheet 出现之后的回调里，或子类化输入框在 `becomeFirstResponder` 时全选。

**D13 参考窗夜间切换先清空页图**（把握：中，属于设计冲突）
`Ref/RefPageStreamView.swift:313-324`：缓存没有同参异色图时 `setImage(i, nil)`，注释「宁可空一下」——与红线 1 的「图只替换不清空」冲突；阅读区同一件事是原地反转（`ReaderView+Render.swift:322-378`）。
→ 共用阅读区的原地反转（B7 抽出页图槽位后顺手）。

**D14 整页笔迹层在改尺寸时退回 `setNeedsDisplay`** → 见 G1（既是补丁残留也是正确性问题）。

---

## E. 注释 / 文档与代码不符（12 组）

**E1 `ScrollFollower` 还按 SwiftUI 描述**：`ScrollFollower.swift:4`「由 `TimelineView(.animation)` 逐帧调用」、`:13`「View 据此挂/摘 TimelineView 帧驱动」、`:15`。现在是 `ReaderView.frameTick`（`ReaderView+Zoom.swift:217`）和草稿纸的 `followTick` 驱动。

**E2 「右侧内置 AI 面板」**：内置 AI 面板 2026-09-19 已删，Inspector 是真分栏。仍这样写的有 `ReaderView.swift:33,724`、`ReaderScrollView.swift:8`、`ReaderView+Canvas.swift:25`、`ReaderView+Input.swift:129,331`、`ReaderSupportTypes.swift:246`、`Pane/ReaderPaneController.swift:9,601,603`。

**E3 `InkRenderCG` 文件头说「两份并存、改算法必须两边同步」**：`InkRenderCG.swift:6-10` 指向的 `InkLayers.swift` 已删（`spike/ink-cross/mac.swift:3` 自己写着「随 AppKit 重写删除」）；`:17` 描述的 `fast` 已是死代码；`:143` 引用 SwiftUI 版 `inkDrawStrokesFast`。

**E4 引用已不存在的「SwiftUI 版注释」作为理由**（理由丢了，最该修）：
- `ReaderView.swift:818`「来龙去脉见 SwiftUI 版 `ZoomAnim` 注释」
- `ReaderView+Zoom.swift:147`「见 SwiftUI 版那条 ⌘0 途中按 1:1 的坑」
- `ReaderView.swift:547`「同 SwiftUI 版的两条教训」
- `ReaderLayers.swift:249`「同 SwiftUI 版不许用 `.low` 那条教训」
- `InkRenderCG.swift:17`「见 SwiftUI 版的注释与实测数据」
→ 把理由写回本地注释，或指向 `docs/` 里的段落。

**E5 其余「逻辑同 SwiftUI 版 ×××，逐条移植」的文件头**（只是历史说明，可整体收成一句或删）：`ReaderView.swift:25,32,419,467`、`ReaderView+Render.swift:7`、`+Canvas.swift:4`、`+Marks.swift:8`、`+TextSelect.swift:4`、`+Lasso.swift:4,9`、`+Actions.swift:3`、`+Menus.swift:4`、`+Snip.swift:3`、`+Overlay.swift:9`、`ReaderLayers.swift:7,20,33,185`、`PageMarksLayer.swift:6,162`、`ReaderPinView.swift:4,31`、`RadialMenuNSView.swift:4,142`、`ReaderBubbleViews.swift:239,377`、`ReaderScrollView.swift:74`、`ReaderSupportTypes.swift:4`、`Pane/ReaderPaneController.swift:4`、`Pane/ReaderPaneWidgets.swift:3`、`Pane/BookmarkNameSheetController.swift:3`、`Rack/PenRackNSView.swift:4,11`、`Rack/LayerManagerNSView.swift:12`、`Ref/RefPageStreamView.swift:5`、`Scratch/ScratchPadNSView.swift:5`、`Scratch/ScratchCanvasNSLayers.swift:4-5`。共约 45 处。
另 `PageMarksLayer.swift:155`「SwiftUI 那份 `uiColor` 在第 8 步随 SwiftUI 视图一起删」——第 8 步早做完了。

**E6 重写阶段的「第 2 步」标记**：`ReaderView.swift:135`、`ReaderLayers.swift:223-224`、`ReaderScrollView.swift:30`。

**E7 `ScratchInkCALayer` 的说明过时**：`Scratch/ScratchCanvasNSLayers.swift:68`「已落的 + 正在写的」——已落的笔迹早挪到 `ScratchInkTilesLayer`，这层只剩正在写那一笔；`:5`「视口一变整层重画（与 SwiftUI 版 Canvas 同量级）」与 STRUCTURE「别再让笔迹层每帧 setNeedsDisplay」相矛盾（见 G3）。

**E8 参考窗「当前页」口径写错**：`Ref/RefPageStreamView.swift:229`「视口上三分之一处那一页当『当前页』（同主阅读区口径）」——主阅读区用的是工具栏下沿那条线（`ReaderView.swift:565` `layout.locate(docY: topDocY)`），不是三分之一。要么改注释，要么统一口径。

**E9 `snipRect` 注释过时**：`ReaderView.swift:164`「与这次是不是 ⌥ 临时触发 / 存为图片笔记」——这两样早挪进 `MouseTrack.snipToNote`，`snipRect` 只是起止点。

**E10 STRUCTURE 对 `ReaderSupportTypes` 的描述不全**：STRUCTURE:29 写「选择 / 框选 / 批注草稿 / 菜单命令通知等纯数据」，实际还放着 Inspector 的 `InspectorTab` / `NotesSection`（`ReaderSupportTypes.swift:206-241`）和依赖 WebKit 的 `aiWebInputHasFocus()`（`:243-255`）。→ 这三样挪到 `Window/Inspector/` 与 `AI/`，描述就对了。

**E11 docs 里描述阅读区、与代码不符的段落**：
- `docs/PROTOCOL.md:239` 契约里写「与 `ReaderSurface+Lasso.finishLassoSelect` 同一套算法」→ 现为 `ReaderView+Lasso.swift:118`（`finishLassoSelect`）。
- `docs/MCP-PLAN.md:487`「`PageStreamView` 的 `foreignAnchor` 路径」→ 现为 `ReaderView.incomingAnchor`（`ReaderView+Follow.swift:55`）。
- `docs/APPKIT-REWRITE-PLAN.md:13`「SwiftUI 只剩两处 ① Markdown 引擎的 SwiftUI 包装」与 AGENTS 红线 2（2026-12-02 起只剩设置窗）矛盾；`docs/REQUIREMENTS.md:10` 同样写「两处」。
- `docs/APPKIT-REWRITE-PLAN.md:268`「`spike/ink-cross/` 的 Mac 一侧编的是已删除的 `InkLayers.swift`」——`spike/ink-cross/run.sh:52` 已经改编 `InkRenderCG.swift`。
- `docs/INK-PAGING-PLAN.md:73,86` 仍用 `InkLayers` / `ReaderSurface+Lasso` / `PageStreamView` 的名字；`:21,196` 是在原句后追加「核对更正」。
- 文档里大量「（2026-12-01 核对更正：……）」是在旧句子后面追加更正，而不是改写原句——这本身就是文档层面的「打补丁」。清理时直接改写成现状，旧说法挪进 `docs/records/`。

**E12 范围外但描述阅读区的源码注释**（顺带，归属各自模块清理）：`Sources/App/AppModel.swift:707,765,769` 指向 `ReaderSurface+Lasso`；`:766`「落库由 ContentView 值快照对账」；`:884` `ReaderSurface.pageAspect`；`:814,1271`「阅读区那个 `onChange(of: strokes.count)`」；`:11`「塞进 AI 面板」；`Sources/Window/MainMenu.swift:343` `ReaderSurface+InkClip`；`Sources/App/ImageThumbCache.swift:6` `ReaderSurface`；`spike/reader-zoom-probe.swift:11`「产品代码走的是 `.fast`」。

---

## F. 可测性（12 条）

现状：阅读区里有 spike 的只有 `ScrollFollower`（`spike/follower-step-test.swift`）、`PageLayerGroup.layoutLive`（`spike/live-ink-box-test.swift`，用 sed 截源码，见 CLEANUP-NOTES 四.1）、`ScratchInkTiles`（`spike/scratch-tiles-test.swift`，里面另抄了一份 `QuietLayer`，同类问题）、`InkRenderCG`（`spike/ink-cross/`，三端出图对照）。自测模式（`Sources/SelfTest/`）覆盖了一部分行为计数，但那是跑整个 App。
证据：`grep -ln 'centerOutOrder\|notePinCenter\|imagePinCenter\|LassoHandle\|ocrGroupSelection\|ocrLineHit\|chapterTitle\|constrainBoundsRect\|refreshTiles' spike/* Sources/SelfTest/*` → 只命中一个无关的旧 spike。

| # | 逻辑 | 位置 | 现在的问题 | 测试该断言什么 |
|---|---|---|---|---|
| F1 | OCR 行选择（分组感知 / 跨页线性切片 / 行命中） | `ReaderView+TextSelect.swift:45-142` | 纯数据运算，但挂在视图上、经 `session` 取 runs | 挪进 `App/OCRTextSelect`（已有 `spike/ocr-char-select-test.swift`），断言：同页单行横拖走线性切片；纵向超过 1.8 行高按锚点分组取行；首末行按字符裁剪；跨页首页裁起点、末页裁终点；行命中先比 y 再比 x |
| F2 | ⌘拖框选的合并 / 反选 | `ReaderView+TextSelect.swift:205-249` | 合并规则（`boxSelectOverlapMerge`）与组装文本是纯函数，混着 PDFKit 调用 | 抽出「已有项 + 新命中 → 新集合」：合并模式保留相交项；反选模式去掉相交项；文本按页序、行序拼接 |
| F3 | 高清贴片的复用与量化 | `ReaderView+Render.swift:259-285` | 2026-12-05 刚修过两处（外扩被四舍五入吃掉、复用条件过严），只有自测间接覆盖 | `TilePlanner`：量化到 1/64 一律往外取整；视口 ±5% 仍在旧贴片里且像素宽差 ≤2 时复用；外扩 15% 后夹在 0…1 |
| F4 | 实化范围策略 | `ReaderView.swift:537-569` | 缩放中只扩不缩、上界 +8、前台 / 后台不同余量，全在视图里 | 纯函数 `realizeRange(visible:current:zooming:active:)`：缩放中不缩小；合并后超过 +8 页就不合并；后台窗口不留余量 |
| F5 | 出图优先级 | `ReaderView+Render.swift:208-219` `centerOutOrder` | 已是静态纯函数，没有测试；注释记着 2026-07-27 白屏的根因（中心不夹取） | 中心在范围外时先夹取；顺序由近及远；数量等于范围大小 |
| F6 | 框选几何（B1 抽出后） | `ReaderView+Lasso.swift:15-98`、`ScratchPadNSView.swift:1025-1099` | 两份相同代码都在视图里 | 角手柄默认等比、⇧ 两轴自由；边手柄单轴；分母 ≤1 时不变；缩放比夹在 0.05…20；预览变换绕对侧手柄 |
| F7 | 图钉落点 | `ReaderView+Overlay.swift:13-28, 171-238`、`ReaderView+Actions.swift:192-201` | 静态函数已经有了一半，回顾点「同一处错开」、书签缎带位置、拖动夹取还在视图里 | 选区批注落末端右侧；拖过的图钉用 `pin`；全部夹在页内 12/10 边距；同一 frac 的回顾点依次下移 |
| F8 | 搜索命中 / 段落居中跳转 | `ReaderView+Follow.swift:64-75` | 居中算法（段比视口高就贴顶）是纯几何 | 给定页高、视口高、`centerSpan`：段中线对准视口中线；段高于视口时贴顶 |
| F9 | 窄内容居中 | `ReaderScrollView.swift:12-22` `constrainBoundsRect` | 记过一次「多除了一次倍率」的 bug，没有测试 | 抽成纯函数：`contentInsets` 已是文档坐标、不再除倍率；内容比可用宽窄时居中 |
| F10 | 页宽可用宽 | `ReaderView.swift:261-270`、`RefPageStreamView.swift:115-121` | 一条记在 PITFALLS 的坑，没有测试（B6） | 常驻样式扣一列、覆盖样式不扣；减半点余量；不依赖 clip 宽 |
| F11 | 分页画板的视口夹取 / 页顶 / 同步锚点 | `ScratchPadNSView.swift:495-523, 560-566` | 锚线 56pt 是与安卓 `ScratchCanvas.PAGED_TOP` 的跨端契约（注释 `:522`），换算「第几页 + 页内比例」没有测试 | 页比视口窄时水平居中；`pageTop(i)` 的页顶落在锚线；锚点 ↔ 视口 y 来回换算一致 |
| F12 | 拖拽意图判定 | `ReaderView+Input.swift:191-242` `beginDrag` | 「工具 × 修饰键 × 是否点在选中框 / 手柄上」决定做什么，夹在视图里还顺手做了副作用（开始落墨、清选区） | 拆成纯函数返回意图，副作用交给调用方；断言 ⌥ 任何工具都是截图、⌘ 起手是框选文字、框选工具点在手柄上是缩放等 |

另：`ReaderView.loadLayout`（`ReaderView.swift:468-502`）的「会话缓存 → 对齐参数 → 库里页高 → 现算」优先级只碰会话和库，挪出视图后可以用假会话测。

---

## G. 顺带发现的正确性问题（11 条）

**G1 整页笔迹层改尺寸时又走回 `draw(in:)`**（把握：中高；性能这轮设计上的缺口）
`ReaderLayers.swift:274-280`：`PageLayerGroup.place` 发现笔迹层 frame / 页边变了就 `ink.setNeedsDisplay()`。这会：
① 让整页层走 `draw(in:)`——这条路自测计数 `ink.layer.draw` 明确标着「整页层不该走到这里」（`:67`），提交时在主线程整页光栅化（写满的页约 80ms，PITFALLS「`draw(in:)` 里计时会骗人」那条）；
② 之后 `contents` 不再是 `CGImage`，下一次收笔 `PageInkLayer.append` 的类型检查（`:111-112`）失败，退回整页重画——性能这轮刚省下的那 80ms 又回来了，直到下一次按倍率重画。
触发场景：宽度变了的 `refit`、`rebase`、画板页边变化（`applyCanvasMargin`，倍率不变时 `refreshInkScale` 不会补救）。
→ `place` 只改 frame，不碰内容；尺寸变了由 `ReaderView` 调 `configureInkLayer(…, background: true)`（旧图拉伸着先顶，后台画好再换），与「只替换不清空」一致。

**G2 新实化的页上，正在写那层先按整页画再缩进外框**（把握：中）
`ReaderView.swift:599-600`：先 `configureInkLayer(g.live, strokes: [live])`，后 `g.layoutLive(...)`。此时 `paintBox` 是 nil（`place` 里那次 `layoutLive` 时 `live.strokes` 还是空的），于是 `redraw` 走整页位图路径、在主线程画一整页；随后 `layoutLive` 把图层缩成这一笔的外框，整页位图被压进小框显示一帧，直到下一个笔点。场景：边写边滚到新页（少见）。
→ 顺序改成与 `refreshLive` 一样：先设 `strokes`、`layoutLive`，再画。

**G3 草稿纸每次视口变化都让两张全屏图层重画，即使是空的**（把握：中高；性能）
`ScratchPadNSView.swift:394-395`（`liveLayer.setNeedsDisplay()`）、`:1323`（`refreshLasso` 里 `lassoLayer.setNeedsDisplay()`，同样每帧调），`:349`。没在写字、没有选中时这两层也是整个视图大小，Core Animation 每一帧都要为它们分配并清空一张全屏位图（2560×1600 约 16MB 一张）。这正是 STRUCTURE 记的「别再让笔迹层每帧 setNeedsDisplay」（2026-10-07 画板卡顿根因）那一类。
→ 空的时候 `contents = nil` 且不调 `setNeedsDisplay`；正在写那层照阅读区 `layoutLive` 的办法只占这一笔的外框。

**G4 每打开一次纸样选择器就多挂一个订阅**（把握：中）
`ScratchPadNSView.swift:731-736`：`session.$scratchPads.sink` 存进视图自己的 `bag`，弹窗关了也不摘；开 N 次就有 N 个订阅，每次纸张数据变化都跑 N 遍（弱引用 `root` 之后只是空跑）。
→ 订阅存在弹窗自己（或一个随弹窗关闭清掉的 `AnyCancellable`）上。

**G5 图层面板用 `.gap` 拖动反馈 + 放下后整表 reload**（把握：中低，需要实测）
`Rack/LayerManagerNSView.swift:50` `draggingDestinationFeedbackStyle = .gap`，`acceptDrop`（`:243-254`）不做 `moveRow`，数据变化后由订阅 `reloadData()`。PITFALLS「侧栏拖拽排序别用 `.gap`」记的就是这个组合导致空白行。
→ 改 `.regular`（插入线），或在 `acceptDrop` 里先 `tableView.moveRow(at:to:)`。

**G6 卡片光标区域可能拿到 `CGRect.null`**（把握：中低）
`ReaderBubbleViews.swift:218`：`b.insetBy(dx: e, dy: e)` 在卡片还没尺寸或比 2 倍边宽窄时得到 `.null`；PITFALLS「光标区域」写明这会让 AppKit 抛异常、整个 App 退出（2026-11-14 崩过）。其余几个矩形用了 `max(0, …)`，但宽高为 0 的矩形也该先过滤。
→ 照 `ExerciseRegionPicker` 的 `add(_:_:)` 先过滤非有限 / 空矩形再加。

**G7 搜索命中闪烁每帧重画整页标记位图**（把握：中；性能）
`ReaderView+Marks.swift:155-163`：0.45 秒里每帧 `g.marks.setNeedsDisplay()`，标记层是整页位图（最大约 64MB）。选区已经在 2026-12-05 挪到单独的矢量层（`PageLayerGroup.selection`），当前命中同理。
→ 当前命中用一张 `QuietShapeLayer`，闪烁只改它的路径 / 透明度。

**G8 参考窗夜间切换会闪**：见 D13（`RefPageStreamView.swift:320-322`）。

**G9 高亮的增删改不进撤销栈，批注进**（把握：低，需确认是否有意）
`ReaderView+Actions.swift:263-292`（`addHighlight` / `recolorHighlight` / `restyleHighlight` / `deleteHighlight` 直接改 `session.highlights`），对比 `:80,98,103`（批注都包 `session.inkEdit`）。`grep -n 'highlight' Sources/App/InkUndo.swift Sources/App/DocSession+InkUndo.swift` 无结果。用户按 ⌘Z 撤不回刚铺的高亮。

**G10 `applyCanvasMargin` 途中写错横向位置**：见 D7（`ReaderView+Canvas.swift:18-34`），影响小，但违背已写下的规矩。

**G11 浮层带投影，与「严禁投影」的界面规矩是否冲突**（把握：低，只是疑问）
`RadialMenuNSView.swift:24-30`、`Rack/PenRackNSView.swift:72-78`、`ScratchPadNSView.swift:1467-1473` 都设了 `NSShadow`。用户记忆「UI 必须原生 + 扁平」里写着严禁拟物（高光 / 渐变 / 投影）。系统浮动面板本身也有阴影，所以可能是允许的，请用户定。

---

## 诊断代码的组织（按要求单独评一下）

- 阅读区里有 18 个 `Probe` 计数键（`realize.add`、`ink.layer.append`、`tile.request`…），全是字符串字面量，在 `Sources/Reader/` 写一遍、在 `Sources/SelfTest/` 读的时候又写一遍；拼错一个字母自测就静默读到 0。→ 收进一个共享的常量表（`enum ProbeKey`）。
- 文件开关式日志有四套：`ScrollerLog`（定义在 `ReaderView.swift:14-23`，阅读区主文件里）、`ProgressLog`、`PadLog`、`wsLog`，外加 `Probe`。各自一个开关文件、各自的时间格式。→ 一个 `DiagLog(channel:)`，通道各自开关；阅读区的几何打点（`logScroller`，42 行，`ReaderView.swift:307-348`）挪到 `ReaderView+Diagnostics.swift`。
- `refreshInk` / `refreshLive` 里诊断与交接逻辑交织（`ReaderView.swift:651-657, 679-687`），已记在 CLEANUP-NOTES 六.1；D6 合并处理函数后，诊断可以集中在合并后的一处。
- `viewDidEndLiveResize` 里为了记一行「定局」日志专门 `asyncAfter(0.5)`（`ReaderView.swift:408`），日志关着时也照排。→ 先判断开关再排。

---

## 小结

| 类别 | 条数 |
|---|---|
| A 没用的代码 | 17（其中 A10、A15 需用户定去留） |
| B 重复 | 18 |
| C 过长 | 文件 3（+1 接近），函数 6 |
| D 补丁式写法 | 14 |
| E 注释 / 文档不符 | 12 组（源码里约 60 处） |
| F 可测性 | 12 |
| G 正确性 | 11 |

建议的清理顺序：先删 A（尤其 A7 约 85 行死代码，顺手修 E3），再做 B1（框选四份合一，同时解决 F6 和用户记忆里的「三条权威路径」），然后 D1+D2（响应者链，删掉广播与本地按键监听），最后按 C 拆文件。G1、G3 是性能这轮留下的缺口，建议在清理前单独修并用自测 `inkFullPage` / `scrollInk` 复量。
