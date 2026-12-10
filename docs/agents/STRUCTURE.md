# 结构要点 — 各模块完整说明

从 `AGENTS.md`「结构要点」拆出的全文（2026-09-26 拆分）。主文件只留一行一模块的速览，动哪个模块前先读这里对应条目 + 该模块的方案文档。

- `Packages/UniReaderKit/` — 纯逻辑模块（`CLEANUP-PLAN.md` 第 1 阶段；单元测试 `swift test --package-path Packages/UniReaderKit`）：`UniStore`（工作区库；`note.kind` / `board_item.kind` 的数只在 `NoteKind` / `BoardItemKind` 定义，跨端契约，各模型的 `noteKind` 指向它）、`UniSync`（同步线格式 + 客户端算法）、
  `UniSyncClient`（App 这一侧连服务器）、`UniCore`（App 的纯逻辑，按主题分目录：`Ink/` 笔迹模型 / 编辑 / 撤销（页内那条栈管笔迹、批注、图片笔记、高亮）/ 剪贴板编解码与粘贴摆放（`InkPaste`）/ 按页窗口 / 框选几何（`LassoGeometry`、`LassoRegion`）与选中项改数据（`InkSelection`）/ 擦除（`InkEdit.erase`）/ 图钉落点（`PinGeometry`）/ 线上笔迹解编（`InkWire`），
  `Notes/` 批注 / 高亮 / 图片笔记 / 画板 / 草稿纸 / 回收站条目 / 自建目录 / 回顾点 / 目录项，`Exercise/`（含题组 `ExerciseDeck`、题型叫法 `ExerciseKind.title`）、`Schedule/`（含日期文字 `ScheduleFormat`）、`WebDoc/`（网页课件桥接脚本），
  `Markdown/` 链接 / 笔记树 / 知识关联 / 侧栏排序，`Agent/` 上下文 / 记忆 / 发出去的上下文 / `@` 提及的文字规则，`MCP/` 协议层 / 工具目录 / 统计，
  `Search/` 全工作区搜索索引与 ⌘P 匹配 `QuickOpenMatch`，`LAN/` 局域网 UDP 重排 `UDPReorder`，`OCR/` 文本块 `TextRun` / 行内字符级选择 / 水印过滤 / 分行与引文定位 `OCRLines`（读 PDF 与 OCR 缓存的 `DocReader` 要 PDFKit，在 App），`Reader/` 框选截图几何 `PageSnip` / 正在写的那一笔的外框 `LiveInkBox` / 跳转历史 `JumpHistory` / 窗口前进后退 `NavHistory` / 滚动锚点与跟随 / 笔势状态 / 搜索命中，`Support/` `L()` 本地化 / 深链 / 对账快照 `PersistedList` / `CoalescingRunner` / 光标区域过滤 `CursorRect` / 离线副本的人话报告 `MirrorReport` 与建 / 合并的进度、错误文字 `MirrorText`——Store 层只交出步骤枚举与结构化错误）。
  下文写成 `UniCore/<目录>/<文件>` 的都在这里；其中要 AppKit / PDFKit 的几行留在 App：`InkColor+AppKit`、`InkClipboard+Pasteboard`（读写系统剪贴板）、`TOCEntry+PDF`（从 PDF 读目录）。
- `UniStore`（`Packages/UniReaderKit/Sources/UniStore/`，工作区库；App 与服务器共用，改它要三处都验，见 `AGENTS.md`）——2026-12-09 清理方案第 63 项后的样子：
  `SQLite`（一条连接一把锁，事务整段持锁；按位置读的 `Row`、按列名读的 `NamedRow`）+ `SQLiteHelpers`（占位符 / 分批 / 取列名 / 表在不在 / meta 读写）；
  `LibrarySchema`（建表语句与补列清单，与安卓 `Schema.kt` 逐字相同，`LibrarySchemaTests` 自动比对）；
  `LibraryStore`（打开 / 迁移 / meta / 整库操作）+ 按表拆的 `LibraryStore+Documents` / `+Notes` / `+InkLayers` / `+Boards` / `+Images` / `+WebDocs` / `+Exercises` / `+Agent` / `+Schedule` / `+MarkdownDocs` / `+ContentCaches`
  （各表的 `init(row:)` 在各自文件末尾）；`LibraryStore.connection` 给按连接工作的存储 / 同步层与测试用，App 界面层调有名字的方法；
  离线副本与同步的通用核心 `MirrorFp`（列规格，跨端契约）/ `MirrorDiff`（三方判定）/ `MirrorApply`（写入）/ `MirrorStore`（基线 `sync_base`）、离线副本专有的 `MirrorBuilder` / `MirrorSync`；
  「复制出一份工作区」共用的 `WorkspaceCopy`；回收站 `TrashStore`、表关系 `TableRelations`、统计 `StatsStore`、文件层 `ImageAssets` / `WebAssets`、笔迹点集 `InkPointsBlob` / `InkPayloadFast` / `InkCompaction`、备份保留 `BackupRetention`、换库文件 `LibraryFileSwap`。
- `UniSync` / `UniSyncClient`（`Packages/UniReaderKit/Sources/`）——连接服务器（`SERVER-MODE-PLAN.md`，服务器在 `server/`）：
  `UniSync` **App 与服务器共用**：线格式 `SyncWire` / `SyncVecWire`、行工具 `SyncRows`、客户端算法 `SyncClient`（分页拉取只有 `fetchPulled` 一份，补拉 = `fetchCatchUp` 拉 + `applyCatchUp` 应用）、
  删除保护 `SyncDeleteGuard`、笔记文件同步的共用部分 `SyncNotes`（`PROTOCOL.md §9.5`）、HTTP 的 JSON 结构 `ServerAPI`（客户端解、服务器编，同一份）。
  `UniSyncClient` 只给 App：`ServerClient`（HTTP，续传；不走系统代理）、`ServerSyncIO`（一轮同步的读写、上传 / 建缓存）、`ServerNoteSync`（`Notes/` 双向 + 引用目录镜像，基线 `UniReader/note-sync.json`）、
  `ServerExport`（「下载为本地工作区」）、`ServerVectorSync`（块向量）、`PushSchedule`（开着时什么时候推，纯值类型）。
  App 的 `Sources/ServerSync/`：`ServerSyncCoordinator`（`@MainActor` 调度，主文件放状态 / 冲突与删除确认 / 退出 / 错误，按职责拆出 `+ClosedRound` 打开前与关掉后那一轮、`+LiveSession` 开着时推与拉、
  `+PDFs`、`+Launcher` 启动页、`+Admin` 改名删除上传变回本地）、`WorkspaceManager+ServerLive`（把拉下来的行写进开着的文档）、`ServerAccounts`（服务器列表 + Keychain 令牌）、`ServerDiscovery`（局域网发现）、`ServerOfflinePrefs`（每本书「保持离线」的本设备偏好）。
  🔴 有 `meta.srv_url` = 服务器工作区；开着时也拉（S4），写进开着的文档；打开前先取消关掉后那一轮（临时连接与新窗口同时写违反「同一路径同一实例」）。
  界面：设置 ›「服务器」（`Settings/ServerSettingsView`）、`Window/Sheets/ServerSheets`、工作区菜单、阅读区占位页「从服务器下载」、启动页 `Window/WorkspacesWindowController`（「打开 / 新建工作区」面板在同文件 `WorkspacePanels`）。
- `Sources/App/` — App 级单例：`AppModel`/`DocSession`（多窗口共享 WS/LANServer；两者都是 `@MainActor`，`LANServer` 服务队列上取图的那一半在 `PadRenderService`，自带锁、主线程只往里注入）、`WorkspaceManager`（工作区 = `.unrd` 包：UTI 声明在 `Sources/Info.plist`，旧无扩展名工作区首启原地改名迁移、工作区改名联动改包名；双击/拖 Dock 由 `AppDelegate.openFile` → 通知路由到 key 窗口）、`UpdaterService`（Sparkle 2 自动更新薄封装，2026-09-18 加，菜单「检查更新…」与设置 ›「通用」的「更新」区块共用；详见 `docs/agents/BUILD-DETAILS.md`「发布到 GitHub」）、`PageRenderEngine`/`PageLayout`/`PageBitmap`（v2 渲染管线）、`InkEdit`（`UniCore`，笔迹纯函数：擦除两种模式 / 局部切段 / 平移 / 缩放 / 尺子吸附与落点 / 自由框选多边形命中，测试 `InkEditTests` / `InkSelectionTests`）、`DocSession+InkSelection`（框选选中项的移动 / 缩放 / 删除，**Mac 阅读区、草稿纸视图与平板页内、纸上四条路都调它**，算法在 `UniCore` 的 `InkSelection`，清理方案 T7）、`InkUndo`+`DocSession+InkUndo`（编辑撤销栈：**增量**记账、瞬态不落库、页内与草稿纸各一条；连续擦除并成一步，抬笔封口）、`InkPaste`（`UniCore`，粘贴的摆放数学：Mac 本机 ⌘V 与平板 `clip paste` 共用一份）、`InkClipboard`（笔迹剪贴板，系统 `NSPasteboard` 自有类型，条目编码复用落库 payload；两者测试 `Packages/UniReaderKit/Tests/UniCoreTests/InkUndoTests.swift`）、`InkWindow`（笔迹**按页窗口**装载/淘汰的纯函数：`session.strokes` 只是已装载页的集合，整篇操作问库，见 `INK-PAGING-PLAN.md §9`；测试 `Packages/UniReaderKit/Tests/UniCoreTests/InkWindowTests.swift`）。笔迹点 `InkPoint = SIMD3<Float>`，「存 Float、算 Double」
- 回收站与备份（`BACKUP-PLAN.md`）：`UniStore/TrashStore.swift`（`ATTACH` + 按列通用复制，按连接工作）+ `UniCore/Notes/TrashModel.swift`（纯 Foundation：manifest / 目录扫描 /
  到期判定）+ `App/WorkspaceManager+Trash.swift`（执行层；归档那两个入口是 `Trash` 上的**静态函数**——
  图层面板手上只有 `DocSession`，而 `LibraryStore` 自己知道 `workspaceFolder`）+ `App/BackupRetention.swift`
  （纯函数：保留策略 + 文件命名）+ `App/BackupService.swift`（调度与还原）+ `Window/Sheets/{TrashSheet,BackupsSheet}.swift`。
  🔴 **归档 → 删除，顺序不许反**（先删再存 = 中途失败就没了）；🔴 图片本体的 30 天清理要**跳过回收站还引用着的**
  （`WorkspaceManager.purgeImages` 读 `trashHeldImages`），否则保留期 90 天 / 永不时图片先一步被清、恢复只剩空框。
  测试 `Packages/UniReaderKit/Tests/UniCoreTests/TrashTests.swift`（62 项）、`BackupRetentionTests`（`Packages/UniReaderKit` 模块测试）
- `Sources/Server/` — LAN WS 服务、二维码配对、UDP RT 上行（`UDPTransport` + 纯逻辑 `UniCore/LAN/UDPReorder`，契约 `PROTOCOL.md §6`）；
  `NetInfo`/`NetWatch` = 本机全部 IPv4 + 网络变化自动重扫（平板二维码与 MCP 的地址 / `Origin` 放行表共用，`MCP-PLAN.md §23`）
  - `Sources/Search/` — 全工作区搜索（`SEARCH-PLAN.md`）：🔴 **打开索引一律走 `SearchService`**（`index(for:refreshInBackground:)` / `openIndex(for:)`，设置页的预热 / 重建 / 状态也在它上面；别再自己拼 `SearchSources.indexID` + `SearchIndex.shared`）；`SearchIndex`（索引库，放 `~/Library/Application Support/UniReader/SearchIndex/<workspace_id>.sqlite`，派生数据、不进 `library.sqlite`、不同步）、
    `SearchSources`（要进索引的清单）、`SearchText`（归一化 / 切段 / 打分，只依赖 Foundation，测试 `Packages/UniReaderKit/Tests/UniCoreTests/SearchTests.swift`；🔴 改切块要与安卓同步，`SEMANTIC-SYNC-PLAN.md`）、
    `Embedding` / `LocalEmbedding`（语义向量：本机 MLX 模型或 OpenAI 兼容接口）、`SemanticSearchSettings`、`KnowledgeGraph`（知识关联的读取，`KNOWLEDGE-LINKS-PLAN.md §4`；链接记在索引的 `edge` 表）。
    「查看索引内容」窗口在 `Window/SearchIndexWindow.swift`；块向量经服务器同步的 App 一侧在 `UniSyncClient/ServerVectorSync`、线格式 `UniSync/SyncVecWire`。
  - 网页（静态 HTML 课件，`WEB-DOC-PLAN.md`）：文件层 `UniStore/WebAssets`（`Web/<sha256>`）、取文件 `App/WebDocFiles`、本机浏览器服务 `App/WebDocLocalServer`（只听 127.0.0.1）、
    桥接脚本 `UniCore/WebDoc/WebBridgeScript`、执行层 `App/WorkspaceManager+Web` / `+WebQuery`、界面 `Window/Web/`。
  - 自建目录与回顾点（`TOC-REVIEW-PLAN.md`）：`UniCore/Notes/CustomTOC`、`UniCore/Notes/TOCMerge`、`UniCore/Notes/ReviewMark`、`Window/TOCReviewActions`、`Window/Sheets/TOCReviewSheets`、`App/WorkspaceManager+TOCReview`。
  - 知识关联 `UniCore/Markdown/KnowledgeLinks`（只从正文链接认关系）；画板 `UniCore/Notes/BoardModel` + `AppModel+Board` + `WorkspaceManager+Board`；草稿纸 `UniCore/Notes/ScratchPadModel` + `AppModel+Scratch`；
    统计 `UniStore/StatsStore` + `UniCore/MCP/MCPStats`（MCP `workspace_stats`，`MCP-PLAN.md §38`）。
  - `Sources/Support/` — `Keychain`（本机密钥唯一下落）、`L`（本地化 helper，UI 文案一律走它）、`VolumeScope` 已挪进 `UniCore/Support/`（路径是否在某个卷上，卷弹出时撤离工作区用）；
    `App/MemoryDiag`（进程真实内存汇总）。`Sources/Models/`、`Sources/Views/` 目前是空目录。
    内容哈希（SHA-256）只有一份：`UniStore` 的 `ContentHash`；PDF 指纹的本机缓存 `FileHashCache`（原 `Sources/Services/FileHasher`，2026-12-05 并入）。
