# 代码审计：`Sources/App/` 模型与纯逻辑（2026-12-05，只读）

## 范围与做法

- 范围：`Sources/App/` 下除 `AppModel*` / `DocSession*` / `DocTabModel*` / `TabsModel*` / `WorkspaceManager*` / `WorkspaceRegistry` / `ExerciseScratch` / `AIPanelDock` / `AppDelegate+Schedule` / `DeepLink` / `DeepLinkRouter` 之外的 68 个文件（共 13 052 行）。
- 先读了 `AGENTS.md`、`docs/agents/STRUCTURE.md`、`docs/CLEANUP-NOTES.md`。CLEANUP-NOTES 已记的条目（一.1 对账函数、一.2 搜索索引、二.1/二.2 侧栏与通知、三 过长文件表、四 测试 target、五 TODO 过时、六 诊断代码）这里只引用编号，不重复。
- 「没人用」的判断：先用脚本数遍 `Sources/`、`spike/`、`server/Sources/` 里每个声明名字出现的次数（去掉 `//` 注释后），再逐个手工 `grep` 复核。间接引用也查过：本区里被判无用的东西都不是 `@objc` / `#selector` / UserDefaults 键 / 通知名 / 字符串查找；`server/` 经符号链接只编 `Sources/App/BackupRetention.swift`（`server/Package.swift:9`），不涉及下面任何一条。
- 下文行号都是该文件自己的行号；路径相对仓库根目录。

---

## A. 无用代码（共 15 条）

| # | 位置 | 内容 | 证据（命令 → 结果） | 建议 |
|---|---|---|---|---|
| A1 | `Sources/App/OCR.swift:14-54` | `OCRProvider` / `VisionOCRProvider` / `HTTPOCRProvider` / `OCRRemoteConfig` / `OCRProviderKind`，文件头自己写着「至今没接进运行路径」 | `grep -rn --include=*.swift -E "VisionOCRProvider\|HTTPOCRProvider\|OCRRemoteConfig\|OCRProviderKind\|: OCRProvider" Sources spike server/Sources` → 只有 `OCR.swift` 自身 | 删掉这五个；唯一活着的 `OCRPagePayload`（`OCR.swift:57`）挪到 `PaddleOCR.swift` 或单独一个文件，文件改名 |
| A2 | `Sources/App/PageText.swift:22-52` | `PageTextLayer`、`PageTextProvider`、`NativePDFTextProvider`（含 `isLikelyScanned`），还是「骨架 / TODO」 | `grep -rn --include=*.swift -E "PageTextLayer\|PageTextProvider\|NativePDFTextProvider\|isLikelyScanned" Sources spike` → 只剩 `PageText.swift` 自身、`OCR.swift:4` 注释、`Sources/MCP/MCPDocReader.swift:31` 注释 | 只留 `TextRun`；`MCPDocReader.nativeMinChars`（`MCPDocReader.swift:32`）成为门槛的唯一出处；同步改 `docs/MCP-PLAN.md:419,653` |
| A3 | `Sources/App/MarkdownProperties.swift`（整个文件 126 行）+ `spike/markdown-properties-test.swift` | frontmatter 属性的读写 | `grep -rn --include=*.swift "MarkdownProperties" Sources` → 只有自身；`git log -S "MarkdownProperties." -- Sources` → 最后一个调用方在换引擎提交 `c26f00f` 里删掉；`STRUCTURE.md` 写明「frontmatter 属性面板都在引擎包里」 | 连同 spike 一起删 |
| A4 | `Sources/App/MarkdownLink.swift:307-343`（`frontmatterAliases` + 私有 `unquote`） | 读 frontmatter 的 `aliases:` | `grep -rn "frontmatterAliases" .` → 只有定义和 `spike/markdown-link-test.swift`。而 `NoteTree.swift:283` 注释写「frontmatter 别名由调用方读出来再加」，`STRUCTURE.md` 也说 `MarkdownLink` 扫 frontmatter 别名——实际上 App 从不调它，**frontmatter 别名并没有进解析索引** | 这是「功能缺口还是死代码」要用户定：要这个功能就在建 `NoteIndex` 时接上；不要就删函数、删测试、改两处说明 |
| A5 | `Sources/App/MarkdownLink.swift:166-169` | 私有 `dropExtension` | 去注释后全仓只出现 1 次（定义） | 删；同一功能已有 `MarkdownImport.dropExt` |
| A6 | `Sources/App/MarkdownImport.swift:14, 19-24` | `notesDir`、`stripNotesDir`（无人调用）、`normalizeRel`（只有 spike 调） | `grep -rn --include=*.swift "stripNotesDir\|notesDir\|normalizeRel" Sources spike` → `stripNotesDir` 0 处调用；`notesDir` 只被 `stripNotesDir` 用；`normalizeRel` 只在 `spike/markdown-link-test.swift:212` | 三个都删（连同那条 spike 断言） |
| A7 | `Sources/App/OpenTrace.swift:92-134, 206` | `markOnce`、`noteViewport`、`noteImage`、`noteInkDraw`、`checkComplete` 的触发链、`OpenStats.trace(docKey:)` | `grep -rn --include=*.swift -E "noteViewport\|noteImage\(\|noteInkDraw\|OpenStats.trace\(" Sources` → 只有定义。AppKit 改写后阅读区不再报这几样（见 G1） | 见 D1 |
| A8 | `Sources/App/PenPreset.swift:40-42` | `opacityMultiplier`，注释说「兼容 capture.html 的旧调用点」 | 去注释后全仓 1 次；`capture.html` 已随 `web/` 删除 | 删 |
| A9 | `Sources/App/TOCEntry.swift:15` | `childrenOrNil`（SwiftUI `OutlineGroup` 时代留下的） | 全仓 1 次 | 删 |
| A10 | `Sources/App/PageRenderEngine.swift:113, 138-141` | `cacheUsageMB`、`debugSummary` | 去注释后各 1 次；`PageBitmap.swift:222` 注释还在引用 `cacheUsageMB` | 删，并改那条注释指向 `cacheStats` |
| A11 | `Sources/App/ScanAlign.swift:28` | `PageAlign.rawSize` | 全仓 1 次 | 删 |
| A12 | `Sources/App/InkPaste.swift:22` | `place(...)` 的参数 `sourceAspect` 函数体里没用（只有 `placeOnCanvas` 用） | 读 `InkPaste.swift:21-61` 全文无 `sourceAspect` | 去掉参数，改两个调用方（`AppModel.swift:867`、`ReaderView+Lasso.swift:310`） |
| A13 | 只有 spike 在调、App 里没人用的公开函数 | `ScheduleText.links(in:)`（`ScheduleText.swift:126-137`）、`ScheduleText.sorted`（`:231-242`）、`ScheduleDay.week(of:)`（`:79-84`）、`ExerciseTag.parse`（`Exercise.swift:1252`）、`ScratchViewport.toScreen`（`ScratchPadModel.swift:132`）、`InkUndoStack.canUndo/canRedo`（`InkUndo.swift:137-138`） | `grep -rn --include=*.swift -E "ScheduleText\.(links\|sorted)\|week\(of:\|ExerciseTag\.parse\|toScreen\(\|\.canUndo\|\.canRedo" Sources` → 0 处调用（只在 `spike/schedule-test.swift`、`exercise-test.swift:969`、`scratch-store-test.swift`、`ink-undo-test.swift`） | 逐个确认：有计划要用的留下并在注释里写清；否则连测试一起删。`ScheduleText.swift:125` 注释说「日程页把它们列成按钮」，与现状不符 |
| A14 | `Sources/App/NoteTree.swift:180` | `NoteFolder.hasAnything` 就是 `!isEmpty` | 两个调用方 `SidebarViewController.swift:371`、`AgentMention+Workspace.swift:44` | 删掉别名，调用方改用 `!isEmpty` |
| A15 | `Sources/App/PageText.swift:6`、`OCR.swift:4` 等 | 指向 A1/A2 的注释 | 同上 | 随 A1/A2 一起清 |

---

## B. 重复（共 25 条 + 跨端刻意重复 12 组）

### B-1 应该合并的

| # | 重复的地方 | 应该只留在哪 |
|---|---|---|
| B1 | **按水印过滤 OCR 行**写了 5 遍：`DocSession.swift:751, 766`、`TextSearch.swift:137-138`、`MCP/MCPDocReader.swift:162-163, 189-190, 277-278`（都是 `OCRWatermark.mask` + `zip(...).compactMap`） | `OCRWatermark.visible(runs:profile:) -> [TextRun]` |
| B2 | **整本书 OCR 缓存读库 + 解 JSON** 写了 3 遍：`TextSearch.swift:151-160`、`DocSession.swift:785-790`（及 `:894`）、`MCPDocReader.swift:297-311` | 一个纯函数 `OCRPagePayload.decodeAll(store:contentHash:provider:) -> [Int: [TextRun]]` |
| B3 | **取消标记**一字不差两份：`TextSearch.Token`（`TextSearch.swift:26-31`）与 `ScanAlignCancelFlag`（`ScanAlignRunner.swift:6-11`） | `Sources/Support/` 里一个 `CancelFlag` |
| B4 | **笔迹点包围盒** 4 份：`InkEdit.bounds`（`InkEdit.swift:67-77`）、`ScratchBounds.inkBounds`（`ScratchPadModel.swift:187-200`）、`InkPaste.placeOnCanvas` 里手写的循环（`InkPaste.swift:70-77`）、`InkStroke.normalizedBounds`（`InkModel.swift:129-137`）；画布平移在 `InkPaste.swift:80-86` 又抄了一遍 `InkEdit.canvasTranslated`（`InkEdit.swift:158-162`）；线宽缩放公式 `InkEdit.swift:153` 与 `:168` 两份 | 都走 `InkEdit.bounds` / `InkEdit.canvasTranslated`；线宽公式提成 `InkEdit.scaledWidth` |
| B5 | **笔记 payload 的样板代码** 6 份（`TextNote`、`Highlight`、`ImageNote`、`Bookmark`、`CustomTOCItem`、`ReviewMark` 各写 `toNote` / `init?(note:)`）；其中 `[x,y,w,h] ⇄ CGRect` 写了 3 遍：`HighlightModel.swift:88, 102-108`、`TextNoteModel.swift:328, 350-356`、`ImageNoteModel.swift:89, 111-112` | `CGRect(normArray:)` / `.normArray` 两个小工具；再考虑一个协议（`noteKind` + 私有 Payload 类型 + 列映射） |
| B6 | **`note.kind` / `board_item.kind` 的数字**散在 14 处：App 侧 `TextNoteModel.swift:323`、`InkModel.swift:123, 126, 243`、`HighlightModel.swift:59`、`BookmarkModel.swift:26`、`ImageNoteModel.swift:83`（注释承认与 `LibraryStore.imageNoteKind` 重复，是为了 spike 少编文件）、`CustomTOC.swift:27`、`ReviewMark.swift:27`、`BoardModel.swift:59`（与 `LibraryStore.swift:1363` 重复）；Store 侧 SQL 字面量 `LibraryStore.swift:1160`（`kind IN (0,2,3,5,6)`）、`StatsStore.swift:348, 371-372`、`TrashStore.swift:37, 384, 393`。各处注释列的对照表都只列一部分 | 在 `Sources/Store/` 定 `enum NoteKind: Int` 与 `enum BoardItemKind: Int`（Store 不能依赖 App，App 用 Store 的），SQL 里用插值 |
| B7 | `Bookmark.validTitle`（`BookmarkModel.swift:37`）与 `CustomTOCItem.validTitle`（`CustomTOC.swift:38`）一字不差；`Bookmark.before`（`BookmarkModel.swift:30`）/ `CustomTOCItem.before`（`CustomTOC.swift:31`）/ `ReviewMark.before` 同一个「页 → 页内位置 → 时间」比较 | 一个 `PagePosition` 比较函数 + 一个 `String.isBlank` |
| B8 | **`[[…]]` 扫描** 7 处各写一遍「正则 + 跳过保护区 + 跳过图片嵌入」：`MarkdownLink.swift:29-44, 48-64, 69-90, 287-291`、`KnowledgeLinks.swift:66-75`、`NoteTree.swift:437-442`、`ScheduleText.swift:126-137`（这处连保护区都不认，代码块里的 `[[x]]` 也会被当链接）；按 UTF-16 位置二分求行号两份：`KnowledgeLinks.swift:53-59`、`MarkdownLink.swift:73-79` | `MarkdownLink.wikiMatches(in:) -> [WikiMatch]`（range / raw / inner / parts / isImageEmbed / line），其余都在它上面过滤 |
| B9 | **`#page=` / `#p=` 解析** 两份：`NoteIndex.pdfAnchor`（`NoteTree.swift:342-351`）与 `ScheduleText.linkLabel`（`ScheduleText.swift:184-197`） | 只留 `NoteIndex.pdfAnchor` |
| B10 | **Markdown 分块扫描（frontmatter / 围栏代码块 / `#` 标题）** 至少 5 份且规则不一致：`MarkdownOutline.headings`（`MarkdownOutline.swift:18-58`，认围栏长度、认 `...`）、`MCP/MCPMarkdownText.swift:100-132`（MCP `read_markdown` 的大纲：frontmatter 只认 `---`、关围栏不比长度，**和 Inspector 目录可能给出不同结果**）、`MarkdownLink.swift:174-236`、`NoteMarkdown.swift:73, 116`（遇到 ``` 就翻转）、`ScheduleText.swift:147`；已死的 `MarkdownProperties.closingLine` 是第 6 份 | 一个只依赖 Foundation 的逐行扫描器（每行标出 frontmatter / 围栏 / 标题 / 正文），大纲两处先合并。`Search/SearchText.swift:105` 是与安卓对齐的切块规则，单独处理、别顺手改 |
| B11 | **「点开头 / trash 目录不扫」** 规则 5 份：`MarkdownImport.swift:54, 74, 217, 277, 313` | `MarkdownImport.isHiddenName(_:)` |
| B12 | 压空白：`Exercise.collapse`（`Exercise.swift:585-587`）与 `QuickOpenItem.oneLine`（`QuickOpenItem.swift:131-133`）一样；CJK 判据 `0x2E80` 两份（`HighlightModel.swift:54`、`OCRTextSelect.swift:34`，注释自己说「改一处记得看另一处」） | 一个 `String.collapsedWhitespace`；`charWeights` 直接用 `Character.isCJKLike` |
| B13 | **浮窗几何**：`RefWindowModel`（`:117-123` 读 UserDefaults、`:231-256` clampSize / clampOffset / setSize / setOffset / persistGeometry）与 `JumpHistoryPanel`（`:32-39`、`:57-83`）逐行相同，`SearchResultsCard.swift:53` 还借用 `JumpHistoryPanel.minSize`；`RefViewHost`（`RefWindowModel.swift:268-271`）与 `RefWindowMode`（`:260-265`）是同一组取值 | 一个 `FloatingCardGeometry(keyPrefix:minSize:defaultSize:)`；两个枚举合成一个 |
| B14 | **「文件在不在就是开关」的日志通道**：`ProgressLog`（`ProgressLog.swift:25-60`）是 `PadLog`（`Sources/UniReaderApp.swift:51-90`）的逐行拷贝（`ZoomProbe` 同类） | 一个 `FileSwitchLog(fileName:tag:)`，各通道只是实例 |
| B15 | **HTTP/1.1 请求解析与响应头**：`WebDocLocalServer.readRequest`（`WebDocLocalServer.swift:116-147`）+ `reasons` / `head`（`:209-222`）重写了 `MCP/MCPHTTP.swift:44, 118, 129` 已有的那套（后者只依赖 Foundation、有 spike） | `MCPHTTP` 挪到 `Sources/Support/` 改名共用 |
| B16 | 多核并行解码两份：`InkStroke.decodeBoardItems`（`InkModel.swift:286-301`）与 `decodeAll`（`:305-320`） | 一个泛型 `parallelCompactMap(_:transform:)` |
| B17 | `InkStroke.toStoreNote`（`InkModel.swift:143-152`）与 `toNote`（`:157-169`）只差 JSON 里的点；`[[Float]] → InkPoint` 转换两份（`:201` 与 `:227-231`） | 一个私有构造函数带「点写不写进 JSON」参数 |
| B18 | `InkPatch.merge`（`InkUndo.swift:41-60`）四类条目同一个合并循环抄 4 遍，过滤语句还与合并交错 | 泛型 `mergeChanges(_:into:)` |
| B19 | **原题框（region / next / skip）校验** 3 处：`ExerciseImport.validRegion/validNext/validSkip`（`Exercise.swift:1040-1073`，报错）、`WorkspaceManager+Exercise.swift:421-431`（`setExerciseRegion`，静默丢弃）、`MCP/MCPFacade+Exercises.swift:477, 500`（越过最后一页） | `ExerciseRegion.validate(region:next:skip:page:pageCount:) -> Result<…, Rejected>` 一处，三处调用 |
| B20 | 「拿不到页面尺寸按 A4」的纵横比：`InkClipboard.swift:114`、`ScratchPadModel.swift:89` 用 `1.4142`，`PageLayout.swift:21-22` 用 `1.4` | 一个常量 |
| B21 | `RenderImageCache` 的淘汰三行（删节点 / 删字典 / 减成本）写 3 遍：`PageRenderEngine.swift:440-444, 452-456, 507-511`；`if ci == nil { ci = CIContext() }` 写 4 遍：`:340, 352, 361, 380` | 私有 `evict(_:)`；`ci` 改成 `lazy var` |
| B22 | `MCPDocReader.nativeMinChars`（`MCPDocReader.swift:31-32`）与 `NativePDFTextProvider.isLikelyScanned` 同一个 8 字门槛 | A2 删掉后只剩 MCP 那一份 |
| B23 | `PageHolding.bytes(of:)`（`MemoryDiag.swift:116`）与 `PageRenderEngine.cost(of:)`（`PageRenderEngine.swift:82`，注释说「别再各写一遍」） | 都走 `PageRenderEngine.cost(of:)`（或一个 `CGImage.byteCount`） |
| B24 | 侧栏行图标在 `QuickOpenItem.swift:147, 155, 160` 再写一遍（注释「同侧栏那一行」，对应 `SidebarViewController.swift:716, 723, 731`） | 一个「内容类型 → SF Symbol」表 |
| B25 | `Shortcuts.reserved`（`Shortcuts.swift:328-356`）把主菜单的快捷键再写一遍（对应 `Window/MainMenu.swift:119, 139` 等） | 从同一张表生成菜单和保留表（置信度中） |

### B-2 跨端刻意重复（契约，保留，但要保持同步）

| Mac（本区） | 另一端 | 校验手段 |
|---|---|---|
| `PenPreset.swift`：`PenBrushType.strokeWidth` / `fountainTaper` / 铅笔参数、`InkRender.jitter/perp` | `server/web/src/lib/inkmath.ts`；安卓 `shared/InkRenderer.kt` | `spike/web-ink-vectors.swift` → `.txt`，`server/web/test/inkmath.test.ts` |
| `InkEdit.swift`（切段、尺子吸附、平移缩放） | 安卓 `shared/InkEdit.kt`（`InkEditTest.kt`）；尺子吸附另有 `server/web/src/lib/inkmath.ts` | `spike/ink-cross/` 向量 |
| `InkModel.swift` 的 `InkStrokePayload.read` 取点规则 | 安卓 `local/store/Payloads.kt`（`BINARY-INK-PLAN.md §3`） | `spike/ink-blob-vectors.txt` |
| `ScanAlign.swift`（变换公式、参数表、戳、`displayKey`） | 安卓 `shared/ScanAlign.kt`、`server/web/src/lib/align.ts` | `SCAN-ALIGN-PLAN.md §2/§3`，`web-ink-vectors` 里含对齐向量 |
| `TOCMerge.swift` | 安卓 `shared/TocMerge.kt` | `spike/toc-merge-test.swift` |
| `NoteBubbleMetrics.swift` 比例常数；`TextNoteModel.swift` 的 `NoteCardDrag` / `NoteCardPin` | 安卓 `shared/NoteBubbleGeom.kt`、`shared/NoteCardDrag.kt` | 无向量（建议补） |
| `ScratchPadModel.swift` 的 `pageRefWidth` / `eraserRefWidth` / `ScratchPattern` 编码；`BoardModel.swift` 的 `BoardTemplate` 编码、`BoardLayout`、`BoardTemplateGeometry` | 安卓 `shared/ScratchGeom.kt`、`shared/BoardPaging.kt`（`PROTOCOL.md §4.4`） | `board-store-test` 只测 Mac 一侧 |
| `TextNoteModel.swift` 的 `NoteDisplay` 线上编码、`HighlightStyle`；`HighlightModel.swift` payload 键 | 安卓 `LibraryStore.textFills` / `PROTOCOL.md` | 无向量 |
| `Exercise.swift` 的 `resumeIndex`、`ExerciseScope.looseId` / `key` | 安卓 `local/exercise/Exercise.kt`（`PROTOCOL.md §4.9`） | 无向量 |
| `WebBridgeScript.scrollSource` | 安卓 `local/web/WebPageController.kt` | 无 |
| `CustomTOC` / `ReviewMark` / `Bookmark` 的 `note.kind` 与 payload 键 | 安卓库读取 | 无 |
| `PaddleOCR` / `LocalOCR` 的 `providerID` | 各端 OCR 缓存键 | `ocr-local-test` |

注意：上表里好几处源码注释还写着已经删掉的 `web/`、`capture.html` 是对端（见 E2），真正的对端以本表为准。

---

## C. 过大（文件 1 个，函数 4 个）

### C1 `Sources/App/Exercise.swift`（1619 行，CLEANUP-NOTES 三已记）——按职责拆的具体行号

| 新文件 | 来自 | 内容 |
|---|---|---|
| `ExerciseModel.swift` | `:1-334` + `:335-589` | 题型、payload、文章、高亮、`ExerciseRegion`、`Exercise`（判题、作答回看、续做位置、不关联 PDF 的那一支） |
| `ExerciseResponse.swift` | `:590-708` | `ExerciseResponse`、`ExerciseJudge`、`ExerciseInk`、`ExercisePayload.detached` |
| `ExerciseImport.swift` | `:710-1121` | 导入校验与去重（顺带做 D4） |
| `ExerciseSummary.swift` | `:1123-1211` | 侧栏计数 |
| `ExerciseChapter.swift` | `:1213-1364` | 章节节点、`ExerciseTag`、`ExerciseChapter`、`ExerciseChapterTree` |
| `ExerciseGroupNode.swift` | `:1366-1458` | 侧栏 / 平板抽屉分组 |
| `ExerciseScope.swift` | `:1460-1619` | `ExerciseFilter` + `ExerciseScope`（顺带做 D3） |

本区其余文件都在 520 行以内。

### C2 超过 80 行的函数

| 位置 | 行数 | 拆法 |
|---|---|---|
| `ScanAlign.swift:220-410` `ScanAlignDetector.measure` | 191 | 已按 ①~⑥ 标了步骤：拆成 `darkPixels`（①）、`skewAngle`（②，含 `score`）、`deskew`（③）、`rowBands`（④）、`bandEdges`（⑤）、`clusterEdge`（⑥）六个 `@_optimize(speed)` 静态函数，参数用裸指针 / `UnsafeBufferPointer`。🔴 注释要求内层循环保持指针 + `while`（Debug 包慢 22 倍），拆的时候不许改回数组；拆完用 `spike/scan-align-test.swift` 和 Debug 计时各验一次 |
| `Exercise.swift:855-946` `ExerciseImport.validateBody` | 92 | 抽 `validateOptions`、`parseLetters(raw:keys:field:)`（`answer` 与 `user_answer` 两段几乎一样：`:887-896`、`:918-932`）、`validateLocation`（见下） |
| `Exercise.swift:950-1030` `ExerciseImport.validateFree` | 81 | 抽 `validateBlanks`；`answerSource` → `region` → `next` → `skip` 这串 `switch` 在 `:903-922` 与 `:1004-1023` 逐字重复，提成一个函数后两边各少 20 行 |
| `PageRenderEngine.swift:312-392` `request(_:completion:)` | 81 | 拆出 `produceImage(_ r: Request) -> (CGImage?, String)`（夜间反转 / 磁盘 / 渲染 / 增强 / 落盘），`request` 只管在途去重、过期丢弃、写缓存、回主线程 |

---

## D. 补丁式写法（9 条，每条写了更好的做法）

| # | 位置 | 现状 | 更好的做法 | 把握 |
|---|---|---|---|---|
| D1 | `OpenTrace.swift:92-134`；`DocTabModel.swift:1068, 1104`（引用） | 「打开完成」靠阅读区每次 body 求值调 `noteViewport` / `noteImage` / `noteInkDraw`——那是 SwiftUI 版的接法，AppKit 改写后没人调；`inkPending` 只置真不置假，注释指向不存在的 `traceOpenFrame` | 由 `ReaderView` 在「可见页的页图与笔迹都已上屏」这个点报一次（它的渲染完成回调里本来就知道），或者干脆只保留分段计时、去掉完成判定；二选一，别留半套 | 高 |
| D2 | `NoteTree.swift:245-256, 289-298, 336, 372-374`；`MarkdownLink.swift:24-44`；调用方 `WorkspaceManager+Markdown.swift:285-303` | 别名表 `NoteIndex.aliases` 是为旧引擎「把 `[[名字\|别名]]` 的别名当 id 递过来」打的补丁，而且每次 `refreshNotes()` 都要把**每篇笔记的正文**同步读一遍来登记 | 新引擎 `wikiInfo(for:)` 拿到的已是去掉别名的目标（`Sources/Markdown/WorkspaceWikiIndex.swift:81-82` 注释）；`KnowledgeLinks` / MCP 走 `NoteIndex.note(for:)` 也会先 `linkTarget` 去别名。确认后删掉别名表、`addAlias`、`wikiAliases`、`registerAliases` 与整篇读正文 | 中高（先写一条「带别名的链接不靠别名表也能解析」的测试再删） |
| D3 | `Exercise.swift:1485-1619`；`QuickOpenItem.swift:171-186` | `ExerciseScope` 九个平铺 case 其实是 {全部, 错题, 收藏} × {不限, 某书, 某章} 的乘积，于是每个属性（`symbolName` / `key` / `init(key:)` / `ownerId` / `loosePath` / `isMistakes` / `includes`）都是九路 `switch`，`QuickOpenItem` 又对三种「章」各抄一遍 | `struct ExerciseScope { var set: .all/.wrong/.starred; var place: .anywhere/.document(id)/.chapter(id, path) }`，属性按两个维度各写一次；`key` 字符串格式保持不变（是安卓 `ExScope`、`PROTOCOL.md §4.9` 的契约） | 中 |
| D4 | `Exercise.swift:903-922, 1004-1023, 1032-1073` | `Result` + 每步一个 `switch case .failure(let why): return .failure(why)` 的阶梯 | 校验函数改成 `throws`（`Rejected: Error`），调用处 `try`，阶梯全部消失；对外的 `validate` 仍可包一层返回 `Result` | 高 |
| D5 | `PageRenderEngine.swift:190-216`；`ScanEnhance.swift:56-57` | 缓存键是拼起来的字符串，靠「含 `#t` 就是贴片」「末位是 1 就是夜间」「含 `#w<宽>#n`」来反推；为此 `ScanEnhanceParams.signature` 被迫规定「不能出现字母 t」 | 一个 `RenderKey` 结构体（显示身份 / 页 / 基图或贴片参数 / 增强签名 / 夜间），`Hashable` 直接当缓存键，`isTile` / `lightKey` / `flippedNight` 变成属性，只有落磁盘时才转字符串 | 中 |
| D6 | `TextNoteModel.swift:57, 233`；`ImageNoteModel.swift:79-83`；`MarkdownImport.swift:42` | 类型「放这里是因为 spike 都编这个文件」、常数「写字面量是为了 spike 不必编 Store」、文件系统函数「放这里是为了 spike 跑得到」——为了让单文件脚本能编，把东西放在不该放的地方 | 先建测试 target（CLEANUP-NOTES 四.1），再按职责拆：`NoteCard*` → `NoteCard.swift`，`HighlightStyle` → `HighlightModel.swift`，常数走 B6 | 高 |
| D7 | `BookmarkModel.swift:89-151` | 模型文件里有一段 `extension DocSession`（增删改书签、起草命名框） | 挪到 `DocSession+Bookmarks.swift`，模型文件只留 `Bookmark` 与编解码 | 高 |
| D8 | `WebDocFiles.swift:46-57` | 先调一次 `WebAssets.byteRange`，失败后再按字符串判断「是不是合法但越界」又调一次 | `WebAssets.byteRange` 返回三态枚举（没有 Range / 可满足 / 不可满足），这里一个 `switch` 出 200/206/416 | 中 |
| D9 | `ScratchPadModel.swift:219`；`BoardModel.swift:215` | 库里 id 不是合法 UUID 时随手造一个新的顶上（同文件 `BoardPage.init?(row:)` 却返回 nil，规则不一致） | 改成可失败构造，坏行跳过并记日志（见 G4） | 高 |

---

## E. 注释 / 文档走样（10 组）

**E1 注释里还在说已经不存在的 SwiftUI 时代类型**（`ContentView`、`ReaderSurface`、`PageStreamView`、`PageCellView`、`InkStaticLayer`、`ThumbnailListView`、`RefWindowView`、`ReaderPane`、`RefScratch`、`TOCListView`、`InspectorView`、`PenToolbar`；`grep -rn "struct ContentView\|class ContentView\|struct ReaderSurface" Sources` → 无定义）：
`ImageThumbCache.swift:6`、`InkPaste.swift:6`、`HighlightModel.swift:28, 30`、`JumpHistory.swift:56`、`JumpHistoryPanel.swift:6`、`RefWindowModel.swift:11, 51, 103-104, 107, 228`、`PageText.swift:6`、`PageGeometry.swift:7, 60`、`PageRenderEngine.swift:13, 251`、`OpenTrace.swift:14, 91, 97, 116, 199`、`MemoryDiag.swift:121-122`、`NoteMarkdown.swift:31`、`NoteBubbleMetrics.swift:3`、`InkWindow.swift:103`、`BookmarkModel.swift:7, 90`、`PenPreset.swift:3-4, 30, 70, 89`。

**E2 注释里还把已删除的 `web/`（平板采集页）当对端**：`InkEdit.swift:6-8, 106`（实际对端是安卓 `InkEdit.kt`，红线 10 已作废）、`PenPreset.swift:4, 30, 41, 70-72`（`capture.html`；实际对端 `server/web/src/lib/inkmath.ts` + 安卓）、`NoteBubbleMetrics.swift:8`（「web `render.ts BUB`」，`server/web` 里没有对应实现，现在只有安卓）、`TOCMerge.swift:4-5`（「web 与安卓两端」，现在只有安卓）。

**E3 注释描述的是换掉的旧 Markdown 引擎**（`WikiLinkService` / `makeDisplayState` / `styleWikiLink` / `resolve(displayName:)` / `name(forID:)`）：`MarkdownLink.swift:12-15, 26-28, 101-105`；`NoteTree.swift:247-253, 365`；`NoteTree.swift:233-235` 还写着「改名 / 挪目录链接就断，用户接受」，而 2026-11-17 起已经联动改链接（同文件 `:420`）。文档 `docs/MARKDOWN-NOTES-PLAN.md:37, 79-80, 158, 182, 191, 205` 同样描述旧引擎接口。

**E4 注释里的事实已过时**：`MemoryDiag.swift:11-15` 说每张页图在内存里 ×2、夜间图走 `createCGImage` 不入账——现在 `PageRenderEngine.copiesPerImage = 1`（`PageRenderEngine.swift:79`），夜间图走 `makeImageRaw`（`PageBitmap.swift:246-262`）；`PageRenderEngine.swift:72` 仍断言「×2 对每一张图都成立」；`PageBitmap.swift:220` 说缓冲「由 `draw` 自己 malloc、回调 free」，实际是 `makeImageRaw` 里 `mmap` / `munmap`。

**E5 文档注释挂错了对象**：`TextNoteModel.swift:4-9` 是 `TextNote` 的说明，却挂在 `NoteSource`（`:14`）头上；`PageRenderEngine.swift:143-146`「系统内存压力响应」挂在 `relieveMallocPressure` 上；`PageRenderEngine.swift:300`「入队渲染…」挂在 `renderOffMain` 上（应属 `request`）；`Exercise.swift:3-4` 文件头与 `ExerciseKind` 的说明连成一块。

**E6 注释与代码不符**：`OCRTextSelect.swift:8` 说「其余 0.8」，代码（`:30-36`）对所有非 CJK、非空格的字都给 0.55；`NoteMarkdown.swift:63` 说标题倍率「与 `MarkdownNoteEditor.applyNoteTypography` 同一份」——该函数不存在（`grep -rn applyNoteTypography Sources` → 只有这条注释）；`ScheduleText.swift:125` 说「日程页把它们列成按钮」，函数无人调用（A13）；`NoteTree.swift:283` 说 frontmatter 别名由调用方加，没有调用方（A4）。

**E7 `docs/agents/STRUCTURE.md` 与代码不符**：
- 第 5 行「`InkPaste`…`InkClipboard`…两者测试 `spike/ink-undo-test.swift`」——该 spike 的编译清单里没有 `InkPaste.swift`，`InkPaste` 零测试；
- 「`MarkdownLink`（只扫描不改写：…frontmatter 别名）」——见 A4；
- 各 spike 后面写的「（66 项）」「（62 项）」「（39 项）」「（280 项）」「（28 项）」「（48 项）」「（26 项）」与脚本对不上（按断言调用静态计数：`markdown-link-test` 157、`trash-test` 72、`backup-retention-test` 32、`exercise-test` 448、`ocr-local-test` 35、`exercise-free-answer-test` 31、`exercise-note-test` 24）。这类数字无法验证、必然走样：建议删掉，改成「运行命令 + 脚本自己打印总数」。

**E8 其他文档**：`docs/REQUIREMENTS.md:120`（气泡比例「三端契约」含 web `render.ts BUB`）；`docs/MCP-PLAN.md:419, 653`（引用要删的 `NativePDFTextProvider`）；`docs/INK-PAGING-PLAN.md:122`（旧平板网页 `render.ts:312`）。

**E9 命名前缀不统一**（项目规定 `tech.xvanturing.`）：队列名 `PageRenderEngine.swift:92, 98`（`com.xvan.unireader.*`）、`ProgressLog.swift:28`（`com.xvan.UniReader.*`）、`WebDocLocalServer.swift:19`（`unireader.web-local`）；通知名 `Shortcuts.swift:368`（`com.xvan.UniReader.shortcutsChanged`）与 `TrashModel.swift:21`（`UniReaderTrashAnnotationsRestored`）两种写法。

**E10 文档说的测试其实是替身**：`spike/text-search-test.swift:6, 24` 自己定义了一个假的 `PageGeometry`，`spike/search-results-card-test.swift:22` 假的 `TOCEntry.chapterLabel`——真函数并未被测（见 F）。

---

## F. 可测性：纯逻辑清单与覆盖

### F1 已有 spike 覆盖（迁进测试 target 时原样搬）

| 类型 / 函数 | 文件 | spike |
|---|---|---|
| `SidebarOrder` | `SidebarOrder.swift` | `sidebar-order-test` |
| `NavHistory` | `NavHistory.swift` | `nav-history-test` |
| `JumpHistory` | `JumpHistory.swift` | `jump-history-test` |
| `CanvasMargin` | `CanvasMargin.swift` | `canvas-margin-test` |
| `InkEdit` | `InkEdit.swift` | `ink-edit-test`、`ink-cross/` |
| `InkDelta` / `InkUndoStack` / `InkPatch.merge`、`InkClipboard` | `InkUndo.swift`、`InkClipboard.swift` | `ink-undo-test` |
| `InkWindow` | `InkWindow.swift` | `ink-window-test` |
| `InkStroke` 编解码、`decodeAll`、画板条目 | `InkModel.swift` | `ink-blob-test`、`ink-payload-fast-test`、`ink-store-test`、`board-store-test` |
| `NoteType`、`NoteCardZone` / `NoteCardPin` / `NoteCardDrag`、`TextNote` 编解码 | `NoteTypeModel.swift`、`TextNoteModel.swift` | `note-type-test`、`ai-thread-store-test` |
| `OCRTextSelect` | `OCRTextSelect.swift` | `ocr-char-select-test` |
| `OCRWatermark` | `OCRWatermark.swift` | `ocr-watermark-test`（+ `-real`） |
| `PaddleOCR.parse`、`OCRBackend`、`LocalOCR` | `PaddleOCR.swift` 等 | `ocr-parse-test`、`ocr-local-test` |
| `TextSearch`（`assemble` / `collapse` / 索引匹配） | `TextSearch.swift` | `text-search-test`（带替身） |
| `QuickOpenMatch` | `QuickOpenMatch.swift` | `quick-open-match-test` |
| `PageAlign` / `ScanAlignTable` / `Detector` / `Solver` | `ScanAlign.swift` | `scan-align-test` |
| `PageLayout` | `PageLayout.swift` | `page-layout-test` |
| 页图键换算 | `PageRenderEngine.swift:190-216` | `page-disk-cache-test` |
| `TOCMerge`；`CustomTOCItem` / `ReviewMark` / `ReviewFilter` | `TOCMerge.swift`、`CustomTOC.swift`、`ReviewMark.swift` | `toc-merge-test`、`toc-review-test` |
| `KnowledgeLinks`、`NoteIndex.pdfAnchor` | `KnowledgeLinks.swift`、`NoteTree.swift` | `knowledge-links-test` |
| `MarkdownLink`、`NoteRoot` / `NoteRef` / `NoteFolder` / `NoteIndex`（含 `relinked` / `linksBroken`）、`MarkdownImport` 路径与复制 | 三个文件 | `markdown-link-test` |
| `MarkdownOutline`、`NoteMarkdown` | 两个文件 | `markdown-outline-test`、`note-markdown-test` |
| `ScheduleDay` / `ScheduleTime` / `ScheduleText` | `ScheduleText.swift` | `schedule-test` |
| `BackupFile` / `BackupRetention`、`Trash` | 两个文件 | `backup-retention-test`、`trash-test` |
| `WebBridgeScript` | `WebBridgeScript.swift` | `web-doc-test`、`web-scroll-test` |
| `BoardLayout` / `BoardTemplateGeometry` / 画板编解码、`ScratchViewport` / `ScratchBounds` | `BoardModel.swift`、`ScratchPadModel.swift` | `board-store-test`、`scratch-store-test`、`scratch-tiles-test` |
| `Exercise*` 大部分 | `Exercise.swift` | `exercise-test`、`exercise-note-test`、`exercise-free-answer-test` |

### F2 没有覆盖的纯逻辑，以及单元测试该断言什么

| 类型 / 函数 | 位置 | 应断言 |
|---|---|---|
| `SnapshotDiff` | `SnapshotDiff.swift` | 新加与改值的进 `changed` 且保持当前顺序；没变的不进；删掉的进 `gone`；`snapshot` 回环；`isEmpty` / `count`；重复 id 当场崩（文档化的行为） |
| `InkPaste.place` / `placeOnCanvas` | `InkPaste.swift` | 包围盒中心对齐落点；空内容返回空；撞页边整体停住不压扁（含画板 `xRange`）；源图层不存在落到当前层；笔记类型不存在清空；`createdAt` 刷新；草稿纸来的按目标页纵横比折回；`placeOnCanvas` 默认错开 24、`padId` / `page` 改写、页内来的按源页纵横比折成画布点 |
| `InkLayer.next` / `rotatingColorKey` | `InkLayerModel.swift` | 命名序号、颜色按色板轮换、`sortOrder = 最大 + 1`、空数组 |
| `OCRFlow.columnGroups` | `OCRFlow.swift` | 单栏一组；双栏两组；间距大的散节点各自一组；组号按出现顺序；空输入 |
| `PageGeometry` | `PageGeometry.swift` | 0/90/180/270 四种旋转下 `normalizedRect` 与 `pageSpacePoint` 互逆；CropBox 原点非零；带 `PageAlign` 的重载与 `PageAlign.alignedNorm/rawNorm` 一致 |
| `TOCEntry.chapterLabel` | `TOCEntry.swift:53-65` | 同页取先序靠后（更深一层）；坏书签（无页）跳过；在第一项之前返回空串 |
| `Highlight` / `ImageNote` / `Bookmark` 编解码；`String.flattenedQuote` | 三个模型文件；`HighlightModel.swift:35-48` | 往返一致；旧 payload 缺 `style` / `display` / `card` / `source` 时取默认；矩形数组长度不足补 0；`ImageNote` 没有 `image` → nil；固定一份 JSON 金样当安卓契约；`flattenedQuote` 汉字之间直接接、西文补一个空格 |
| `NoteBubble` / `ImageBubble` | `NoteBubbleMetrics.swift` | 固定 / 跟页缩放两种口径的各项尺寸；`fitWidth` 夹在最小最大宽之间；`origin` 右侧放不下翻到左侧；`cardWidth` 不小于最小宽；`ImageBubble.size` 横图 / 竖图 / 缺图三种 |
| `KeyCombo` / `Shortcuts` | `Shortcuts.swift` | 存储串往返（含键本身是 `+`、方向键、F 键）；非法串返回 nil；显示顺序 ⌃⌥⇧⌘；`isMenuSafe`；`conflict` 能撞上保留键和别的动作；`set` 设回默认值时删掉覆盖项 |
| `WebDocFiles.reply` | `WebDocFiles.swift` | 未知路径 404；文件未下载 404；整份 200 带长度；Range 206 的头；越界 416；多段 Range 退回 200；空文件；`isHTML` |
| `RenderImageCache` | `PageRenderEngine.swift:397-513` | 按最久未用淘汰；成本累计；单张超限时仍留住刚写入那张；`reservedCost` 扣额度但至少保留 1/4；`trim(toFraction:)` 不改上限；`purge` |
| `ImageThumbCache.bucket` | `ImageThumbCache.swift:27-29` | ≤256 → 256，…，>1024 → nil |
| `NoteFileWatcher.canonicalPath` | `NoteFileWatcher.swift:46-62` | `/var` → `/private/var`；文件已删时按父目录解析；NFD 变 NFC |
| `MarkdownImport.walkDirs` | `MarkdownImport.swift:66-78` | 空目录列出；点开头与 `trash` 跳过 |
| `QuickOpenItem.exercise` / `tocItems` / `HeavyInput ==` | `QuickOpenItem.swift:55-128` | 题号与小节拼标题；坏书签跳过；目录树比内容不比 id |
| `ExerciseRegion.isValid` / `cleanNext` / `cleanSkip`；`ExerciseGroupNode.looseGroups` / `chapters` | `Exercise.swift:299-333, 1419-1447` | 越界、零宽高、超过 3 页截断、全跳过 → nil；分组树顺序 |
| `BackupRetention` 跨夏令时 | `BackupRetention.swift:88` | 用固定时区（如 `America/New_York`）造 11 月第一周的日期，验证「每天一份」不丢最早那天（见 G3） |
| `MCPMarkdownText.outline` 与 `MarkdownOutline.headings` | 见 B10 | 同一份正文两者结果一致（合并前先用这条测试把差异钉出来） |

另：`spike/live-ink-box-test.swift` 用 `sed` 截源码编译（CLEANUP-NOTES 四.1 已记）；`spike/markdown-properties-test.swift` 测的是死代码（A3）。

---

## G. 顺带发现的正确性问题（10 条）

| # | 位置 | 问题 |
|---|---|---|
| G1 | `OpenTrace.swift:98-134`；`DocTabModel.swift:1068`；`Settings/SettingsView.swift:116` | 打开耗时账本永远走不到「完成」：`inkPending` 置真后没人置假，`noteViewport` / `noteImage` / `noteInkDraw` 没人调。每次打开都等 30 秒按「超时（未齐）」结账、页图一栏是「无可见页」，设置 ›「诊断」里显示的全是这种误导数据 |
| G2 | `BackupService.swift:206-218` | 还原：`manager.teardown()` 之后才 `try? removeItem` 三个文件再 `copyItem`。删除失败被吞掉 → 复制报「已存在」，此时连接已关、App 不退出也不能用；复制失败 → 工作库已经没了（还原点在，但要用户手工找回）。应先把备份复制成库旁边的临时文件，关连接后用 `replaceItemAt` 原子替换，失败就不退出并告诉用户还原点在哪 |
| G3 | `BackupRetention.swift:88` | 「每天一份」的下界用 `startOfDay - (n-1) × 86 400 秒` 算，跨夏令时结束那周会落到某天 01:00，导致最早那一天的备份不算在内；改用 `calendar.date(byAdding: .day, …)` |
| G4 | `ScratchPadModel.swift:219`；`BoardModel.swift:215` | 库里 id 坏了时 `?? UUID()` 换一个新 id：下次落库会写出一行新的、旧行留着，草稿纸 / 画板悄悄变成两份 |
| G5 | `PaddleOCR.swift:59-75`；`LocalOCR.swift:62` | 用户看得到的错误文字（经 `DocSession.ocrLastError` → `Window/Panels/ToolbarPanels.swift:313`）是写死的中文，没走 `L()` |
| G6 | `WebDocLocalServer.swift:96-106, 178`；`WebDocFiles.swift:36` | 本机网页服务每个请求都回主线程处理，在主线程上取文件属性、整份读 html；工作区在慢的外置盘上时会卡界面。应在服务自己的队列上处理，只把「找工作区与网页」放主线程 |
| G7 | `BackupService.swift:108-109` | 稀释时 `try? removeItem` 吞掉错误，随后照样记「稀释掉 …」日志，删失败也看不出来 |
| G8 | `Exercise.swift:134-138` | `ExercisePayload.data()` 编码失败时返回 `"{}"`，会把一道题静默写成空题（实际几乎不会失败，但应抛错或断言） |
| G9 | `MarkdownImport.swift:96-104` | `writeAtomically` 在 `replaceItemAt` 失败时留下 `.part` 文件 |
| G10 | `PageLayout.swift:21-22` vs `InkClipboard.swift:114` / `ScratchPadModel.swift:89` | 缺页面尺寸时的兜底纵横比 1.4 与 1.4142 两套（B20），同一页在不同地方算出不同高度 |

没发现对外部数据的强制解包：本区的 `!` 都落在内部常量或刚检查过的值上（如 `PaddleOCR.swift:82` 常量 URL、`QuickOpenMatch.swift:325` 已判非空）。

---

## 最值得先做的 5 件事

1. `Sources/App/OpenTrace.swift:98-134` —— 设置 ›「诊断」显示的打开耗时全是假的超时记录，要么接上 AppKit 阅读区，要么删掉完成判定（G1 / D1）。
2. `Sources/App/BackupService.swift:206-218` —— 还原时先关连接再删库再复制，失败就丢库或卡死，应改成先备好临时文件再原子替换（G2）。
3. `Sources/App/NoteTree.swift:245-256` + `WorkspaceManager+Markdown.swift:285-303` —— 为旧引擎打的别名补丁仍在每次刷新时读全部笔记正文，换引擎后多半可以整套删除（D2）。
4. `Sources/App/MarkdownProperties.swift`、`OCR.swift:14-54`、`PageText.swift:22-52` —— 三块确定没人用的代码（约 230 行）连同测试一起删（A1-A3）。
5. `Sources/App/Exercise.swift:855-1073` —— 导入校验改成 `throws` 并把原题框校验收成一处（现在 3 处规则不一），顺带完成 1619 行文件的拆分（D4 / B19 / C1）。
