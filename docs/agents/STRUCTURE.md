# 结构要点 — 各模块完整说明

从 `AGENTS.md`「结构要点」拆出的全文（2026-09-26 拆分）。主文件只留一行一模块的速览，动哪个模块前先读这里对应条目 + 该模块的方案文档。

- `Packages/UniReaderKit/` — 纯逻辑模块（`CLEANUP-PLAN.md` 第 1 阶段；单元测试 `swift test --package-path Packages/UniReaderKit`）：`UniStore`（工作区库；`note.kind` / `board_item.kind` 的数只在 `NoteKind` / `BoardItemKind` 定义，跨端契约，各模型的 `noteKind` 指向它）、`UniSync`（同步线格式 + 客户端算法）、
  `UniSyncClient`（App 这一侧连服务器）、`UniCore`（App 的纯逻辑，按主题分目录：`Ink/` 笔迹模型 / 编辑 / 撤销（页内那条栈管笔迹、批注、图片笔记、高亮）/ 剪贴板编解码 / 按页窗口，
  `Notes/` 批注 / 高亮 / 图片笔记 / 画板 / 草稿纸 / 回收站条目 / 自建目录 / 回顾点 / 目录项，`Exercise/`（含题组 `ExerciseDeck`、题型叫法 `ExerciseKind.title`）、`Schedule/`（含日期文字 `ScheduleFormat`）、`WebDoc/`（网页课件桥接脚本），
  `Markdown/` 链接 / 笔记树 / 知识关联 / 侧栏排序，`Agent/` 上下文 / 记忆 / 发出去的上下文 / `@` 提及的文字规则，`MCP/` 协议层 / 工具目录 / 统计，
  `Search/` 全工作区搜索索引与 ⌘P 匹配 `QuickOpenMatch`，`LAN/` 局域网 UDP 重排 `UDPReorder`，`OCR/` 文本块 `TextRun` / 行内字符级选择 / 水印过滤 / 分行与引文定位 `OCRLines`（读 PDF 与 OCR 缓存的 `DocReader` 要 PDFKit，在 App），`Reader/` 框选截图几何 `PageSnip` / 正在写的那一笔的外框 `LiveInkBox` / 跳转历史 `JumpHistory` / 窗口前进后退 `NavHistory` / 滚动锚点与跟随 / 笔势状态 / 搜索命中，`Support/` `L()` 本地化 / 深链 / 对账快照 `PersistedList` / `CoalescingRunner` / 光标区域过滤 `CursorRect` / 离线副本的人话报告 `MirrorReport` 与建 / 合并的进度、错误文字 `MirrorText`——Store 层只交出步骤枚举与结构化错误）。
  下文写成 `UniCore/<目录>/<文件>` 的都在这里；其中要 AppKit / PDFKit 的几行留在 App：`InkColor+AppKit`、`InkClipboard+Pasteboard`（读写系统剪贴板）、`TOCEntry+PDF`（从 PDF 读目录）。
- `Sources/App/` — App 级单例：`AppModel`/`DocSession`（多窗口共享 WS/LANServer；两者都是 `@MainActor`，`LANServer` 服务队列上取图的那一半在 `PadRenderService`，自带锁、主线程只往里注入）、`WorkspaceManager`（工作区 = `.unrd` 包：UTI 声明在 `Sources/Info.plist`，旧无扩展名工作区首启原地改名迁移、工作区改名联动改包名；双击/拖 Dock 由 `AppDelegate.openFile` → 通知路由到 key 窗口）、`UpdaterService`（Sparkle 2 自动更新薄封装，2026-09-18 加，菜单「检查更新…」与设置 ›「通用」的「更新」区块共用；详见 `docs/agents/BUILD-DETAILS.md`「发布到 GitHub」）、`PageRenderEngine`/`PageLayout`/`PageBitmap`（v2 渲染管线）、`InkEdit`（笔迹纯函数：局部擦除切段/平移/缩放/尺子吸附/自由框选多边形命中，测试 `Packages/UniReaderKit/Tests/UniCoreTests/InkEditTests.swift`）、`InkUndo`+`DocSession+InkUndo`（编辑撤销栈：**增量**记账、瞬态不落库、页内与草稿纸各一条；连续擦除并成一步，抬笔封口）、`InkPaste`（粘贴的摆放数学，纯函数：Mac 本机 ⌘V 与平板 `clip paste` 共用一份）、`InkClipboard`（笔迹剪贴板，系统 `NSPasteboard` 自有类型，条目编码复用落库 payload；两者测试 `Packages/UniReaderKit/Tests/UniCoreTests/InkUndoTests.swift`）、`InkWindow`（笔迹**按页窗口**装载/淘汰的纯函数：`session.strokes` 只是已装载页的集合，整篇操作问库，见 `INK-PAGING-PLAN.md §9`；测试 `Packages/UniReaderKit/Tests/UniCoreTests/InkWindowTests.swift`）。笔迹点 `InkPoint = SIMD3<Float>`，「存 Float、算 Double」
- 回收站与备份（`BACKUP-PLAN.md`）：`Store/TrashStore.swift`（`ATTACH` + 按列通用复制，`LibraryStore` 的 DAO
  约定在这里开第二条窄口子，同 `MirrorStore`）+ `UniCore/Notes/TrashModel.swift`（纯 Foundation：manifest / 目录扫描 /
  到期判定）+ `App/WorkspaceManager+Trash.swift`（执行层；归档那两个入口是 `Trash` 上的**静态函数**——
  图层面板手上只有 `DocSession`，而 `LibraryStore` 自己知道 `workspaceFolder`）+ `App/BackupRetention.swift`
  （纯函数：保留策略 + 文件命名）+ `App/BackupService.swift`（调度与还原）+ `Window/Sheets/{TrashSheet,BackupsSheet}.swift`。
  🔴 **归档 → 删除，顺序不许反**（先删再存 = 中途失败就没了）；🔴 图片本体的 30 天清理要**跳过回收站还引用着的**
  （`WorkspaceManager.purgeImages` 读 `trashHeldImages`），否则保留期 90 天 / 永不时图片先一步被清、恢复只剩空框。
  测试 `Packages/UniReaderKit/Tests/UniCoreTests/TrashTests.swift`（62 项）、`BackupRetentionTests`（`Packages/UniReaderKit` 模块测试）
- `Sources/Server/` — LAN WS 服务、二维码配对、UDP RT 上行（`UDPTransport` + 纯逻辑 `UniCore/LAN/UDPReorder`，契约 `PROTOCOL.md §6`）；
  `NetInfo`/`NetWatch` = 本机全部 IPv4 + 网络变化自动重扫（平板二维码与 MCP 的地址 / `Origin` 放行表共用，`MCP-PLAN.md §23`）
- `Sources/Sync/` + `Sources/ServerSync/` — 连接服务器（`SERVER-MODE-PLAN.md`，服务器在 `server/`）。`Sources/Sync/`（线格式 `SyncWire` /
  行工具 `SyncRows` / 客户端算法 `SyncClient`）**App 与服务器共用**（服务器经符号链接编它），只许 Foundation + Store 层；
  `Sources/Sync/SyncNotes.swift`（笔记文件同步的共用部分：路径规则 / 扫描 / 冲突副本命名 / 线格式 JSON，`PROTOCOL.md §9.5`）。
  `Sources/ServerSync/` 只给 App：`ServerNoteSync`（笔记文件的客户端算法：`Notes/` 双向 + 引用目录镜像发布 / 订阅，基线 `UniReader/note-sync.json`；纯 IO，spike 直接编）、`ServerClient`（HTTP，续传；连服务器一律不走系统代理）、`ServerAccounts`（服务器列表 + Keychain 令牌）、`ServerSyncIO`（纯 IO，
  spike `server-client-test.sh` 直接编）、`ServerDiscovery`（局域网发现，`NWBrowser`，契约见方案 §3.7）、`ServerSyncCoordinator`（`@MainActor` 调度：打开前同步 / 开着时只推不拉 / 关掉后同步）、`ServerExport`（「下载为本地工作区」的纯 IO：临时目录里做完整再挪过去，spike 直接编）、`ServerOfflinePrefs`（书库每本书「保持离线 / 只在服务器上」的本设备偏好，UserDefaults，不同步）（方案 §13.15）。
  🔴 有 `meta.srv_url` = 服务器工作区；开着时**不往开着的文档里写**服务器的改动（S4 才做），基线在主线程逐行写、不开事务；
  打开前先取消关掉后那一轮（临时连接与新窗口同时写违反「同一路径同一实例」）。界面：设置 ›「服务器」（`Settings/ServerSettingsView`）、
  `Window/Sheets/ServerSheets`、工作区菜单三项、阅读区占位页「从服务器下载」、启动页 `Window/WorkspacesWindowController`（本机 + 各服务器的工作区；
  「打开 / 新建工作区」面板在同文件 `WorkspacePanels`，阅读窗口与启动页共用）
- `Sources/MCP/` — MCP 服务（给外部 Agent 用，`MCP-PLAN.md`）：`MCPModels`/`MCPHTTP`/`MCPCatalog`/`MCPProtocol` 四个**只依赖 Foundation** 的纯逻辑文件（`MCPProtocolTests` 直接编它们）+ `MCPServer`（`NWListener`，与 `LANServer` **不共用端口和队列**）+ `MCPFacade`（🔴 **唯一**碰 App 活状态的地方，`@MainActor`，只拼 DTO）+ `MCPDocReader`（私有 `PDFDocument`，`session.pdf` 不出主线程）+ `MCPTools*`（工具目录）+ `MCPResources`（资源 = 调同名工具）。页码对外 1 起、对内 0 起，**换算只在 `PageNo`**。🔴 写入按「文档开没开」分两条路（开着只改 `DocSession` 数组，见 `MCPFacade.writeTarget`）。设置页在 `Settings/MCPSettingsView.swift`
- `Sources/Agent/` — Agent 面板（`ACP-AGENT-PLAN.md`）：`AgentConnection`（一个工作目录一个 `kimi acp` 子进程，swift-acp 的 `Client`）+ `AgentChat`（一段对话，**不落库**；例外是用户点「保存上下文」时 Agent 写的交接摘要，存进 v23 `agent_context`；v25 起 Agent 记下的记忆 `agent_memory` 与每轮对话记录 `agent_turn` 也进工作区库——纯逻辑 `UniCore/Agent/AgentMemoryText`、执行层 `App/WorkspaceManager+AgentMemory`、MCP `MCPTools+Memory`、管理窗 `Window/Sheets/AgentMemoriesSheet`，`ACP-AGENT-PLAN.md §21–22`，见下）+ `AgentTranscript`（纯函数：`session/update` 拼条目、回放时剔上下文块）+ `AgentPanelModel`（总开关 / 进程池 / 对话表，每扇阅读窗口一段对话）。界面 `Window/AI/AgentChatNSView`，**只住在 Inspector 的「Agent」页**（2026-09-19 用户定；浮在阅读区右侧的内置面板与独立窗口已删）。对话记录（增量重排、分段建视图、钉住条目、贴底摘顶）在 `Window/AI/AgentTranscriptView`，权限请求卡片在 `Window/AI/AgentPermissionCardsView`（2026-12-05 从面板里拆出，界面测试测真视图）。回复与思考的正文（以及习题的题干 / 选项 / 解析 / 笔记 / 作答、日程说明）走 `Window/AI/AgentMarkdownView`：2026-12-02 起是引擎包的只读视图 `MarkdownStaticView`（一条一个引擎；2026-11-12 ~ 12-02 的「按段显示」随旧引擎去掉）——🔴 **流式碎片只就地换文字、不重建视图**（引擎按块缓存），且按 80ms 并成一次；滚出视口的条目滚动停下 1 秒后释放排版缓存（`AgentTranscriptView.schedulePurge`）；工具输出是 `Window/AI/AgentToolOutputView`（浅底块、行号一栏、长的先显示开头；Kimi 拼的重复 JSON 由 `Agent/AgentToolText` 去掉，`ACP-AGENT-PLAN.md §20`）。2026-10-05 起用户自己的话也走引擎（`Window/AI/AgentUserMessageView`，气泡按原文估宽收窄），`==高亮==` 与代码块着色由引擎包做（只着写了且认得的语言，不猜）；正文右键在表格 / 代码块上多一项「复制表格 / 复制代码」、都有「复制全文（Markdown）」（`AgentMarkdownView.customize`，接在引擎包建好的菜单后面），见 `ACP-AGENT-PLAN.md §7.1`、§19。与咨询 AI（`Sources/AI/`）**各管各的**，别混。MCP 这边只多了一个请求头 `x-unireader-agent`（「跟随 Agent」开关，`AgentFollow`）。输入框 `@` 选文件（`AgentMention` 纯逻辑 + `Window/AI/AgentMentionPopup` 浮窗，`ACP-AGENT-PLAN.md §8`）：🔴 只附 `resource_link`（名字 + 位置），**不带文件内容**。侧栏右键「在 Agent 中引用」走同一套（`AgentMention+Workspace` 造各种条目的引用，`ACP-AGENT-PLAN.md §11`）。对话记录条目里的小件行用 `Window/AI/AgentRowView`（🔴 按 frame 摆、不进约束引擎，条目里别套 `NSStackView`），贴着底往下说时从顶上摘视图（`AgentTranscriptView.trimTop`），见 `PITFALLS.md`「Agent 面板」。输入框底行的上下文占用（`AgentUsage` 纯逻辑 + `AgentUsageView`，Agent 推 `usage_update` 才显示、🔴 不自己估）、斜杠命令（`AgentCommand`：🔴 `/…` 只发那一块文字，不带上下文块）、⌘V 粘图片（`AgentPaste` 认剪贴板），见 `ACP-AGENT-PLAN.md §9`；这三样纯逻辑在 `UniCore/Agent/`，模块测试 `AgentUsageTests`；计划（Kimi 的待办）条目是 `Window/AI/AgentPlanView`（按 frame 摆、就地更新，🔴 别回到 `box.contentView = stack`）。**Agent 上下文**（2026-11-02，`ACP-AGENT-PLAN.md §12`）：纯逻辑 `UniCore/Agent/AgentContextText`（写法要求 / 按 `# 标题` 切 / 带过去的那一块，`AgentContextTests`）+ `AgentChat.saveContext` / `handoffs` + 执行层 `App/WorkspaceManager+AgentContext`（删先归档）+ 管理窗 `Window/Sheets/AgentContextsSheet` + MCP `MCPTools+AgentContext`（批 5）；输入框上方「带上的上下文」那块复用 `AgentQueueView`（`editable: false`）
- `unireader://` 链接（`URL-SCHEME-PLAN.md`）：`UniCore/Support/DeepLink`（纯 Foundation 的解析 / 生成，`DeepLinkTests`）+ `App/DeepLinkRouter`（找工作区 → 开窗 → 开文档 → 跳位置 → `DocSession.revealNoteID` 展开气泡）；入口 `AppDelegate.application(_:open:)` 按 scheme 分流、冷启动缓冲 `pendingDeepLinkURL`。🔴 **「让某篇显示出来」只有 `AppDelegate.showDocument` 一份**（MCP `open_document` 与链接共用），别在任何一边另写找标签 / 挑窗口的规则
- ~~`web/`~~ — 平板网页采集页，2026-10-30 删除（用户定：App 不带网页，网页由独立服务器提供）。线格式的 JS 编解码器挪到 `spike/wire.js`，只给 node 测试用。
- `Sources/Reader/` — 阅读区（AppKit）：`ReaderView`（主类：输入量、状态、实化页、图层池）+ 扩展 `Render`（出图调度 / 贴片 / 夜间）、`Zoom`（⌘滚轮 / 捏合 / 缩放动画 / 换基准）、`Follow`（滚动回报 + 平板跟随，`ScrollFollower` 由 `NSView.displayLink` 驱动）、`Canvas`（画板页边）、`Marks`（坐标换算 + 标记层刷新）、`Overlay`（图钉 / 气泡 / 橡皮圈 / 提示条）、`Input`（鼠标按指针工具分派 + 键盘 + 拖放）、`TextSelect`、`Lasso`、`Actions`（批注 / 高亮 / 图片笔记 / 书签 / 草稿纸入口）、`Menus`（右键菜单与高亮气泡）、`Snip`（⌥ 拖截图：松手弹一个菜单选「问 Agent / 问网页 AI / 复制图片 / 存为图片笔记」，2026-09-24 并成一个；⌥⇧ 拖仍直接存图片笔记）；`ReaderScrollView`（居中 clip view + ⌘滚轮 + 翻转文档视图）、`ReaderLayers` / `PageMarksLayer`（每页图层树，全部无隐式动画）、`InkRenderCG`（四种笔型的 CoreGraphics 画法）、`ReaderSupportTypes`（选择 / 框选 / 批注草稿 / 菜单命令通知等纯数据）。子目录：`Pane/`（阅读窗格 `ReaderPaneController`：阅读区 + 查找条 + 笔架 + 草稿纸 + 浮层的装配与摆位；自建底部标签栏 2026-11-28 删除，标签 = 系统窗口标签）、`Ref/`（参考窗页流）、`Rack/`（笔架 + 图层面板）、`Scratch/`（草稿纸 / 画板：已落的笔迹走 `ScratchInkTiles` 分块位图——平移只挪块、不重画，
新增当场补画进块、删改只重画压到的块，后台出图；🔴 别再让笔迹层每帧 `setNeedsDisplay`，那是 2026-10-07 画板滚动卡顿的根因，
离屏对照 `Tests/UniReaderTests/ScratchTilesTests.swift`）。本机指针工具 = `AppModel.pointerTool`（textSelect/ink/lasso/snip，设备级全局，笔架切换）
- `Sources/Window/` — 窗口壳与其余界面：`ReaderWindowController`（三段分栏 + `NSToolbar`）、`Sidebar/`、`Inspector/`（含「Agent」页；🔴 **真分栏、不叠在阅读区上**——`contentItem.automaticallyAdjustsSafeAreaInsets` 保持默认 `false`，工具栏必须带 `.inspectorTrackingSeparator`，详见 `APPKIT-REWRITE-PLAN.md §9.2`）、`AI/`（Agent 对话视图 + 网页 AI 面板；网页 AI 2026-09-19 起停用，`AIPanelModel.available = false`，代码留着）、`Floating/`（浮在阅读区上的卡片：参考窗覆盖层、跳转历史、搜索结果 `SearchResultsCard`；所有浮层共用的系统玻璃外壳 `GlassShell`，决策 9）、`QuickOpen/`（⌘P 快速打开面板，条目在 `App/QuickOpenItem`，`QUICK-OPEN-PLAN.md`）、侧栏拖拽排序在 `Sidebar/` 里（纯逻辑 `UniCore/Markdown/SidebarOrder`、顺序存取 `App/WorkspaceManager+Order`，`SIDEBAR-DRAG-PLAN.md`）、`Panels/`（工具栏弹出面板、选文档弹窗）、`Sheets/`（批注 / 图片笔记编辑、看大图、类型管理、离线镜像两张面板）、`Schedule/`（日程标签：`ScheduleTabView` 顶条 + 月历 `ScheduleMonthView`（整个自己画、可拖）+ 事项列表 `ScheduleDayList` + 详情 `ScheduleItemEditor`，`SCHEDULE-PLAN.md §4`；纯逻辑 `UniCore/Schedule/ScheduleText`，执行层 `App/WorkspaceManager+Schedule`，MCP `MCPTools+Schedule`（批 8），Inspector「今天」页在 `InspectorViewController` 里）；设置窗壳 `SettingsWindowController` / `SettingsTabController` 在 `AuxWindows.swift`
- `Sources/Settings/` — 设置窗六页的 SwiftUI 表单（`SettingsView` 含快捷键页、`MCPSettingsView`），允许 SwiftUI 的两处之一
- `Sources/Markdown/` — Markdown 引擎包（自家 markdown-engine-native，Swift 模块 `MarkdownEngineNative`，2026-12-02 起；
  怎么引用见 `BUILD-DETAILS.md`「markdown-engine-native」）在 UniReader 这边的接法。视图都是包里的（纯 AppKit）：
  编辑 `MarkdownEditorView`（整页笔记 `MarkdownDocView`、批注编辑框 `MarkdownEditorHost`），只读 `MarkdownStaticView`
  （气泡 `BubbleMarkdown`、Agent / 习题 / 日程 `AgentMarkdownView`）。这里的文件：
  `MarkdownLook.swift` = 外观（系统颜色、气泡纸白钉死、批注小尺度标题与列表缩进）、菜单文字走 App 的本地化、
  焦点判断 `markdownEditorHasFocus()` / `markdownTextHasFocus()`（编辑区不是 `NSText`）；
  `MarkdownNoteEditor.swift` = 编辑框字号、打开弹窗把光标放进去；
  `WorkspaceWikiIndex.swift`（v15）= `[[…]]` 在不在 / 显示什么（`wikiInfo`，书页显示 `p.N`）、点了解析成 `LinkTarget` 直接交给打开它的地方（`NoteMarkdownLinks.openNoteLink`，规则在 `UniCore/Markdown/NoteLinkClick`；2026-12-06 清理方案 P0-10 删掉了拼串再拆的 `linkID`）、
  附件文件（`fileURL`）；同文件的 `NoteMarkdownLinks` = 图片找法（先笔记目录再附件）与点链接（`openNoteLink`）。
  🔴 **一个工作区一个**（`WorkspaceManager.wiki`，`refreshNotes()` 里换快照，换了发 `.workspaceWikiIndexChanged` 让开着的编辑区重问）——
  名字只在自己工作区里有意义，做成全局单例会把 A 工作区的 `[[极限]]` 连到 B 工作区同名那篇去；
  `FencedBlocks.swift` = ```grapher / ```anim 的自定义块（`NoteCustomBlocks`：报高度、编辑区盖可操作视图、只读处画静态图）+ `FencedBlockScan`；
  `LatexCheck.swift` = MCP 写入后检查公式（`MDEngine.mathError`）。表格右键菜单、代码着色、frontmatter 属性面板都在引擎包里。
- `Sources/Anim/` + `UniAnim` 模块 — 笔记里 ```anim 分步演示块（`ANIM-BLOCK-PLAN.md`；解析 / 套件 / 执行 / 布局在 `Packages/UniReaderKit/Sources/UniAnim/`，App 里只留画图的 `AnimPainter` 与编辑区视图 `AnimBlockView`）：`AnimText`（解析 + 写法全文 `AnimReference`）→ `AnimEngine`（逐步状态，纯函数）→ `AnimLayout`（物件 + 稳定 id）→ `AnimPainter`（按 id 插值绘制、`AnimSnapshot` 出图）；`AnimBlockView` 是编辑区里的实时视图。前三个只依赖 Foundation / CoreText（在 `UniAnim`），模块测试 `AnimTests` + 跨端向量 `AnimVectorsTests`，出图目检 `SampleSheetsTests.testAnimExamples`（界面测试）。编辑区的接入（引擎包的自定义块 `NoteCustomBlocks` / `AnimBlockProvider`）在 `Sources/Markdown/FencedBlocks.swift`，与 grapher 块共用
- Markdown 笔记（`MARKDOWN-NOTES-PLAN.md`）：纯逻辑在 `Sources/App/` —— `NoteTree`（`NoteRoot` 两种源 /
  `NoteRef` = 源+相对路径 = **笔记的身份** / `NoteFolder` 多级树 / `NoteIndex` 按名字解析）+
  `MarkdownLink`（**只扫描不改写**：保护区、`[[…]]` 目标名、图片引用、frontmatter 别名）+
  `MarkdownImport`（路径与文件工具 + 整目录复制）。执行层 `WorkspaceManager+Markdown`
  （源管理 / 扫描与库对账 / 读写 / 导入）。测试 `Packages/UniReaderKit/Tests/UniCoreTests/MarkdownLinkTests.swift`（66 项）
- **标签 = 系统窗口标签**（`NATIVE-TABS-PLAN.md`，2026-11-28；§10 整体收口 2026-11-29）：一个标签 = 一扇 `ReaderWindowController`（同工作区同一个 `tabbingIdentifier`），
  `TabsModel.tab` 只有一个 `DocTabModel`；所有打开路径走 `TabsModel.place`（组里已开着 → `focusWindow`；当前空着 → 就地装；否则 `spawn` 在本组新开一扇）。
  🔴 **一个工作区的全部标签 = `workspace.readers`（`Window/WorkspaceWindows`）**：同组顺序 `peers`、眼下在用的 `front` / 要显示东西时挑的 `preferred`、
  返回历史、工作区一级变化的分发都在这里，别再写 `readerWindows.filter { $0.workspace === ws }` 或「key 的 → 第一扇」；不分工作区时用 `AppDelegate.frontmostReader`。
  开在别的窗口后调用方用 `AppDelegate.controller(owning:)` 拿装着它的那扇。
  🔴 **切标签只有一条路**：`Window/ReaderTabGroups` 观察系统标签组的 `selectedWindow` → `ReaderWindowController.tabWillShow(after:)`
  （后台标签懒建界面 → 各部件补上攒下的 → 照上一个标签摆侧栏 / Inspector / Agent 滚动位置）；「是不是前台标签」一律 `NSWindow.isSelectedTab`。
  打开集按标签组顺序存（`TabsModel.persist`）；冷启动只建上次停的那个，其余 `lazyChrome` 只建壳。Agent 对话按工作区记（`AgentPanelModel.chats(in:)`）。
  🔴 **菜单走响应者链**（`MainMenu.send`，`target = nil`）：窗口里的命令写成 `ReaderWindowController` 上的 `@objc` 动作 + `validateMenuItem`，别再发通知让各窗口认领。
- Markdown 笔记的界面：标签页里开一篇 = `DocTabModel.noteRef`（🔴 **与 `docID` 互斥**，开笔记前先
  `select(nil)`——所有按 PDF 记账的地方看到的就是一个空标签，一行都不用改）；混合标签组由
  `TabsModel` 另存 PDF / Markdown 的类型与身份，跨启动恢复时仍保持原顺序和活动标签；
  窗格里的 `MarkdownDocView`（`Sources/Window/Markdown/`）装引擎包的 `MarkdownEditorView`，**自动保存三条**：
  停手 0.8 秒 / 视图离开窗口 / App 退出。存正文**刻意不调 `refreshNotes()`**（打字时每 0.8 秒重扫一遍目录
  + 侧栏整棵树重建，代价完全不对等）。侧栏在 `SidebarNode` 的 `md` / `noteFolder` / `noteSection` 三个 case，
  选中键 `rowID`（`"md:"+NoteRef.key`，与 PDF 的 `docID` 区分开）
- 习题（`EXERCISE-PLAN.md`，schema v20 / v21 / v22）：纯逻辑 `UniCore/Exercise/Exercise`（payload 编解码 / 导入校验与规整 / 去重键 / 判题 /
  标签范围 `ExerciseScope`，只依赖 Foundation）+ 执行层 `App/WorkspaceManager+Exercise`（**唯一**写路径：MCP 与练习界面都走它，
  写完 `exerciseRevision` 加一通知开着的习题标签；习题不进 `DocSession`，所以没有「文档开没开」两条路）。
  标签：`DocTabModel.exerciseScope`（第四种，与 `docID` / `noteRef` / `boardID` 互斥，选中键 `"ex:"+scope.key`）；
  窗格 `ReaderPaneController.exView` 托管 `Window/Exercise/ExerciseTabView`（练习 `ExercisePracticeView` / 列表
  `ExerciseListView`，练到哪了在 `ExerciseDeck.shared` 里，切标签拆掉重建不丢；`ExerciseDeck` 在 `UniCore/Exercise/`，对工作区只认 `ExerciseWorkspace` 协议，
  模块测试 `ExerciseDeckTests` 用假工作区，改题目本身的几个转发在 App 的 `ExerciseDeck+Workspace`）；「原题」现渲 `App/ExerciseOriginal`（自己一份
  `PDFDocument` + 串行队列，传 `pageAlign`；跨页的题几段拼一张，段落规则 `Exercise.originalSlices`，`EXERCISE-PLAN.md §26`）。
  Agent / 链接带用户到某一道题：`AppDelegate.showExercises` + `ExerciseDeck.present`（§27），MCP `open_exercises` / `render_exercise`，`ex=` 链接。MCP `MCPTools+Exercises` / `MCPFacade+Exercises`（批 4）。
  🔴 错题本规则（用户定）：答错进（库里与作答同一个事务），**只能手动移出**，答对不动它；答案变了重判作答，判错照样进。
  章节 `exercise.chapter`（目录路径，`ExerciseChapter.path` 按页查 PDF 自带目录、不用书签；侧栏章节树 `ExerciseChapterTree`
  按最早页码排）、书上的作答（`exercise_attempt.source = mark`，每题至多一条）、标签顶上的「只看没做过」`ExerciseFilter`
  （只剩这一个开关，错题本那一支没有；「哪一组题」都在侧栏选，错题本、收藏都按书 → 章展开，`EXERCISE-PLAN.md §9.5`）。
  **填空 / 主观题**（v21，`EXERCISE-PLAN.md §11`）：作答内容 `ExerciseResponse`（`answer` 列 + `ink` 列）、手写 `ExerciseInk`（逻辑坐标，
  宽恒 600）、谁判的 `ExerciseJudge`（`exercise_attempt.judged_by`，后判的为准）；填空程序判只判对、不判错（`Exercise.autoJudge`）。
  练习页里选项那块换成 `Window/Exercise/ExerciseFreeAnswerView`（只有输入框；原来的手写小画板 `ExerciseInkPad` 2026-11-14 已拿掉，手写演算改走每题草稿纸 `ExerciseScratchPane`，`EXERCISE-PLAN.md §29`；出图 `ExerciseInkRender`
  给 MCP 和「让 Agent 批改」共用）（2026-12-01 核对更正），没交的输入存 `ExerciseDeck.drafts`；「让 Agent 批改」走 `AgentPanelModel.prepare`
  （输入框放一句话 + 隐藏上下文 `AgentChat.contextNotes`）。MCP 多 `list_exercise_attempts` / `render_exercise_answer` /
  `grade_exercise_attempts`。离屏测试 `Tests/UniReaderTests/ExerciseFreeAnswerTests.swift`（48 项）。🔴 重判只动 `judged_by = ''` 的作答。
  `render_page include_marks` 在 `MCP/MCPPageMarks`。测试 `Packages/UniReaderKit/Tests/UniCoreTests/ExerciseTests.swift`（280 项）。
  **题目笔记 + 重做上次做错的**（v22，`EXERCISE-PLAN.md §12`）：`exercise.note`（用户状态，`upsertExercise` 不碰，只经
  `setExerciseNote` 写）；练习页判完后解析下面一块 `Window/Exercise/ExerciseNoteView`（边写边存，换题 / 切标签先存）；
  顶栏开关 `ExerciseFilter.lastWrong`（= 4，挑题规则 `Exercise.lastResultWrong`，开 = `ExerciseDeck.startLastWrongRound`
  重挑一轮、以前的作答不显示）。离屏测试 `Tests/UniReaderTests/ExerciseNoteTests.swift`（26 项）。
  侧栏「习题」一段的行与顺序只在 `ExerciseGroupNode.build` 一份（平板抽屉 `exGroups` 也用它）。
  **平板同步**（模式2，`EXERCISE-PLAN.md §10.4`，`PROTOCOL.md §4.9`）：`App/AppModel+Exercise`——平板开一组题 = 用 Mac 上
  同一份 `ExerciseDeck`（`exOpen` 记在 `AppModel.padExercise`），`ExerciseDeck.changed`（带 `origin` mac / pad、`change` index / content）
  推给平板；平板改的由开着同一组的 `ExerciseTabView` 据它重画。`DocSession.exerciseScopeKey` 让 `boards.kind = 3`；
  原题图 `/exercise.png` 走 `ExerciseOriginal.jpeg`（同一条渲染队列）。离线镜像：两张表进 `MirrorFp.specs`，
  `MirrorApply.livingExercises` 挡孤儿作答
- OCR 引擎与后端：设置 › 阅读 三选一，取值归 `App/OCRBackend`（`"off"` / `"paddle"` / `"local"`，键 `PaddleOCR.engineKey`）——**新增引擎只改这里加一个 case + Picker 加一行**，各处问 `OCRBackend.current`，别再比 `"paddle"` 字面量。两个后端的接口是同一套 PP-OCRv6 异步 job，提交/轮询/解析都在 `App/PaddleOCR`（`Config` 装全部差异：endpoint、key、缓存标识、`optionalPayload`、单请求超时、轮询间隔与总预算、结果地址跟不跟服务端回的绝对 URL、连不上的提示语）；本机服务的参数在 `App/LocalOCR`（免 key、地址可改、`/healthz` 健康检查、仓库 `github.com/xVanTuring/ocr-services` 在设置页与 OCR 面板都挂成可点链接）。🔴 **缓存标识按引擎分开**（`paddle-ppocrv6-w` / `local-ppocrv6-w`）：两边结果不一样（含单字框），混用同一个 provider 会让缓存里的结果来源不明、还会互相覆盖；换引擎 = 旧缓存读不着、按需重跑（旧行留在表里）。`"off"` 按云端标识读，库里已有结果仍可用。测试 `spike/ocr-local-test.swift`（28 项：离线 + 假服务 `spike/ocr-stub-server.py` 验异步语义 + 真服务验字段契约），界面测试 `OCRParseTests`（原 `spike/ocr-parse-test.swift`） 守 JSONL 解析。
- ⌘F 全文搜索（`App/TextSearch`，界面测试 `TextSearchTests`（原 `spike/text-search-test.swift`）；浮窗 `Window/Floating/SearchResultsCard`，离屏测试 `Tests/UniReaderTests/SearchResultsCardTests.swift`）：OCR 开着时搜**库里整本书**的 OCR 页（`allOCRPayloads` 读一次，按同一套 `OCRWatermark.mask` 滤水印，内存里的 `ocrRuns` 只补刚识别完的页）+ PDF 自带文字层，已有 OCR 命中的页不报原生命中（同 MCP `search_text`）。全部在 `TextSearch.queue` 上跑，语料（独立 `PDFDocument` + 解好的 OCR 与索引）挂在 `DocSession.searchCorpus`，搜索框清空 / 换文档就丢。🔴 别回到「只搜 `ocrRuns`」——它只装着最近翻过的页（2026-10-19 用户报「搜索没有全文去搜」的根因）。
- OCR 文本层：消费方（选择/复制/⌘A/分组/调试上色）一律走 `DocSession.ocrVisibleRuns(page:)`——它已滤掉扫描件的平铺水印块（`OCRWatermark`，几何 + 跨页重复判定，不认具体文字）；`ocrRuns` 是真源，只给落库与建指纹用，**别直接消费**（`ocrGroups` 的下标是按可见行算的，混用即错位）。
- 扫描页对齐（`SCAN-ALIGN-PLAN.md`）：纯逻辑 `App/ScanAlign`（变换 / 参数表 / 测量 / 定中心，界面测试 `ScanAlignTests`（原 spike）；真 PDF 出对比图用 `scan-align-real.swift`）+ `App/ScanAlignRunner`（多份 `PDFDocument` 并行测全书）。🔴 **「页面」在开着对齐时就是对齐后的那张**：`PageBitmap.displaySize/render/renderTile` 的 `align` 参数**刻意不给默认值**，新增出图口必须传 `session.pageAlign(i)`（漏一处就是那一处的页图和笔迹对不上）；页图缓存键 / 阅读区 `.id` / 平板 `layout.v` 一律用 `DocSession.displayKey`，别用 `contentHash`；与 PDF 原生页坐标互转（选字 / 搜索 / 目录）走 `PageGeometry` 带 `align` 的重载。开关切换 = 清这份内容的 OCR + 整篇重载（`DocTabModel.applyScanAlign`）
- 扫描页增强（2026-09-23 加，**只在出图时处理、不改 PDF**）：`App/ScanEnhance`（参数 + Core Image 滤镜链：降噪 → 估纸色 → 原图÷纸色 → 软色阶 → 轻锐化 / 去色，可选 2 倍超采样）+ `PageBitmap.renderEnhanced/renderTileEnhanced`（贴片外扩 `marginPt` 再裁回，防接缝）。开关**按内容哈希记在本机 UserDefaults**（「视图 › 增强扫描页」，不进库、不同步），参数在设置 ›「阅读」。缓存键在页号后插 `#e<参数签名>`（`PageRenderEngine.baseKey/tileKey` 的 `enhance`），**不动 `displayKey`**。🔴 本版**只作用于阅读区**（`ReaderView`）；参考窗 / 缩略图 / 草稿纸 / 平板 / MCP / OCR 仍是原图。参数一变屏幕上的旧图记进 `staleImages/staleTiles`，只替换不清空。🔴 **软色阶不能改回硬切**（`(x-lo)/(hi-lo)` 那种）：用户实测嫌颗粒感，根因就是字边灰度被切成非黑即白。样张 + 贴片一致性检查 `spike/scan-enhance-look.swift`；取舍与 AI 调研见 `SCAN-ENHANCE-PLAN.md`

各条对应的界面/滚动类「关键坑」全文在 `docs/agents/PITFALLS.md`。
- 工具栏「返回」/ ⌘[ ⌘]（2026-11-13）：**跨标签**的历史（2026-11-28 起一个标签 = 一扇窗口，历史挂在 `WorkspaceWindows.history`、同工作区的标签共用，
  切标签 = 窗口成 key 时 `WorkspaceWindows.cameToFront` 记「离开的那一处」，见 `NATIVE-TABS-PLAN.md §9.2 / §10.5`），`UniCore/Reader/NavHistory`（纯逻辑：后退 / 前进两个栈，模块测试 `NavHistoryTests`）+
  `App/TabsModel+Navigation`（`NavPlace` = 哪个标签里的什么内容 + PDF 的页内位置；切标签 / 在当前标签换内容 / PDF 里的跳转都记「离开的那一处」，
  同一轮里紧跟着切标签的跳页算同一步；回去时标签还开着就切过去，关了就按内容重新打开）。PDF「跳转历史」浮窗自己的前进后退仍只在这本书里。

- **补：其余模块**（2026-12-01 核对补充，上面没列到的目录 / 文件）：
  - `Sources/Search/` — 全工作区搜索（`SEARCH-PLAN.md`）：🔴 **打开索引一律走 `SearchService`**（`index(for:refreshInBackground:)` / `openIndex(for:)`，设置页的预热 / 重建 / 状态也在它上面；别再自己拼 `SearchSources.indexID` + `SearchIndex.shared`）；`SearchIndex`（索引库，放 `~/Library/Application Support/UniReader/SearchIndex/<workspace_id>.sqlite`，派生数据、不进 `library.sqlite`、不同步）、
    `SearchSources`（要进索引的清单）、`SearchText`（归一化 / 切段 / 打分，只依赖 Foundation，测试 `Packages/UniReaderKit/Tests/UniCoreTests/SearchTests.swift`；🔴 改切块要与安卓同步，`SEMANTIC-SYNC-PLAN.md`）、
    `Embedding` / `LocalEmbedding`（语义向量：本机 MLX 模型或 OpenAI 兼容接口）、`SemanticSearchSettings`、`KnowledgeGraph`（知识关联的读取，`KNOWLEDGE-LINKS-PLAN.md §4`；链接记在索引的 `edge` 表）。
    「查看索引内容」窗口在 `Window/SearchIndexWindow.swift`；块向量经服务器同步的 App 一侧在 `ServerSync/ServerVectorSync`、线格式 `Sync/SyncVecWire`。
  - `Sources/ServerSync/` 现有文件：`ServerAccounts` / `ServerClient` / `ServerDiscovery` / `ServerExport` / `ServerNoteSync` / `ServerOfflinePrefs` / `ServerSyncCoordinator` / `ServerSyncIO` / `ServerVectorSync` / `WorkspaceManager+ServerLive`。
  - 网页（静态 HTML 课件，`WEB-DOC-PLAN.md`）：文件层 `Store/WebAssets`（`Web/<sha256>`）、取文件 `App/WebDocFiles`、本机浏览器服务 `App/WebDocLocalServer`（只听 127.0.0.1）、
    桥接脚本 `UniCore/WebDoc/WebBridgeScript`、执行层 `App/WorkspaceManager+Web` / `+WebQuery`、界面 `Window/Web/`。
  - 自建目录与回顾点（`TOC-REVIEW-PLAN.md`）：`UniCore/Notes/CustomTOC`、`UniCore/Notes/TOCMerge`、`UniCore/Notes/ReviewMark`、`Window/TOCReviewActions`、`Window/Sheets/TOCReviewSheets`、`App/WorkspaceManager+TOCReview`。
  - 知识关联 `UniCore/Markdown/KnowledgeLinks`（只从正文链接认关系）；画板 `UniCore/Notes/BoardModel` + `AppModel+Board` + `WorkspaceManager+Board`；草稿纸 `UniCore/Notes/ScratchPadModel` + `AppModel+Scratch`；
    统计 `Store/StatsStore` + `UniCore/MCP/MCPStats`（MCP `workspace_stats`，`MCP-PLAN.md §38`）。
  - `Sources/Support/` — `Keychain`（本机密钥唯一下落）、`L`（本地化 helper，UI 文案一律走它）、`VolumeScope` 已挪进 `UniCore/Support/`（路径是否在某个卷上，卷弹出时撤离工作区用）；
    `App/MemoryDiag`（进程真实内存汇总）。`Sources/Models/`、`Sources/Views/` 目前是空目录。
    内容哈希（SHA-256）只有一份：`UniStore` 的 `ContentHash`；PDF 指纹的本机缓存 `FileHashCache`（原 `Sources/Services/FileHasher`，2026-12-05 并入）。
