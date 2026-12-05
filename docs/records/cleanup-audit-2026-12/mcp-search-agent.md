# 代码审查：`Sources/MCP/` · `Sources/Search/` · `Sources/Agent/` · `Sources/AI/`（只读，2026-12-05）

范围：上面四个目录（共约 1.66 万行，`Sources/MCP` 37 个文件 10585 行）。别的目录只在核对引用时看。
环境：Linux 实例，没有 swiftc / xcodebuild，所有结论来自 grep 与读代码；凡是「编不过」「跑不过」的判断都标了依据，需要在 Mac 上实跑确认。
已在 `docs/CLEANUP-NOTES.md` 里的条目不重复写，只在相关处注明「扩展 CLEANUP-NOTES 某条」。

总览（条数）：A 死代码 8 · B 重复 23 · C 过大 4 个文件 + 16 个函数 · D 补丁式写法 13 · E 注释 / 文档不一致 17 · F 缺测试 14 · G 正确性隐患 12

---

## A. 没用的代码

每条都写了查法。查法里的 `Sources spike` 指仓库根下这两个目录；另外用脚本把四个目录里声明的名字逐个在 `Sources/`、`spike/`、`server/Sources/` 里按整词数过一遍（排除声明那一行），再逐条人工复核（协议方法、`@objc`、`#selector`、UserDefaults 键、通知名都核过）。

| # | 位置 | 内容 | 查法与结果 |
|---|---|---|---|
| A1 | `Sources/AI/AIPanelModel.swift:82` | `static let windowID = "ai-panel"`：注释说是 SwiftUI `Window` scene 给 `openWindow(id:)` 用的，窗口层 2026-09-01 已改 AppKit | `grep -rn 'windowID\b' Sources/AI` 只有第 28 行（注释）和第 82 行（声明）；`grep -rnw windowID Sources` 其余命中全是 `session.windowID` / `tabs.windowID`（别的类型的属性） |
| A2 | `Sources/AI/AIPanelModel.swift:155`、`:163`、`:122`、`:97` | `seedInlineOpen(_:)`、`setInlineWidth(_:)` 没有调用方；`inlineWidth` 只在 `setInlineWidth` 和 `init`（:252）里写、从来不读；`inlineWidthKey` 只服务这两处 | `grep -rn 'seedInlineOpen\|setInlineWidth\|inlineWidthKey' Sources spike` 只命中声明与它们自己内部；`grep -rn '\$inlineWidth\|\.inlineWidth' Sources` 无外部读取 |
| A3 | `Sources/AI/AIProvider.swift:101` | `static let safariUserAgent`（整条 Safari UA），实际用的是 `AIPanelModel.safariAppName`（:91, :412） | `grep -rn 'safariUserAgent' Sources spike` 只有声明 |
| A4 | `Sources/MCP/ExerciseInkRender.swift:7` | `static let penWidth: Double = 2.6`，画笔宽实际用每笔自己的 `s.width`（:11） | `grep -rn 'penWidth' Sources spike` 在 `ExerciseInkRender` 里只有声明 |
| A5 | `Sources/MCP/MCPCatalog.swift:177` | `func tool(named:)` | `grep -rn 'tool(named' Sources spike` 只有声明；`MCPResources` 走的是 `catalog.call` |
| A6 | `Sources/MCP/MCPFacade.swift:536`、`:539` | `DocTarget.session`、`DocTarget.workspaceName` 只在构造时赋值（:551, :584-586），没有任何读取。`session` 还是个只许主线程碰的 `DocSession`，被装进结构体带出 `MainActor.run`，留着反而有误用风险 | `grep -rn 'target\.session\|doc\.session\|DocTarget' Sources` 只有声明、构造与 `pageMarks(_ t:)`（只读 `documentId` / `store`）；`grep -rn workspaceName Sources/MCP` 只有声明与两处构造 |
| A7 | `Sources/MCP/MCPFacade.swift:1022` | `importWorkspace(workspacePath:)` 只是 `manager(workspacePath:)` 换个名字，唯一调用方 `MCPTools+Document.swift:92` | 不是死代码，是多余的转手一层；直接调 `manager` 即可 |
| A8 | 网页 AI 的「内置形态」残留：`Sources/AI/AIPanelModel.swift:62-75`（`AIHost.inline`、`AIPanelMode.inline`）、`:107-192`（展开状态 / 宽度 / `toggleInlineActive`）；外部 `Sources/Window/AI/ConsultPanelNSView.swift:30` 的 `inline` 参数 | 内置面板的界面已删（`AI-PLAN.md` 现状摘要：「内置形态的界面随 AI 面板进 Inspector 时已删」），全工程只有 `AuxWindows.swift:146` 一处 `ConsultPanelNSView(host: .window, inline: false)`，`inline: true` 的分支走不到 | `grep -rn 'ConsultPanelNSView(' Sources` 只有这一处。注意：`setMode(.inline)` 仍可从浮窗菜单「Show Inside the Window」（`AuxWindows.swift:374, :439`）进去，见 G10 |

不算死代码、但要在清理时一起决定的：
- `Sources/Search/SearchSources.swift:18-19` 的 `Probe.hit("search.fileLookup")` / `"search.fileLookupOnMain"`：性能这一轮加的计数，`Sources/SelfTest/SelfTest.swift:865-872` 靠它断言。CLEANUP-NOTES「六」只列了阅读区的诊断，这一处应补进去一起决定去留。
- `Sources/Agent/AgentChat.swift:347` 与 `:427` 两个 `// MARK: - 发消息`，前一个其实标的是「图片附件」那段（:349 又写了一遍 `// MARK: - 图片附件`），删掉第 347 行即可。
- **`Sources/AI/` 整体有没有没用的文件**：没有整个文件没人用。`AIThread`（库里的 `note kind=1`，`DocSession` / `WorkspaceManager` / 回收站 / MCP `list_annotations` 的 `ai_thread` 都在读）、`AIProvider` / `AIWebView` / `AIPanelModel`（停用但用户要求保留，入口由 `AIPanelModel.available = false` 关着）都还在用。真正的问题是边界：`PageSnip` / `PageSnipRender` 被阅读区截图（`Reader/ReaderView+Snip.swift`）、出图引擎（`App/PageRenderEngine.swift`）、习题原题（`Window/Exercise/ExerciseOriginal.swift`）、Agent（`Agent/AgentChat.swift:902` 用 `PageSnip.maxLongEdge`）共用，却放在停用模块的目录里，见 D11。

---

## B. 重复的逻辑

| # | 重复的地方 | 应该只留一处 |
|---|---|---|
| B1 | **「这个标签在显示什么」写了三遍**：`MCPFacade.tabDTO`（`MCPFacade.swift:313-360`）、`MCPFacade.currentView`（`MCPFacade.swift:599-681`）、`AgentPanelModel.context(of:)`（`Agent/AgentPanelModel.swift:99-131`）。三份认得的种类已经不一样：`tabDTO` 认 pdf / markdown / board / exercises / schedule / web / image；`currentView` 没有 board（画板标签报成 `empty`）；Agent 那份只认 markdown / exercises / schedule / pdf，画板、网页、图片标签都说成「No document is open」 | `DocTabModel` 上一个枚举 `content`（`.pdf(id) / .markdown(ref) / .board(id) / .exercises(scope) / .schedule(day,item) / .web(id) / .image(ref) / .empty`），MCP 的两个 DTO 和 Agent 的提示词都从它生成；输出 schema 的 `content_type` 取值也从同一个枚举的 `allCases` 生成（根治 G1） |
| B2 | **「文档在哪个工作区」的解析写了 7 遍**：`MCPFacade.swift:481-493`（openDocument）、`:555-565`（resolveTarget）、`:736-748`（annotations）、`:857-870`（writeTarget）、`MCPFacade+Annotations.swift:170-174`（updateDocuments，多个 id 版）、`MCPTools+Stats.swift:58-62`（注释原话「同 `writeTarget`」）、`MCPTools+TOCReview.swift:261-266`（`reviewWorkspace`，规则还不同：没有 key 窗口时退到第一个开着的工作区）；`MCPFacade+Board.swift:10-12` 又是一种候选顺序 | `MCPFacade` 一个 `workspace(containing ids: [String], explicit: String?)`，所有工具共用同一条「显式 > key 窗口里有的 > 任一开着的有的」规则，没有 key 窗口时怎么办也只定一次 |
| B3 | **「完整 id 或至少 8 位前缀、唯一才算」写了 12 遍**：`MCPFacade.swift:970-977`、`MCPFacade+Annotations.swift:54-60`、`MCPFacade+Exercises.swift:428`、`:674`、`MCPFacade+Links.swift:56`、`MCPFacade+Board.swift:20-25`、`MCPTools+AgentContext.swift:149-157`、`MCPTools+Memory.swift:248-256`、`MCPTools+Schedule.swift:428-447`（两个）、`MCPTools+Web.swift:342-354`、`MCPTools+TOCReview.swift:324-337`。细节各不相同：有的先 trim、有的不；有的转大写比、有的 `caseInsensitiveCompare`；有的整批报错（列出全部找不到的）、有的遇到第一个就抛 | 一个只依赖 Foundation 的纯函数 `MCPIDLookup.resolve(_ raws: [String], in items: [T], id: (T) -> String, noun: String) throws -> [T]`，放进 `MCPModels.swift`，spike 直接测 |
| B4 | **入参读取另起了一套**：`MCPArgs`（`MCPModels.swift:107-151`）只有 string / int / bool / pages；数组、对象、小数、矩形全在各工具里直接 `args.raw[...] as? [Any]`（44 处，`grep -rn 'args.raw\[' Sources/MCP`），行为不一：`MCPTools+Notes.swift:170-176` 遇到非字符串报错，`MCPTools+Search.swift:73`、`MCPTools+Schedule.swift:185-186, 214-215`、`MCPTools+Web.swift:157, 260, 292` 悄悄丢掉；`MCPTools+Exercises.swift:145-218` 又自己写了 `stringField` / `boolField` / `stringsArg` / `chapterArg`（就是 `stringsArg` 换了句报错）/ `regionArg` / `nextRegionsArg` / `skipPagesArg` / `optionsArg`；矩形参数三份：`MCPTools+Notes.swift:8-16`（查 0…1）、`MCPTools+Document.swift:357-363`（不查范围）、`MCPTools+Exercises.swift:180-184`（返回 `[Double]`）；小数 `frac` 直接 `as? NSNumber`（`MCPTools+Notes.swift:41`、`MCPTools+Reader.swift:104`），传字符串 `"0.5"` 会静默变成 0；颜色 / 画法 / 弹出方式的解析在 `MCPTools+Notes.swift:123-135` 与 `:279-303` 各写一遍 | 给 `MCPArgs` 补 `double`、`strings`、`object`、`objects`、`rect`、`enumValue` 读取器，带「路径前缀」（`exercises[3].region`）用于报错；颜色解析收成 `Highlight.color(named:)` 一处。全部是纯逻辑，进 `mcp-protocol-test.swift` |
| B5 | **页范围的 schema 手写三遍**：`MCPTools+Document.swift:144`、`:253`、`MCPTools+Reader.swift:127` 都是 `["anyOf": [["type": "integer"], ["type": "string"]], …]`，原因是 `MCPSchema.pageSpec`（`MCPModels.swift:195-198`）的说明写死了「最多 40 页」，筛选类参数用不了 | `MCPSchema.pageSpec(limit: Int?)`，说明按上限生成；`PageNo.parse` 的 `limit` 与它同源 |
| B6 | **出页图的整条流程两份**：`render_page`（`MCPTools+Document.swift:327-353`）与 `add_markdown_image`（`MCPTools+Markdown.swift:465-485`）都是「解析 width / format / include_marks / region → resolveTarget → 页数 → `PageNo.index` → `pageMarks` → `reader.render`」，格式字符串到 `PageRenderer.Format` 的换算也各写一遍 | 一个 `MCPPageImageRequest`（读参数）+ `MCPDocReader.render(target:request:)`，两个工具各自只管后面的事 |
| B7 | **OCR 行分组算法复制粘贴**：`MCPQuoteLocator.readingOrder`（`MCPQuoteLocator.swift:41-56`）与 `MCPDocReader.joinRuns`（`MCPDocReader.swift:323-350`）逐行相同，注释自己写着「同一条分行判据」。子串查找也有两份：`MCPQuoteLocator.find`（:65-72）与 `SearchText.firstRange`（`SearchText.swift:149-162`）；压空白：`MCPDocReader.flatten`（:213-215）与 `String.flattenedQuote`（`App/HighlightModel.swift:35`，后者还处理中西文接缝） | `OCRLines.group(_ runs:) -> [[TextRun]]` 放在 App 层（`OCRTextSelect` 旁边），两处都用它；子串查找留 `SearchText.firstRange` 一份 |
| B8 | **Agent 提示词与 MCP `instructions` 两份长文**：`Agent/AgentChat.swift:123-128`（`exercises` / `contexts` / `noteKinds`）与 `MCP/MCPServer.swift:157-249`（`instructions` 里同主题的几段）。已经不一致：Agent 那份提到 `exercise_link`、「只看没做过的」，`instructions` 没有（`grep -c exercise_link` 两个文件分别 1 / 0） | 学 `MCPTools.mathWriting` 的做法：每个主题一个常量（如 `MCPGuidance.exercises`），`instructions` 与 `AgentReaderContext.promptText` 都拼它 |
| B9 | **打开某工作区的搜索索引**：`SearchSources.indexID(ws)` + `SearchIndex.shared(workspaceID:)` 两行在 9 处重复：`MCPFacade+Search.swift:8-10, 65, 86`、`Search/KnowledgeGraph.swift:48`、`Window/SearchIndexWindow.swift:110`、`Window/QuickOpen/QuickOpenController.swift:579`、`Window/Markdown/NoteLinkCompleter.swift:250`、`ServerSync/ServerSyncCoordinator.swift:367-368`、`SelfTest/SelfTest.swift:856`；「抄来源清单 + refresh」在其中 5 处 | **扩展 CLEANUP-NOTES 一.2**（那条只点了 ⌘P 与 `[[`）：`SearchIndex.for(_ ws:)` + `SearchIndex.refresh(for ws:, kinds:, budget:)` 一处 |
| B10 | **命中结果的「同一处」键写两遍**：`SearchIndex.fuse` 里的 `key(_:)`（`SearchIndex.swift:403-410`）与 `SearchIndex.dedupe`（:587-602），规则相同但字符串不同（`exercise|…` 对 `ex|…`） | `SearchIndex.Hit.groupKey` 一个计算属性 |
| B11 | **「种类」全是字符串，各处各写**：块种类 `pdf / markdown / annotation / exercise / context / memory / conversation` 出现在 `SearchSources.swift`（产生）、`SearchIndex.swift:403-410, 590-597, 644`、`MCPTools+Search.swift:7, 150-159`、`MCPFacade+Search.swift:19-53`；来源前缀 `pdf: / ann: / md: / ex: / ctx: / mem: / conv:` 在 `SearchSources.swift:44-125`、`SearchIndex.swift:444-445`、`KnowledgeGraph.swift:49, 52`；链接种类 `wiki / url` 的来回换算在 `SearchSources.swift:85`、`:189`、`KnowledgeGraph.swift:63` | `enum SearchChunkKind: String`、`enum SearchSourceKind`（带 `prefix`）、`SearchIndex.Edge.kind` 直接用 `KnowledgeLinks.Occurrence.Kind`。存库仍是字符串，Swift 里不再手拼 |
| B12 | **工作区深链 `DeepLink` 手拼 5 处**：`MCPFacade.link`（`MCPFacade.swift:376-388`）、`AgentPanelModel.swift:105-109`、`AgentMention+Workspace.swift:226-231`、`App/WorkspaceManager+WebQuery.swift:60-66`、`App/DeepLinkRouter.swift:196, 206` | `DeepLink(workspace:)` 构造器或 `WorkspaceManager.deepLink(doc:page:frac:note:markdown:exercise:)`，放在 App 层（同时解决 D10 里阅读区借用 `MCPFacade.link` 的问题） |
| B13 | **笔记 DTO 两份**：`MCPFacade.markdownDTO`（`MCPFacade.swift:52-69`）与 `markdownNotes` 里逐行拼的（:175-183），键名相同、各写一遍 | `markdownNotes` 调 `markdownDTO` 再加 `is_active_tab` |
| B14 | **笔记反向链接有两套算法**：`markdown_links` 走 `MCPNoteScan.links`（`MCPFacade+Markdown.swift:222-250`，每次把所有笔记文件读一遍、用 `NoteIndex.target` 解析）；`links` 走 `KnowledgeGraph`（`Search/KnowledgeGraph.swift:47-70`，读索引里的 `edge` 表、用 `KnowledgeLinks.resolve`）。同一个问题两种算法，结果可能不同（前者只认 `[[…]]`，后者还认 `unireader://` 链接和批注） | 让 `markdown_links` 建在 `KnowledgeGraph` 上（只保留它多出来的「断链列表」与行号输出）。把握：中（`MCP-PLAN.md §35` 写过两者的分工，合并前要确认断链的口径） |
| B15 | **时间格式三份**：`MCPJSON.iso`（`MCPModels.swift:28-36`）、`ISO.string`（`Store/LibraryModels.swift:295-300`，同一种格式）在 MCP 里分别用了 7 / 9 次；`ISO8601DateFormatter.agent`（`Agent/AgentChat.swift:920-927`）又是同样的配置，只用于 `:863` 解析；`AgentMemoryText.swift:44` 每次调用新建 formatter | 统一用 `ISO`（`MCPModels` 只依赖 Foundation 的约束不受影响：`LibraryModels.swift` 也只依赖 Foundation，spike 编译清单加一个文件即可） |
| B16 | **画板「一笔归哪一页」的规则两份**：`App/DocSession+BoardPages.swift:13-15` 与 `MCP/MCPFacade+Board.swift:67`（注释原话「同画布的归属规则」）；图片的归页规则 MCP 那边干脆没做（全部图片都交给出图，靠裁切） | `BoardLayout.pageIndex(of: InkStroke)` / `pageIndex(of: BoardImage)` 纯函数，两边都调 |
| B17 | **高亮四种画法两份**：`MCPPageMarks.draw`（`MCPPageMarks.swift:28-62`）与阅读区 `Reader/PageMarksLayer.swift:79-118`。MCP 那份注释说只求看得清、不求一致，所以参数刻意不同 | 抽一个 `HighlightPainter.draw(style:rects:color:scale:in:)`，差异做成参数。把握：中 |
| B18 | **MCP 地址拼三遍**：`MCPServer.endpointURLs`（`MCPServer.swift:252-260`）、`Settings/MCPSettingsView.swift:34`、`Agent/AgentChat.swift:801`；App 版本号读两遍：`MCPServer.appVersion`（:153-155）与 `AgentConnection.swift:69` | `MCPServer.loopbackEndpoint`；版本号一个 `AppInfo.version` |
| B19 | **「激活 App + 窗口提到最前」5 处**：`MCPFacade.swift:516-519`、`:722-725`、`:305-306`、`MCPTools+Web.swift:467-468`、`MCPFacade+Board.swift:76-79` | 放进 `AppDelegate.show*` 的 `activate` 参数里统一做（`showDocument` 等已经收了 `activate`，却没用它做这件事） |
| B20 | **SHA-256 十六进制串**：`Search/SearchSources.swift:236-240` 有现成的 `SHA256Hex.of`，但同目录外 `MCPFacade.swift:72`、`MCPTools+Markdown.swift:486` 及全工程另 8 处各写一遍 `map { String(format: "%02x", $0) }` | 把 `SHA256Hex` 挪到 `Sources/Support/`，加 `of(_ data: Data)`，各处改用 |
| B21 | **「这一页算有文字」的 8 字门槛三份**：`App/PageText.swift:49-51`（字面量 8）、`MCPDocReader.nativeMinChars = 8`（`MCPDocReader.swift:32`，注释说与前者同一条）、`SearchSources.pdfChunks` 的 `< 8`（`SearchSources.swift:146`） | 一个常量，三处引用 |
| B22 | **习题页范围「12–13」的写法**：`AgentMention+Workspace.swift:169`、`:177`、`AgentPanelModel.swift:143` 各拼一遍（顺带都是手写 `+ 1`，见 D12） | `Exercise.pageLabel`（App 层）一处 |
| B23 | **习题「哪一组」的 schema 声明两份**：`get_state` 里内联的 `exercises` 对象（`MCPTools+Workspace.swift:26-30`）与 `exerciseTabProperties` 里的（`MCPTools+Exercises.swift:58-90`）。前者漏了 `group`，就是 G2 的来源 | `scopeDTO` 旁边放一份 `scopeDTOSchema`，两处都引用 |

另：`VectorMath.quantize`（`Search/Embedding.swift:81-83`）与 `SearchIndex.semantic` 里查询向量的量化（`SearchIndex.swift:302`）是同一个公式，应改成 `VectorMath.quantizeInt8(_:)` 一处（小事，没单列编号）。

---

## C. 过大的文件与函数

### 超过 800 行的文件

| 文件 | 行数 | 按职责拆 |
|---|---|---|
| `Sources/MCP/MCPFacade.swift` | 1074 | ① 目标解析（`manager` / `controller` / `markdownTarget` / `resolveTarget` / `writeTarget` / `targetTab`，并入 B2 的统一解析）→ `MCPFacade+Targets.swift`；② DTO 与深链（`workspaceDTO` / `documentDTO` / `markdownDTO` / `tabDTO` / `link`）→ `MCPFacade+DTO.swift`；③ Markdown 读写（:75-311）并进已有的 `MCPFacade+Markdown.swift`；④ 批注列表与写入（:731-1019）并进已有的 `MCPFacade+Annotations.swift`；⑤ 窗口与导航（state / workspaces / openWorkspace / openDocument / currentView / goto）→ `MCPFacade+Navigation.swift`；⑥ 导入 / 建工作区 / OCR（:1021-1063）→ `MCPFacade+Import.swift`。拆完主文件只剩单例与小工具 |
| `Sources/Agent/AgentChat.swift` | 927 | ① `AgentReaderContext` 与三段提示词常量（:7-128）→ `AgentReaderContext.swift`，只依赖 Foundation，可直接测（现在 `spike/agent-sent-context-test.swift:4` 是照着手抄一份格式来测的）；② 四个小类型（:131-168）→ `AgentChatTypes.swift`；③ `AgentImageFile`（:881-918）→ 自己一个文件（和 `AgentPaste` 放一起）；④ 主类再按「会话 / 发送与排队 / 上下文保存 / 权限 / 更新应用」分成扩展 |
| `Sources/MCP/MCPTools+Exercises.swift` | 892 | ① 共用 schema（:1-110）→ `MCPTools+ExerciseSchema.swift`；② :112-218 的入参读取器改成 B4 里通用的 `MCPArgs` 读取器后删掉；③ 工具按用途分三份：导入（import）、改删清（update / delete / clear）、作答批改与查看（attempts / grade / render_exercise_answer / open / render_exercise）；④ 导入里按目录分章的业务逻辑挪出 MCP，见 D9 |
| `Sources/AI/AIPanelModel.swift` | 840 | 模块已停用。先和用户确认去留；保留的话：删掉内置形态残留（A8，约 90 行）后按现有 MARK 拆：页面池（宿主 × 平台，:345-469）、会话绑定（:507-605）、发送与站点模式（:606-782）、选区成笔记（:783-840）、平台表与总开关留在主文件 |

`Sources/Search/SearchIndex.swift`（676 行）没超线，但装了五件事：实例表与建表、增量对账、向量计算、给服务器导出向量、查询。建议顺手按这五块拆成扩展，`VectorExport` 那段与 `Sync/SyncVecWire` 的依赖也随之隔开（见 F2）。

### 超过 80 行的函数（工具工厂函数的长度大半是 schema 声明，拆法是「schema 提成常量 + 处理函数里只剩读参数 / 调 facade / 拼文字」）

| 位置 | 行数 | 拆法 |
|---|---|---|
| `MCPTools+Exercises.swift:221-414` `importExercisesTool` | 194 | schema → 常量；每道题的解析 → `ExerciseInput(mcp: [String: Any], path:)`；按目录补章节（:378-396）→ App 层（D9）；结果文字 → 单独函数 |
| `MCPTools+Search.swift:9-170` `searchTool` | 162 | schema → 常量；选模式与合并两路（:99-128）→ `SearchQuery.run(...)` 放 Search 模块；结果文字（:144-163）→ 函数 |
| `MCPFacade+Annotations.swift:36-160` `updateAnnotations` | 125 | 每种批注的改法拆成 `apply(_ u:, to: TextNote/Highlight/Bookmark/ImageNote) -> Result`（纯函数，可测）；写回分「开着 / 没开」两个函数 |
| `MCPFacade.swift:734-838` `annotations` | 105 | 每一类一个小函数（notes / highlights / bookmarks / imageNotes / aiThreads / scratchPads / ink），各自返回 `(dto, lines)` |
| `MCPMarkdownText.swift:178-281` `apply` | 104 | 替换与插入两种编辑各一个函数；已有 spike 覆盖，拆了不改行为 |
| `MCPFacade+Exercises.swift:443-541` `updateExercises` | 99 | 合并规则整段挪到 App 层 `ExercisePatch.apply(to:)`（D9），这里只剩认 id、调它、存库 |
| `Search/SearchSources.swift:40-136` `all(for:kinds:)` | 97 | 每类来源一个函数（`pdfSources` / `noteSources` / `exerciseSource` / `memorySource` / `conversationSources` / `contextSource`），`all` 只负责按 `kinds` 拼起来 |
| `MCPTools+Document.swift:365-461` `readPages` | 97 | 每页选 OCR 还是原生文字（:419-437）→ `MCPPageTextChooser` 纯函数（规则见 G7）；结果文字 → 函数 |
| `Agent/AgentTranscript.swift:163-256` `apply` | 94 | 按 `SessionUpdate` 的 case 拆私有函数；`agentMessageChunk` 与 `agentThoughtChunk` 的「接在同类上一条后面」合成一个 |
| `MCPStats.swift:220-310` `object` 与 `:320-405` `text` | 91 / 86 | 每个统计分区一个函数，`object` / `text` 各自按分区调用 |
| `MCPTools+Links.swift:6-92` `linksTool` | 87 | schema → 常量；文字输出 → 函数 |
| `MCPProtocol.swift:152-235` `dispatch` | 84 | `resources/*` 三个分支提成 `dispatchResources`；其余可不动 |
| `MCPTools+Notes.swift:235-317` `updateAnnotations` | 83 | 每条修改的解析 → `AnnotationUpdate(mcp:index:)`（用 B4 的读取器） |
| `MCPFacade.swift:599-681` `currentView` | 83 | 随 B1 一起改：从 `DocTabModel.content` 生成 |
| `MCPTools+Document.swift:164-244` `getDocument` | 81 | 目录的选择（custom / pdf / auto）→ 纯函数；文字输出 → 函数 |

---

## D. 补丁式写法

| # | 位置 | 现在的做法 | 应有的机制 | 把握 |
|---|---|---|---|---|
| D1 | 「跟随 Agent」：`MCPTools+Document.swift:72`、`MCPTools+Reader.swift:101`、`MCPTools+Markdown.swift:223, 522`、`MCPTools+Exercises.swift:752`、`MCPTools+Board.swift:101` | 每个导航工具自己判断 `ctx.fromInAppAgent && !AgentFollow.enabled`，回话形状还各不一样（有的 `structured: [:]`、有的不给结构化）；`open_workspace`、`open_web_page`、`open_schedule` 根本没判断 | `MCPCatalog.call` 对 `.navigate` 级工具统一拦（与写入开关同一处），只有「导航之外还有副作用」的工具（`open_document` 带 `path` 时的导入、`create_markdown` 的 `open`）通过工具上的一个标记自行处理 | 高 |
| D2 | `MCPTools+Schedule.swift:240` | `open_schedule` 定成 `.write`：写入开关关着就打不开日程，写完还会跑一遍公式检查；它不改任何数据 | 改成 `.navigate`（`MCP-PLAN.md §1`：「打开 / 翻页这类动作不写数据，归导航」）。`SCHEDULE-PLAN.md:151` 也写的 `.write`，改之前要和用户确认当初是否有意 | 中 |
| D3 | 整数参数：schema 里写了 `min` / `max`，处理函数里再手写 `min(max(...))` 20 处（`grep -rn 'min(max(\|max(1, try args\|min(100, max' Sources/MCP`），两边可能不一致：`MCPTools+Markdown.swift:551` 只有下限、`read_pages` 的 `max_chars`（`MCPTools+Document.swift:373, 395`）完全不夹 | 参数声明一次同时产出 schema 片段和读取规则（如 `MCPParam.int("limit", default: 20, range: 1...100, "…")`），或者由 `MCPCatalog.call` 按 schema 的 `minimum` / `maximum` 统一校验（与现在只查 `required` 的 `checkRequired` 同一处） | 高 |
| D4 | `MCPTools+Web.swift:457-474` | `open_web_page` 带页面路径时：先写一个静态的 `WebDocView.rememberPath`（给还没开的标签），再广播 `.webDocNavigate`（`MCPTools+Web.swift:3-6`，给已开的标签认领）——两条路传同一个参数，而且是项目规矩里要避免的「广播认领」 | `AppDelegate.showWebDoc(_:in:path:)` 收这个参数，与 `showDocument` 处理页码一样交给标签本身；通知与静态记录都删掉 | 高 |
| D5 | `MCPTools+Search.swift:84-88, 95-97, 123-127` | 笔记目录筛选：给了笔记源就在 SQL 里按 `源 id:目录/` 前缀筛；没给源就先多取 5 倍结果、再在 Swift 里按 `relPath` 筛 | `SearchIndex.Filter` 直接支持「只给目录」（把 `relPath` 单独存一列，或 SQL 里按 `:目录/` 匹配），去掉「多取 5 倍」的估算 | 中 |
| D6 | `MCPFacade+Exercises.swift:530-537` | 文章按「文档 id，或 `"\u{1}" + 分组名`」拼成一个字符串当键，再靠 `hasPrefix("\u{1}")` 拆回来 | `enum PassageOwner: Hashable { case document(String), group(String) }` | 高 |
| D7 | `MCPTools+Reader.swift:176-180` | `list_annotations` 的 `pages` 按假的总页数 `100_000` 解析，写错的页码（超出本书页数）静默接受 | 先解析出文档（`annotations` 里本来就拿得到页数），再按真实页数解析；或者 facade 收原始字符串 | 中 |
| D8 | `MCPFacade.swift:749-836`、`MCPFacade+Links.swift:41-44` 与 `MCPFacade.swift:956-968`、`MCPFacade+Annotations.swift:38-45` | 读批注有两种策略：列表 / 关联「开着读标签数组，没开读库」；删改「先 `flushPersist()` 再一律读库」 | 一个 `annotationSnapshot(_ t: WriteTarget)`：开着的先结清再读库，所有读写用同一份快照（`MCP-PLAN.md §9.3` 只规定了写，读也该统一） | 中 |
| D9 | `MCPFacade+Exercises.swift:443-541`（改题的合并规则：换题型丢选项 / 答案、改答案重置来源、去框连带后几页、改分组解除关联）；`MCPTools+Exercises.swift:378-396`（导入时按 PDF 目录补章节）；`MCPFacade+Board.swift:46-71`（画板分页与归页） | 业务规则写在 MCP 层里。`STRUCTURE.md` 写的是 `MCPFacade`「只拼 DTO」、`WorkspaceManager+Exercise`「唯一写路径」；`spike/exercise-test.swift:683` 只能在注释里照着 `MCPFacade.updateExercises` 手动模拟同样的处理 | `ExercisePatch.apply(to: Exercise) -> Result<…>`、`ExerciseImport.assignChapters(_:toc:existing:mode:)` 放进 `App/Exercise.swift`（只依赖 Foundation，`exercise-test.swift` 直接测）；画板的归页用 B16 的 `BoardLayout` 函数 | 高 |
| D10 | 方向反了的依赖：`Reader/ReaderView+Actions.swift:458`、`Window/Markdown/NoteLinkCompleter.swift:194, 213, 276, 285` 借 `MCPFacade.shared.link`；`Search/LocalEmbedding.swift:121, 167`、`App/WorkspaceRegistry.swift:161`、`Settings/MCPSettingsView.swift:172, 283, 289` 借 `MCPFacade.warmUpSearchIndexes` / `rebuildSearchIndexes` / `searchIndexStatus`（定义在 `MCPFacade+Search.swift:61-99`）；`Search/SearchSources.swift:145, 151` 用 `MCPDocReader`；`App/TextSearch.swift` 用 `MCPQuoteLocator`；`App/ExerciseScratch.swift` 用 `ExerciseInkRender` | `MCPFacade` 本该是 MCP 进 App 的单向入口，现在 App / Search 反过来依赖 MCP，Search 与 MCP 互相依赖。深链 → B12 放 App 层；索引预热 / 重建 / 状态 → Search 模块（如 `SearchService`）；`MCPDocReader` 改名挪到 App 层（如 `DocTextReader`，它本来就是通用的离主线程读 PDF / OCR）；`MCPQuoteLocator`、`ExerciseInkRender` 挪到 App 层 | 高 |
| D11 | `Sources/AI/PageSnip.swift`、`PageSnipRender.swift` | 共用的截图切片 / 拼图放在停用模块里，Agent（`AgentChat.swift:902`）、阅读区、出图引擎、习题都依赖它 | 挪到 `Sources/App/`（或 `Reader/`），`Sources/AI/` 只剩网页 AI 自己的东西，以后去留不牵连别处 | 高 |
| D12 | 手写 0 起 → 1 起：`MCPDocReader.swift:228, 231, 239, 245, 249`（报错文字）、`Agent/AgentChat.swift:102`（发给 Agent 的页码）、`AgentMention+Workspace.swift:169, 177`、`AgentPanelModel.swift:143` | `AGENTS.md` 的规矩是「页码对外 1 起、对内 0 起，换算只在 `PageNo`」 | 一律走 `PageNo.external`；习题页范围走 B22 的一处 | 中 |
| D13 | `MCPTools+Notes.swift:192, 252, 271` | 删批注的上限常量 `maxDeleteIds` 被拿去当改批注的上限 | 改名 `maxBatchIds`（或各自一个常量） | 低 |

另一个设计层面的观察（把握：低，原设计是有意的）：每个工具先拼出 `[String: Any]`，再在拼文字时把同一个字典按键名 `as?` 读回来（`MCPTools.swift:151-188` 的 `describeTab` / `describeDocument` / `describeTOC`，各工具的 `lines`）。键名写错只会静默变成空串。若要更稳，可给 DTO 定小结构体，`json` 与文字都从结构体生成；`MCPModels.swift:6-8` 写明了当初不做 Codable 的理由，改之前要权衡。

---

## E. 注释与文档对不上

| # | 位置 | 问题 |
|---|---|---|
| E1 | `Sources/MCP/MCPCatalog.swift:33` | 「2026-10-03 起只有 `delete_annotations`」——现在 `.delete` 级有 8 个工具（clear_exercise_records / delete_annotations / delete_exercises / delete_markdown / delete_memory / delete_reviews / delete_schedule / delete_web_page） |
| E2 | `Sources/MCP/MCPDocReader.swift:152` | 「与 `DocSession.searchOCR` 同法」——`DocSession` 里已没有这个函数，现在是 `App/TextSearch.swift:113` 的私有 `searchOCR` |
| E3 | `Sources/Search/SearchText.swift:4` | 写「`spike/search-text-test.swift` 直接编它」，实际文件是 `spike/search-test.swift` |
| E4 | `Sources/Search/SemanticSearchSettings.swift:3-4`，`docs/SEARCH-PLAN.md:117` | 说「`spike/search-test.swift` 直接编它」，但 spike 的编译清单（`spike/search-test.swift:3-5`）里没有这个文件；它依赖 `LocalEmbeddingModel`（MLX）与 `Keychain`，也编不进去 |
| E5 | `Sources/Search/SearchIndex.swift:9`（「索引什么」）、`:85`（`Source.key` 列表）、`:123`（`Chunk.kind` 列表）；`Sources/MCP/MCPTools+Search.swift:3`；`Sources/MCP/MCPServer.swift:178-179`（instructions 里 search 能找什么） | 都没写 2026-11-13 加的 Agent 记忆（`mem:all` / `memory`）与对话记录（`conv:<id>` / `conversation`） |
| E6 | `docs/SEARCH-PLAN.md` §6（第 207-210 行） | `kinds` 只列 5 种、结果字段没有 `memory_id` / `conversation_id` / `turn`；代码 `MCPTools+Search.swift:7` 是 7 种 |
| E7 | `Sources/Search/SearchSources.swift:140` 与 `SearchIndex.swift:8` 都说 PDF 文字「与 `read_pages` 同一套」 | 规则其实不同：`read_pages`（`MCPTools+Document.swift:422-424`）有 OCR 字就用 OCR；建索引（`SearchSources.swift:146-153`）OCR 少于 8 字就换成 PDF 自带文字。`SEARCH-PLAN.md:41` 写的是后者，两处注释该改成如实描述，或者把规则统一（见 G7） |
| E8 | `Sources/Agent/AgentConnection.swift:5-6` | 「同目录下的几个对话（浮窗那一份 + 各阅读窗口内置面板各一份）」——浮窗与内置面板 2026-09-19 已删，只有 Inspector 的 Agent 页（按工作区记） |
| E9 | `Sources/Agent/AgentChat.swift:178` | 「宿主决定来源：内置面板 = 它所在的阅读窗口；浮窗 = 最近的 key 阅读窗口」——同上，已没有这两种宿主 |
| E10 | `Sources/Agent/AgentChat.swift:859` | 「内置面板的 SwiftUI 菜单与浮窗工具栏的 NSMenu 共用」——SwiftUI 菜单与浮窗都已不存在 |
| E11 | `Sources/AI/AIPanelModel.swift:17` | 「见 `ContentView.applyAIThreadUpsert`」——`ContentView` 已删，现在是 `App/DocTabModel.swift:1290` |
| E12 | `Sources/AI/AIPanelModel.swift:28, 81, 101, 370-386`；`Sources/AI/AIWebView.swift:12, 23, 27, 76, 141-153` | 还在讲 SwiftUI 的 `Window` scene、`openWindow`、`body`、`@State`、「SwiftUI 那边只是个稳定容器」；宿主现在是 AppKit 的 `ConsultPanelNSView`。历史原因（为什么不用 SwiftUI `WebView`）可以留一句，其余改成现状 |
| E13 | `docs/MCP-PLAN.md` §5.1（第 231-243 行） | 文件表是首版方案：`MCPModels.swift` 写「DTO（Codable）」，实际刻意不用 Codable（`MCPModels.swift:6-8`）；`get_state` 写在 `MCPTools+Reader`、`list_annotations` 写在 `MCPTools+Notes`，实际相反；没有 `MCPHTTP` / `MCPFacade+*` / `MCPTools+*` 后来的十几个文件。现状摘要说 §1–§14 是「方案与契约，留在本文件」，这一节应改成现状或明确标为历史 |
| E14 | `docs/MCP-PLAN.md:20` | 「delete 先进回收站」——`delete_markdown` 进的是系统废纸篓（`MCPServer.swift:171-172` 自己也这么说），不是 App 的「最近删除」 |
| E15 | `docs/ACP-AGENT-PLAN.md:16`（现状摘要） | 列了 `AgentMarkdownBlocksView`（按段显示正文，§19）——按段显示 2026-12-02 已随旧引擎去掉，`Window/AI/AgentMarkdownBlocksView.swift` 里现在只有 `AgentSelectableTextView`（文件名也该改） |
| E16 | `docs/ACP-AGENT-PLAN.md:22` | 「「跟随 Agent」关着时 `goto` / `open_document` 不动阅读区」——代码里还有 `open_markdown` / `open_board` / `open_exercises` / `create_markdown(open)` 也受它管，`open_workspace` / `open_web_page` / `open_schedule` 不受（见 D1）。改完 D1 后按新规则重写 |
| E17 | `Sources/MCP/MCPTools.swift:28-115` | 注释与函数名按「批 N」组织（`registerBatch1…8`，`registerBatch5/7/8` 在别的文件），看名字不知道里面是什么；顺序也是 6、4、1、2、3。改成按用途命名（`registerReading` / `registerMarkdown` / `registerExercises` …） |

`MCP-PLAN.md` 现状摘要里的工具清单与代码核对过：76 个工具一一对得上（`grep -rhoE 'name: "[a-z_]+"' Sources/MCP/MCPTools*.swift` 76 个名字，与摘要里出现的工具名逐个比对，两边都没有多出来的）。

---

## F. 可测的纯逻辑还没有测试

现有覆盖：`PageNo` / `MCPArgs` / 调度 / 会话表（`mcp-protocol-test.swift`）、`MCPMarkdownText`、`MCPQuoteLocator`、`MCPStats`、`SearchText` + `SearchIndex`（`search-test.swift`）、`AgentTranscript` / `AgentUsage` / `AgentCommand` / `AgentPaste` / `AgentMention` / `AgentContextText` / `AgentMemoryText` / `AgentToolText` / `AgentSentContext`、`PageSnip`、`AIThread`。

先说两个**spike 本身已经过期**的（依据：编译清单与源码对不上，需要在 Mac 上实跑确认）：

| # | 位置 | 问题 |
|---|---|---|
| F1 | `spike/mcp-server-test.swift:2, 13-15` | 编译清单不含 `MCPTools*` 与 `Agent/`，只在测试里假造了 `enum MCPTools { static let mathWriting = "" }`；而 `MCPServer.instructions`（`MCPServer.swift:197, 212-214`）现在还用 `MCPTools.graphWriting`、`MCPTools.animWriting`、`AgentMemoryText.instructions`（后者 2026-11-13 `aedf077` 加入），spike 最后一次改是 2026-10-20，按清单编不过。根治：把 `instructions` 拼装挪出 `MCPServer`（D10 / B8 的 `MCPGuidance`），`MCPServer` 只接收一个字符串 |
| F2 | `spike/search-test.swift:3-5` | 清单是 `SearchText` + `SearchIndex` + `Embedding` + `SQLite`，但 `SearchIndex.swift:358, 383` 自 2026-11-16（`87971a4`）起用 `SyncWire.VecEntry`，清单里没有 `Sources/Sync/SyncWire.swift` / `SyncVecWire.swift`；spike 最后一次改在这之前（`ffb1e14`）。说明这套 spike 至少半个月没整套跑过（同 CLEANUP-NOTES 四.2 的情况） |

缺测试的纯逻辑（建议进将来的测试 target；括号里是一条用例该断言什么）：

| # | 位置 | 该断言什么 |
|---|---|---|
| F3 | B3 的 id 前缀解析（12 处，统一后一个函数） | 完整 id 命中；8 位前缀唯一命中；7 位拒绝；两条同前缀报「多条」；大小写、首尾空白不影响；整批里一个找不到就整批报错且列出全部 |
| F4 | B4 的 `MCPArgs` 新读取器 + 现有 `rectArg` / `parseHex`（`MCPTools+Notes.swift:8-16, 320-325`） | 字符串数组里混了数字报 -32602 且带路径（`exercises[2].tags`）；`[x,y,w,h]` 超出 0…1、宽高为 0 被拒；`#RRGGBB` / `RRGGBB` / 色板名不分大小写都认；`"0.5"` 当小数 |
| F5 | `MCPCatalog.strings(in:)`（`MCPCatalog.swift:209-216`）与 `afterWrite` 只对 `.write` 生效 | 嵌套对象 / 数组里的字符串都收集、顺序稳定；`.delete` / `.navigate` 不触发检查 |
| F6 | `MCPResources.read` 的 URI 路由（`MCPResources.swift:53-100`） | 五种 URI 各自转成哪个工具与参数；`unireader://doc//page/1`、页码非数字、多余段落都报「找不到资源」。先把「URI → (工具名, 参数)」拆成纯函数 |
| F7 | `MCPDocReader.joinRuns` / `flatten`（`MCPDocReader.swift:213-215, 323-350`；B7 合并后的 `OCRLines.group`） | 上下错开不到半行高算同一行；行内按 x；中文相邻不加空格、中西文之间加空格；空 run 跳过 |
| F8 | D9 挪出去后的 `ExercisePatch.apply` 与 `ExerciseImport.assignChapters` | 单选↔多选保留答案、选择↔填空丢掉选项与答案；改答案而没给来源时来源清空；`region: []` 去框并连带去掉后几页的框；PDF 题给分组 = 解除关联、章节接在分组名后；`chapters: "none"` 的书不补章节 |
| F9 | `MCPFacade.AnnotationUpdate` 的「每种批注能改哪些字段」（`MCPFacade+Annotations.swift:61-122`，拆成纯函数后） | 高亮不能清颜色；书签只能改标题且不能空；无原文的笔记不能把正文改空；同一 id 出现两次报错 |
| F10 | `KnowledgeGraph` 的筛选（`KnowledgeGraph.swift:73-96`）与 edge → Link 转换（:54-67） | `backlinks` 不含自己链自己；`toPage` 含「链到这一页上某条批注」的；批注 id 大小写不敏感；`fromKind` 不是 markdown 的一律当批注 |
| F11 | `SearchSources.annotationChunks` / `exerciseChunks`（`SearchSources.swift:177-233`，用临时 `LibraryStore` 即可测） | 文字笔记的块含原文与正文；空说明的图片笔记不进；同一篇文章只随第一道题进一次；不关联 PDF 的题标题用分组名 |
| F12 | `SearchIndex.dedupe` / `fuse` 的同组规则（B10 合并后的 `groupKey`）、`Filter` 的 SQL 拼装（`SearchIndex.swift:620-636`） | 习题按 owner 去重、PDF 按页、笔记按行；`owners` 同时匹配习题的 `doc:<id>`；`notePrefix` 不影响非笔记块 |
| F13 | `OpenAIEmbedding.embed` 的应答解析（`Embedding.swift:53-64`，拆出解析函数后） | 按 `index` 归位（乱序返回）；缺一条报错；向量归一化 |
| F14 | `AgentReaderContext.promptText`（拆成独立文件后，`AgentChat.swift:61-115`）与 `AgentConfig.preset(command:arguments:)`（`AgentConfig.swift:32-36`） | 每种标签生成的那一行带对 `session_id` / `window_id` / 页码 1 起；空命令认作 Kimi；参数多余空白不影响认预设 |

---

## G. 顺手看到的正确性隐患

| # | 位置 | 问题 |
|---|---|---|
| G1 | `MCPTools+Workspace.swift:22`、`MCPTools+Reader.swift:19`（schema）对 `MCPFacade.swift:345-354`、`:639-653`（实际输出） | **输出 schema 漏了内容种类**：`get_state` 的 `content_type` 枚举没有 `web` / `image`，tab 对象也没声明 `web_id` / `note_ref`；`get_current_view` 的枚举连 `board` 也没有，同样没有 `web_id` / `note_ref`。所有对象都是 `additionalProperties: false`，用户开着网页或图片标签时，按 schema 严格校验的客户端（`ACP-AGENT-PLAN.md` 现状摘要点名的 Kimi）会把整次调用判失败。`get_state` 是 Agent 的第一问。网页标签是 2026-11-19（`4f3e879`）加的，schema 一直没跟上；`spike/mcp-schema-audit.py` 只在 App 运行时、且恰好开着这类标签才查得出来 |
| G2 | `MCPTools+Workspace.swift:26-30` 对 `MCPFacade+Exercises.swift:309-313` | `get_state` 里习题标签的 `exercises` 对象没声明 `group`，而不关联 PDF 的那一组（§33）会输出 `group` → 同 G1，严格校验时整次失败（根因 B23） |
| G3 | `MCPFacade.swift:654-657` | `get_current_view` 遇到画板标签报 `content_type: "empty"`，与 `get_state` 的 `board` 不一致（B1） |
| G4 | `Agent/AgentPanelModel.swift:99-131` + `AgentChat.swift:107-110` | 画板、网页、图片标签时，发给 Agent 的上下文写「No document is open in the reader right now」，Agent 会误以为用户什么都没开（B1） |
| G5 | `MCPTools+Notes.swift:41`、`MCPTools+Reader.swift:104` | `frac` 用 `as? NSNumber` 读：字符串 `"0.5"` 静默当 0；JSON 的 `true` 会被当成 1.0（`MCPArgs.int` 专门挡了布尔，小数这里没挡） |
| G6 | `MCPTools+Search.swift:108` + `SearchIndex.swift:587-602` | `mode == "semantic"` 时用 `limit: 0` 调关键词搜索想「不要关键词结果」，但 `dedupe` 先加入再判 `>= limit`，实际仍返回 1 条；而且候选查询照跑（最多 4000 行）。应在语义模式下直接跳过关键词这一路 |
| G7 | `MCPTools+Document.swift:422-424` 对 `SearchSources.swift:146-153` | 同一页「用 OCR 还是 PDF 文字」两套规则（E7）：OCR 只识别出几个字（如页眉）时，`read_pages` 给 OCR 的几个字、搜索索引里却是 PDF 自带文字。Agent 按搜索命中去 `read_pages` 会读到对不上的内容 |
| G8 | `MCPTools+Web.swift:457-473` | `open_web_page` 无条件激活 App 并把窗口提到最前（没有 `activate` 参数，也不管「跟随 Agent」），与其它打开类工具不一致（D1） |
| G9 | `MCPFacade+Board.swift:52-58`（无限画板）与 `:67-69`（分页画板） | 分页画板只按页筛笔迹，图片不筛，全部交给出图后靠裁切；图片很多时每页都要画全部图片。按 B16 的归页规则也筛图片 |
| G10 | `Window/AuxWindows.swift:374, :439` → `AIPanelModel.setMode(.inline)`（`AIPanelModel.swift:124-135`） | 网页 AI 浮窗菜单里「Show Inside the Window」仍在，选了以后切到已不存在的内置形态：浮窗只画占位（`ConsultPanelNSView.swift:157`），没有任何地方显示网页，工具栏按钮也只切换一个看不见的状态；形态还写进 UserDefaults（`aiPanelMode`）跨启动保留。模块现在停用（`available = false`）所以碰不到，恢复前必须先处理（A8） |
| G11 | `MCPFacade+Links.swift:37` | `links`（只读工具）用 `writeTarget(...)` 解析目标——行为没错，但名字误导，将来给 `writeTarget` 加写入前检查时会连带影响只读工具。随 B2 统一后改名 |
| G12 | `MCPTools+Exercises.swift:154-161` | `optionsArg` 对 `key` / `text` 用 `as? String`，传了数字会静默变成 nil，和同文件 `stringField` 的严格报错不一致（B4 统一后自然消失） |

---

## 最值得先做的 5 件

1. `MCPTools+Workspace.swift:22` / `MCPTools+Reader.swift:19`：`get_state`、`get_current_view` 的输出 schema 漏了 `web` / `image`（后者还漏 `board`）和 `web_id` / `note_ref` / `group`，严格校验的客户端在用户开着网页、图片、分组习题标签时整次失败（G1、G2）；根治靠 B1 + B23。
2. `MCPFacade.swift:313` / `:599`、`AgentPanelModel.swift:99`：「标签在显示什么」三份实现已经分叉，收成 `DocTabModel.content` 一个枚举，MCP 两个 DTO、Agent 上下文、schema 枚举都从它生成（B1、G3、G4）。
3. `MCPModels.swift:107` 起：入参读取与 id 前缀解析各自散落（44 处直接读 `args.raw`、12 处前缀解析），补全 `MCPArgs` 与 `MCPIDLookup` 两个纯工具，同时得到一批可测的单元（B3、B4、F3、F4）。
4. `MCPFacade+Exercises.swift:443`、`MCPTools+Exercises.swift:378`：改题合并规则与导入补章节是业务逻辑，挪进 `App/Exercise.swift` 成纯函数，让 `exercise-test.swift` 直接测，不再在注释里手动模拟（D9、F8）。
5. `MCPFacade+Search.swift:61`、`MCPFacade.swift:376`、`Search/SearchSources.swift:145`：App / Search 反向依赖 MCP（深链、索引预热、`MCPDocReader`、`MCPQuoteLocator`、`ExerciseInkRender`），连同 `Sources/AI/PageSnip*` 一起挪到各自该在的层（D10、D11、B12）；顺带修好两个按清单已编不过的 spike（F1、F2）。
