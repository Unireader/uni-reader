# 结构要点 — 各模块完整说明

从 `AGENTS.md`「结构要点」拆出的全文（2026-09-26 拆分；2026-12-10 清理方案第 85 项按代码搬家后的路径重写、补齐）。主文件只留一行一模块的速览，动哪个模块前先读这里对应条目 + 该模块的方案文档。

本文件三节：「包与模块」讲 `Packages/UniReaderKit` 的五个库和依赖关系；「各模块说明」按主题讲每块代码在哪、做什么、改它要注意什么、对应的方案文档和测试；「按目录的文件清单」逐个文件列出（以后由脚本核对「每个文件都在表里、表里的文件都存在」）。

写法约定：方案文档只写文件名（如 `PROTOCOL.md §9`），都指 `docs/` 下那一份；`UniCore/<目录>/<文件>`、`UniStore/<文件>` 这类短写指 `Packages/UniReaderKit/Sources/` 下；`App/…`、`Window/…`、`Reader/…` 指 `Sources/` 下。
测试三类：**模块测试**在 `Packages/UniReaderKit/Tests/<模块>Tests/`（`swift test --package-path Packages/UniReaderKit`）；**界面测试**在 `Tests/UniReaderTests/`（`bash scripts/uitest.sh`）；**自测用例**的键在 `Sources/SelfTest/SelfTestCase.swift`（`bash scripts/selftest.sh`，用法见 `SELFTEST.md`）。

## 包与模块

`Packages/UniReaderKit/`（`Package.swift`）是纯逻辑的 Swift 包，`swift-tools-version: 6.0`、语言模式 Swift 5、`platforms: [.macOS(.v14)]`（服务器的下限）。五个库（产品与目标同名）：

| 库 | 内容 | 依赖 | 平台 |
|---|---|---|---|
| `UniStore` | 工作区库：SQLite 连接、建表 / 迁移、各表读写、离线副本与服务器同步共用的指纹 / 三方判定 / 行写入、回收站、统计、文件层（图片 / 网页）、笔迹点集二进制、备份保留策略、内容哈希 | 无（macOS 用系统 SQLite3 / CryptoKit；Linux 上条件依赖 `swift-toolchain-sqlite` 与 `swift-crypto`） | macOS + Linux |
| `UniSync` | 连接服务器的同步：线格式 `SyncWire` / `SyncVecWire`（跨端契约 `PROTOCOL.md §9`）、行工具、客户端算法、删除保护、笔记文件同步的共用部分、HTTP 的 JSON 结构 `ServerAPI` | `UniStore`（Linux 条件依赖同上） | macOS + Linux |
| `UniSyncClient` | App 这一侧连服务器：HTTP 客户端 `ServerClient`、一轮同步的读写 `ServerSyncIO`、笔记 / 向量同步、导出为本地工作区、推送时机 `PushSchedule` | `UniStore`、`UniSync` | 只 macOS 用 |
| `UniCore` | App 的纯逻辑（不碰界面）：笔迹 / 批注 / 画板 / 草稿纸模型、习题、日程、Markdown 链接与笔记树、搜索索引、MCP 协议层与工具目录、Agent 的文字规则、侧栏的树、标签内容、诊断日志、本地化 `L()` 等，按主题分目录 | `UniStore`、`UniSync`（`SearchIndex` 用 `SyncWire.VecEntry`） | 只 macOS |
| `UniAnim` | Markdown 笔记里 ```anim 分步演示块的解析 / 套件 / 执行 / 布局（画图的 `AnimPainter`、编辑区视图 `AnimBlockView` 留在 App） | 无（要 CoreText） | 只 macOS |

另有三个开发用的可执行目标（不是产品）：`Tools/StarterSeed`（生成随 App 发的示例工作区，`starter/build.py` 用）、`Tools/ServerClientE2E`（App 侧客户端对真服务器的端到端，`spike/server-client-test.sh` 起服务器后跑它）、`Tools/AndroidServerInterop`（Mac ↔ 安卓经服务器互通，`spike/android-server-e2e.sh` 用）；测试公共件 `Tests/UniTestSupport`。

**谁依赖谁**：
- App（`project.yml` 的本地包 `UniReaderKit`）依赖全部五个库，用到的文件各自 `import`。
- 服务器（`server/Package.swift`，`.package(path: "../Packages/UniReaderKit")`）只依赖 `UniStore`、`UniSync`。所以**改这两个模块要三处都验**：模块测试、服务器测试（`cd server && swift test`）、App 编译；还要 Linux 交叉编译一次（`server/scripts/build-linux.sh`）。
- 库之间：`UniSync` → `UniStore`；`UniSyncClient`、`UniCore` → `UniStore` + `UniSync`；`UniAnim` 谁也不依赖。`UniStore` / `UniSync` 不许依赖 `UniCore`（服务器不编它）。

**`public` 规矩**：只给 App / 服务器 / 别的模块真正要用的东西加 `public`，其余保持 `internal`，测试用 `@testable import`。`scripts/check-public.py`（lint 的 `public-unused` 规则）按名字查外面用不到的 `public`；编译器要求必须 `public`、名字却不在外面出现的（协议要求的实现等），在那一行末尾写 `// public：原因`。库里的提示文字直接用 `NSLocalizedString` / `UniCore` 的 `L()`，不依赖 App。

**不进包的**：AppKit / PDFKit / WebKit / Combine 的视图与控制器；带界面状态的 `WorkspaceManager` / `DocTabModel` / `AppModel` / `DocSession`；依赖 ACP 包的 `AgentTranscript`；MLX 嵌入（`Search/LocalEmbedding`）；要 AppKit / PDFKit 的几个扩展（`App/InkColor+AppKit`、`App/InkClipboard+Pasteboard`、`App/TOCEntry+PDF`、`App/PageSnipRender`）。模块划分的来历见 `CLEANUP-PLAN.md §2.2`。

## 各模块说明

### 纯逻辑模块与存储层

- `Packages/UniReaderKit/` — 纯逻辑模块（单元测试 `swift test --package-path Packages/UniReaderKit`）：`UniStore`（工作区库；`note.kind` / `board_item.kind` 的数只在 `NoteKind` / `BoardItemKind` 定义，跨端契约，各模型的 `noteKind` 指向它）、`UniSync`（同步线格式 + 客户端算法）、
  `UniSyncClient`（App 这一侧连服务器）、`UniCore`（App 的纯逻辑，按主题分目录：`Ink/` 笔迹模型 / 编辑 / 撤销（页内那条栈管笔迹、批注、图片笔记、高亮）/ 剪贴板编解码与粘贴摆放（`InkPaste`）/ 按页窗口 / 框选几何（`LassoGeometry`、`LassoRegion`）与选中项改数据（`InkSelection`）/ 擦除（`InkEdit.erase`）/ 平板擦除手势 `PadEraseGesture` / 图钉落点（`PinGeometry`）/ 线上笔迹解编（`InkWire`），
  `Notes/` 批注 / 高亮 / 图片笔记 / 画板 / 草稿纸 / 回收站条目 / 自建目录 / 回顾点 / 目录项 / 同步拉下来要重读哪几类（`RemoteNoteChanges`），`Exercise/`（含题组 `ExerciseDeck`、题型叫法 `Exercise+Display`、本机草稿 `ExerciseDraftStore`）、`Schedule/`（含日期文字 `ScheduleFormat`）、`WebDoc/`（网页课件桥接脚本），
  `Markdown/` 链接 / 笔记树 / 知识关联 / 侧栏排序 / 围栏块折叠，`Agent/` 上下文 / 记忆 / 发出去的上下文 / `@` 提及的文字规则 / 斜杠命令 / 占用 / 粘贴，`MCP/` 协议层 / 工具目录 / 给模型的说明 / 结果校验 / 统计，
  `Search/` 全工作区搜索索引与 ⌘P 匹配 `QuickOpenMatch`，`Sidebar/` 侧栏的树 `SidebarTree` 与增量更新步骤 `SidebarDiff`，`LAN/` 局域网 UDP 重排 `UDPReorder`，`OCR/` 文本块 `TextRun` / 行内字符级选择 / 水印过滤 / 分行与引文定位 `OCRLines`（读 PDF 与 OCR 缓存的 `DocReader` 要 PDFKit，在 App），`Reader/` 标签内容 `TabContent` 与冷启动恢复 `TabRestorePlan` / 框选截图几何 `PageSnip` / 正在写的那一笔的外框 `LiveInkBox` / 跳转历史 `JumpHistory` / 窗口前进后退 `NavHistory` / 浮卡片摆位 `FloatingCardGeometry` / 滚动锚点与跟随 / 笔势状态 / 搜索命中，`Support/` `L()` 本地化 / 深链 / 诊断日志 `DiagLog` / 对账快照 `PersistedList` 与 `SnapshotDiff` / `CoalescingRunner` / `CoalescedRefresh` / `Throttle` / `PendingEvent` / 光标区域过滤 `CursorRect` / 卷判断 `VolumeScope` / 离线副本的人话报告 `MirrorReport` 与建 / 合并的进度、错误文字 `MirrorText`——Store 层只交出步骤枚举与结构化错误）。
- `UniStore`（`Packages/UniReaderKit/Sources/UniStore/`，工作区库；App 与服务器共用，改它要三处都验，见上节）——2026-12-09 清理方案第 63 项后的样子：
  `SQLite`（一条连接一把锁，事务整段持锁；按位置读的 `Row`、按列名读的 `NamedRow`）+ `SQLiteHelpers`（占位符 / 分批 / 取列名 / 表在不在 / meta 读写）；
  `LibrarySchema`（建表语句与补列清单，与安卓 `Schema.kt` 逐字相同，`LibrarySchemaTests` 自动比对）；`LibraryModels`（各表映射成的纯值类型）；
  `LibraryStore`（打开 / 迁移 / meta / 整库操作、只读「偷看」没打开的工作区、备份快照 `snapshotInto`）+ 按表拆的 `LibraryStore+Documents` / `+Notes` / `+InkLayers` / `+Boards` / `+Images` / `+WebDocs` / `+Exercises` / `+Agent` / `+Schedule` / `+MarkdownDocs` / `+ContentCaches`
  （各表的 `init(row:)` 在各自文件末尾）；`LibraryStore.connection` 给按连接工作的存储 / 同步层与测试用，App 界面层调有名字的方法；
  离线副本与同步的通用核心 `MirrorFp`（文件 `MirrorFingerprint.swift`，列规格，跨端契约）/ `MirrorDiff`（三方判定）/ `MirrorApply`（写入）/ `MirrorStore`（基线 `sync_base`）、离线副本专有的 `MirrorBuilder` / `MirrorSync`；
  「复制出一份工作区」共用的 `WorkspaceCopy`；回收站 `TrashStore`、表关系 `TableRelations`、统计 `StatsStore`、文件层 `ImageAssets` / `WebAssets`、笔迹点集 `InkPointsBlob` / `InkPayloadFast` / `InkCompaction`、备份保留 `BackupRetention`、换库文件 `LibraryFileSwap`、内容哈希 `ContentHash`、PDF 指纹的本机缓存 `FileHashCache`。
  改它要注意：🔴 结构版本只升不降、升级整体成功或整体不做（`SchemaVersionTests`）；建表语句与安卓逐字相同；`NoteKind` 与 `MirrorFp` 的列规格是跨端契约，只许加；长时间的后台活（整理笔迹、离线副本合并）用 `openBackgroundConnection()` 开自己的连接、每批一个短事务，别占界面那条（`PITFALLS.md`「工作区库」）；写失败一律 `throws`，别 `try?` 吞掉。
  方案：`REQUIREMENTS.md §8`（工作区文件夹持久化）、`BINARY-INK-PLAN.md`（笔迹点集）、`IMAGE-NOTE-PLAN.md §2`（图片本体）、`OFFLINE-MIRROR-PLAN.md`、`BACKUP-PLAN.md`。测试：`Packages/UniReaderKit/Tests/UniStoreTests/` 全部（连接与事务 `StoreConcurrencyTests` / `TransactionIsolationTests` / `SQLiteQueryErrorTests` / `WriteFailureTests`，结构 `LibrarySchemaTests` / `SchemaVersionTests`，离线副本 `Mirror*Tests` 等），以及 `UniCoreTests` 里按表的存取往返（`InkStoreTests`、`BoardStoreTests`、`ScratchStoreTests`、`ExerciseTests`、`ScheduleTests`、`WebDocTests`、`AgentContextTests`、`AgentMemoryTests`、`TrashTests`）；自测 `persistRetry`、`inkCompaction`、`backupRestore`。
- 离线副本（离线镜像，`OFFLINE-MIRROR-PLAN.md`）——把工作区整份复制到本机，拔了盘也能用、插回来再合并：
  算法全在 `UniStore`：`MirrorFp`（行指纹，`MirrorFingerprint.swift`）→ `MirrorDiff`（三方判定，🔴 只算不写：干跑预览是这个功能唯一的安全闸）→ `MirrorApply`（单事务写入，合并前备份）、`MirrorStore`（基线 `sync_base`、血缘 meta、借出记录）、`MirrorBuilder`（建副本）、`MirrorSync`（按两个工作区文件夹做建副本 / 估算 / 干跑 / 合并 / 自动推送 / 找源盘）。
  给人看的话在 `UniCore/Support/MirrorReport`（干跑报告，一行 id 都不许出现）与 `MirrorText`（进度与错误）。App 这边：`App/MirrorMonitor`（一个工作区一个：侧栏顶上的提示与源 → 副本的自动静默推送）、`App/WorkspaceManager+Mirror`（窗口层的入口，合并完让开着的文档跟着库重读 `afterMirrorMerge`）、
  `Window/Sheets/MirrorSheetControllers`（建副本、同步预览两张面板）+ `Window/Sheets/MirrorReportOutline`（「合并会做什么」的报告列表）、`Window/ReaderWindowController+WorkspaceMenu`（工作区菜单里那几项）；最近列表只记工作区身份，点开哪一份由 `WorkspaceRegistry.resolve` 当场决定（盘在用盘上的、不在用本机的）；侧栏顶行的状态是 `UniCore/Sidebar/SidebarTree` 的 `MirrorNotice`。
  🔴 用户定的规矩：源 → 副本自动静默推，副本 → 源要人工确认（`MirrorAutopushTests` 守着）；`MirrorDiff` / `MirrorFp` 与安卓 `local/mirror/MirrorDiff.kt`、`MirrorFp.kt` 是同一套，判错一格就是静默丢笔迹，改一边必须同步另一边（向量 `spike/mirror-fp-vectors.txt`）。新加一张表要进 `MirrorFp.specs`。
  测试：`UniStoreTests/MirrorFpTests` / `MirrorDiffTests` / `MirrorApplyTests` / `MirrorBuildTests` / `MirrorSyncTests` / `MirrorMultiTests` / `MirrorAutopushTests` / `MirrorAlignTests` / `ImageMirrorTests` / `DetachedExerciseMergeTests`，`UniCoreTests/MirrorReportTests` / `MirrorTextTests`，界面测试 `MirrorReportOutlineTests`；自测 `mirrorPush`、`mirrorMerge`。
- 「内存为准、增量落库」的记账：界面改的是内存里的数组（`DocSession` 的笔迹 / 批注 / 高亮…），落库时拿它和上次落库的快照比——`UniCore/Support/SnapshotDiff`（算出要写的与要删的）、`UniCore/Support/PersistedList`（确认写进库的样子）、`App/PersistResult`（只有写成功的才记进快照，没写成的留在差异里下次补写）、`App/AnnotationTrack`（一类标注在内存与库之间怎么搬）；写库入口在 `App/DocTabModel+Persistence`、画板在 `App/DocTabModel+Board`。
  🔴 同一工作区开出两个 manager，两份快照互不知情，后写的会把先写的整段判成「已删除」——所以「同一路径同一实例」是数据安全红线（见下面 `WorkspaceRegistry`）。测试：`UniCoreTests/PersistedListTests`、界面测试 `BoardSessionTests`；自测 `persistRetry`、`inkBatch`、`boardBatch`。
- 笔记模型（`UniCore/Notes/`，纯值类型）：文字注解 `TextNoteModel`、高亮 `HighlightModel` 与两者共用的画法 `HighlightStyle`、图片笔记 `ImageNoteModel`、手动摆过的笔记卡片 `NoteCard`、笔记类型 `NoteTypeModel`、旧版网页 AI 的会话绑定 `AIThread`（只读保留）、画板 `BoardModel`、草稿纸 `ScratchPadModel`、自建目录 `CustomTOC`、回顾点 `ReviewMark`、PDF 目录项 `TOCEntry` 与目录 + 书签的合并 `TOCMerge`、回收站条目 `TrashModel`、同步拉下来要重读哪几类 `RemoteNoteChanges`；书签 `App/BookmarkModel` 还在 App（规格 `REQUIREMENTS.md §1.9`）。
  它们在库里都是 `note` 表的一行，按 `kind` 分（取值只在 `UniStore/NoteKind`，`REQUIREMENTS.md` 里有总表），payload 是跨端契约，各端不认识的 kind 要跳过。读写执行层在 `App/WorkspaceManager+Annotations`（笔迹、草稿纸、图层、类型、注解、高亮、书签、图片笔记）。测试：`UniCoreTests/InkStoreTests`、`NoteTypeTests`、`TOCMergeTests`、`TOCReviewTests`、`BadRowIdTests`、`UniStoreTests/NoteKindTests`。
- `UniSync` / `UniSyncClient`（`Packages/UniReaderKit/Sources/`）——连接服务器（`SERVER-MODE-PLAN.md`，服务器在 `server/`）：
  `UniSync` **App 与服务器共用**：线格式 `SyncWire` / `SyncVecWire`、行工具 `SyncRows`、客户端算法 `SyncClient`（分页拉取只有 `fetchPulled` 一份，补拉 = `fetchCatchUp` 拉 + `applyCatchUp` 应用）、
  删除保护 `SyncDeleteGuard`、笔记文件同步的共用部分 `SyncNotes`（`PROTOCOL.md §9.5`）、HTTP 的 JSON 结构 `ServerAPI`（客户端解、服务器编，同一份）。
  `UniSyncClient` 只给 App：`ServerClient`（HTTP，续传；不走系统代理）、`ServerSyncIO`（一轮同步的读写、上传 / 建缓存、「变回本地工作区」）、`ServerNoteSync`（`Notes/` 双向 + 引用目录镜像，基线 `UniReader/note-sync.json`）、
  `ServerExport`（「下载为本地工作区」）、`ServerVectorSync`（块向量）、`PushSchedule`（开着时什么时候推，纯值类型）。
  App 的 `Sources/ServerSync/`：`ServerSyncCoordinator`（`@MainActor` 调度，主文件放状态 / 冲突与删除确认 / 退出 / 错误，按职责拆出 `+ClosedRound` 打开前与关掉后那一轮、`+LiveSession` 开着时推与拉、
  `+PDFs`、`+Launcher` 启动页、`+Admin` 改名删除上传变回本地）、`WorkspaceManager+ServerLive`（让界面跟上已经写进库的行）、`ServerAccounts`（服务器列表 + Keychain 令牌）、`ServerDiscovery`（局域网发现）、`ServerOfflinePrefs`（每本书「保持离线」的本设备偏好）；开着的文档接收改动在 `App/DocTabModel+RemoteSync`（按 `RemoteNoteChanges` 从库里重读）。
  🔴 有 `meta.srv_url` = 服务器工作区；开着时也拉（S4 已做），拉下来的行写进库后开着的文档跟着重读；打开前先取消关掉后那一轮（临时连接与新窗口同时写违反「同一路径同一实例」）。
  🔴 同步线格式是跨端契约（`PROTOCOL.md §9`，向量 `spike/sync-wire-vectors.txt`），改 `SyncWire.swift` 要同步安卓 `SyncWire.kt`。
  界面：设置 ›「服务器」（`Settings/ServerSettingsView`）、`Window/Sheets/ServerSheets`、工作区菜单、阅读区占位页「从服务器下载」、启动页 `Window/WorkspacesWindowController`（「打开 / 新建工作区」面板在同文件 `WorkspacePanels`）。
  测试：`UniSyncTests/` 全部、`UniSyncClientTests/` 全部、服务器测试 `server/Tests`、端到端 `bash spike/server-client-test.sh`、安卓互通 `bash spike/android-server-e2e.sh`。

### App 级单例与窗口外壳

- `AppDelegate`（`Sources/UniReaderApp.swift`，入口 `Sources/main.swift` 用 AppKit 起 `NSApplication`，不是 SwiftUI 的 `App`）：启动、单实例守卫（新实例接管旧实例，释放局域网端口；自测副本与界面测试宿主不跑守卫）、阅读窗口的建立与查找（`openReaderWindow` / `makeReaderWindow` / `spawnTab`、`controller(owning:)` 找装着某个标签的那扇、不分工作区时用 `frontmostReader`）、退出前落盘、Dock 菜单。
  打开路径：Finder 双击 / 拖到 Dock 图标的 `.unrd` 包与 `unireader://` 链接都进 `application(_:open:)`——包走 `deliverWorkspace`（热启动直接 `routeWorkspace` 开窗，冷启动先缓冲到 `pendingWorkspacePath`，由 `applicationDidFinishLaunching` 消费；同一路径 1 秒内只投一次），链接走 `deliverDeepLink`（冷启动缓冲 `pendingDeepLinkURL`）；旧签名 `application(_:openFile:)` 只留兜底。
  🔴 「让某样东西显示出来」只有 `AppDelegate+Show.swift` 的 `show(_ content: TabContent, in:window:activate:)` 一份（日程 / 网页 / 习题的 `showSchedule` / `showWebPage` / `showExercises` 是带去处的包装），MCP、深链、平板请求都调它，别另写找标签 / 挑窗口。方案 `NATIVE-TABS-PLAN.md §10`；自测 `showContent`、`tabsRestore`。
- `AppFront`（`App/AppFront.swift`，2026-12-10）——把 App / 窗口拿到前面的**唯一入口**：`activate()`、`show(_:)`（代替 `makeKeyAndOrderFront`）、`place(_:)`（窗口上屏前调）。平时与直接调系统接口一样；在自测副本与界面测试宿主里（`quiet`）不激活 App、不抢键盘焦点，窗口放在比普通窗口低一层（`backLevel`），照常上屏、照常画，但始终压在用户所有窗口后面。
  🔴 别处不许直接调 `NSApp.activate` / `makeKeyAndOrderFront`（lint 规则 `front-only-here` 查）；新建的窗口、加进标签组的窗口都要过 `place`。测试：界面测试 `AppFrontTests`，自测那边由全程检查数「被激活过几次」。见 `SELFTEST.md`。
- `WorkspaceRegistry`（`App/WorkspaceRegistry.swift`）——「同一路径同一实例」的落点：`acquire(folder:)` 取（或建）某工作区的 `WorkspaceManager` 并加一份引用，**同路径必返回同一实例**；`release` 在最后一扇窗口关掉、写库落地后立刻关 SQLite 连接（不等 ARC，否则可移动硬盘弹不出去）；退出前把各工作区排队的小写操作落地。
  也管本机全局的「最近工作区」（`RecentWorkspace`，存 UserDefaults，记的是工作区身份不是副本路径，`resolve` 当场挑盘上那份还是本机副本），以及「此刻活着的实例」查询（离线副本合并完找对面那个开着的工作区）。
  改它要注意：只有一份**内存快照**才安全；不带快照的后台活（整理笔迹、离线副本合并）各开自己的连接（`REQUIREMENTS.md §8.1`）。自测 `registryWindows`、`missingRecent`。
- `Sources/App/` — App 级单例：`AppModel`/`DocSession`（多窗口共享 WS/LANServer；两者都是 `@MainActor`，`LANServer` 服务队列上取图的那一半在 `PadRenderService`，自带锁、主线程只往里注入；`AppModel` 的平板输入 / 推送 / 环形选笔盘 / 撤销 / 草稿纸 / 画板 / 习题 / Markdown 拆在 `AppModel+*`）、`WorkspaceManager`（工作区 = `.unrd` 包：UTI 声明在 `Sources/Info.plist`，旧无扩展名工作区首启原地改名迁移、工作区改名联动改包名；各类执行层按主题拆在 `WorkspaceManager+*`；双击 / 拖 Dock 的打开路径见上面 `AppDelegate` 条）、`UpdaterService`（Sparkle 2 自动更新薄封装，菜单「检查更新…」与设置 ›「通用」的「更新」区块共用；详见 `BUILD-DETAILS.md`「发布到 GitHub」）、`PageRenderEngine`/`PageLayout`/`PageBitmap`/`PageGeometry`（v2 渲染管线与页坐标）、`InkEdit`（`UniCore`，笔迹纯函数：擦除两种模式 / 局部切段 / 平移 / 缩放 / 尺子吸附与落点 / 自由框选多边形命中，测试 `InkEditTests` / `InkSelectionTests`）、`DocSession+InkSelection`（框选选中项的移动 / 缩放 / 删除，**Mac 阅读区、草稿纸视图与平板页内、纸上四条路都调它**，算法在 `UniCore` 的 `InkSelection`，清理方案 T7；自测 `lasso`）、`InkUndo`+`DocSession+InkUndo`（编辑撤销栈：**增量**记账、瞬态不落库、页内与草稿纸各一条；连续擦除并成一步，抬笔封口；自测 `highlightUndo`）、`InkPaste`（`UniCore`，粘贴的摆放数学：Mac 本机 ⌘V 与平板 `clip paste` 共用一份）、`InkClipboard`（`UniCore` 编解码 + `App/InkClipboard+Pasteboard` 读写系统 `NSPasteboard` 自有类型，条目编码复用落库 payload；两者测试 `UniCoreTests/InkUndoTests`）、`InkWindow`（`UniCore`，笔迹**按页窗口**装载/淘汰的纯函数：`session.strokes` 只是已装载页的集合，整篇操作问库，见 `INK-PAGING-PLAN.md §9`；测试 `UniCoreTests/InkWindowTests`）。笔迹点 `InkPoint = SIMD3<Float>`，「存 Float、算 Double」。
  其余：标签 `TabsModel` / `DocTabModel`（见下面「标签」条）、工作区级变化 `WorkspaceEvent`（`ws.events`）、偏好按键订阅 `Prefs`、写失败的原因 `WorkspaceError`、深链路由 `DeepLinkRouter`、⌘P 条目 `QuickOpenItem`、⌘F `TextSearch`、OCR 一族（见下）、扫描页 `ScanAlign*` / `ScanEnhance`、网页 `WebDoc*`、备份 `BackupService`、离线副本 `MirrorMonitor`、笔记文件监视 `NoteFileWatcher`、缩略图缓存 `ImageThumbCache`、平板页图磁盘缓存 `PageDiskCache`、诊断 `OpenTrace` / `MemoryDiag`、快捷键 `Shortcuts`、前台 `AppFront`。逐个文件见文末清单。
- 回收站与备份（`BACKUP-PLAN.md`）：`UniStore/TrashStore.swift`（`ATTACH` + 按列通用复制，按连接工作）+ `UniCore/Notes/TrashModel.swift`（纯 Foundation：manifest / 目录扫描 /
  到期判定）+ `App/WorkspaceManager+Trash.swift`（执行层；归档那两个入口是 `Trash` 上的**静态函数**——
  图层面板手上只有 `DocSession`，而 `LibraryStore` 自己知道 `workspaceFolder`）+ `UniStore/BackupRetention.swift`
  （纯函数：保留策略 + 文件命名）+ `App/BackupService.swift`（调度与还原；还原换库走 `UniStore/LibraryFileSwap`）+ `Window/Sheets/TrashSheet.swift`、`Window/Sheets/BackupsSheet.swift`。
  🔴 **归档 → 删除，顺序不许反**（先删再存 = 中途失败就没了）；🔴 图片本体的 30 天清理要**跳过回收站还引用着的**
  （`WorkspaceManager.purgeImages` 读 `trashHeldImages`），否则保留期 90 天 / 永不时图片先一步被清、恢复只剩空框。
  测试 `UniCoreTests/TrashTests`、`UniStoreTests/BackupRetentionTests`、`BackupSnapshotTests`、`LibraryFileSwapTests`；自测 `backupRestore`。
- 诊断：`UniCore/Support/DiagLog`（一个通道一个文件 `~/Library/Logs/UniReader-<通道>.log`，`touch` 打开、`rm` 关掉；通道 `ws` 工作区打开链路 / `pad` 平板 / `progress` 阅读进度 / `mcp`；原来的 `wsLog` / `PadLog` / `ProgressLog` / `mcpLog` 都并进这里）、
  `App/OpenTrace`（一次「打开文档」的分段计时，写 ws 日志，同一份进设置 ›「诊断」的台账 `OpenStats`；没有「打开完成」的判定，开账即进台账）、`App/MemoryDiag`（进程真实内存汇总，设置页显示）、`Window/DiagnosticLogExport`（帮助 › 导出排查日志…：版本与环境 + 本进程最近一小时的日志 + 系统框架报的错误，发布版也有）。
  改它要注意：关着时零开销（每秒最多查一次文件在不在、消息文字不拼）；写盘在独立后台队列。排障打点开关见 `PITFALLS.md`。测试：`UniCoreTests/DiagLogTests`；自测 `openTimings`。
- 快捷键：`App/Shortcuts.swift`（映射表：默认值 + 用户改动，只存改过的那几条到 UserDefaults，空串 = 不设快捷键；按键 `KeyCombo`、可改的动作 `ShortcutAction`）。改了发 `changed`，主菜单据此重设（`Window/MainMenu` 的 `applyShortcuts`），阅读区每次按键现查（`readerAction(for:)`）；设置页在 `Settings/SettingsView` 的 `ShortcutsSettings`。
  改它要注意：可改动作的默认键不许撞主菜单写死的快捷键——保留表由主菜单装配时登记的固定快捷键生成，不另抄一份。测试：界面测试 `ShortcutReservedTests`、`ShortcutDefaultsTests`。

### 标签、窗口与界面

- **标签 = 系统窗口标签**（`NATIVE-TABS-PLAN.md`，2026-11-28；§10 整体收口 2026-11-29）：一个标签 = 一扇 `ReaderWindowController`（同工作区同一个 `tabbingIdentifier`），
  `TabsModel.tab` 只有一个 `DocTabModel`；**标签内容 = `TabContent`**（`UniCore/Reader/TabContent`：`pdf` / `markdown` / `board` / `exercises` / `schedule` / `web` / `image`，互斥；选中键 `rowID`、存档键 `storageKey` 都由它给），`DocTabModel.content` 只存这一个值，`docID` / `noteRef` / `boardID` / `exerciseScope` 等都是从它读出来的。
  所有打开路径走 `TabsModel.place`（组里已开着 → `focusWindow`；当前空着 → 就地装；否则 `spawn` 在本组新开一扇）。
  🔴 **一个工作区的全部标签 = `workspace.readers`（`Window/WorkspaceWindows`）**：同组顺序 `peers`、眼下在用的 `front` / 要显示东西时挑的 `preferred`、
  返回历史、工作区一级变化的分发都在这里，别再写 `readerWindows.filter { $0.workspace === ws }` 或「key 的 → 第一扇」；不分工作区时用 `AppDelegate.frontmostReader`。
  开在别的窗口后调用方用 `AppDelegate.controller(owning:)` 拿装着它的那扇。
  🔴 **切标签只有一条路**：`Window/ReaderTabGroups` 观察系统标签组的 `selectedWindow` → `ReaderWindowController.tabWillShow(after:)`
  （后台标签懒建界面 → 各部件补上攒下的 → 照上一个标签摆侧栏 / Inspector / Agent 滚动位置）；「是不是前台标签」一律 `NSWindow.isSelectedTab`。
  打开集按标签组顺序存（`TabsModel.persist`）；冷启动按 `TabRestorePlan` 只建上次停的那个，其余 `lazyChrome` 只建壳；还开不开得出来由 `App/TabContent+Workspace` 判。Agent 对话按工作区记（`AgentPanelModel.chats(in:cwd:)`）。
  🔴 **菜单走响应者链**（`Window/MainMenu` 的菜单项 `target = nil`）：窗口里的命令写成 `ReaderWindowController` 上的 `@objc` 动作 + `validateMenuItem`（`ReaderWindowController+Menu`），别再发通知让各窗口认领。
  测试：`UniCoreTests/TabContentTests`、`TabContentKeyTests`、`TabRestorePlanTests`，界面测试 `MainMenuTests`；自测 `switchContent`、`tabsRestore`、`tabsKeepFrame`、`leaveContent`、`workspaceOnce`、`editMenu`。
- 工具栏「返回」/ ⌘[ ⌘]（2026-11-13）：**跨标签**的历史（一个标签 = 一扇窗口，历史挂在 `WorkspaceWindows.history`、同工作区的标签共用，
  切标签 = 窗口成 key 时 `WorkspaceWindows.cameToFront` 记「离开的那一处」，见 `NATIVE-TABS-PLAN.md §9.2 / §10.5`），`UniCore/Reader/NavHistory`（纯逻辑：后退 / 前进两个栈，模块测试 `NavHistoryTests`）+
  `App/TabsModel+Navigation`（`NavPlace` = 哪个标签里的什么内容 + PDF 的页内位置；切标签 / 在当前标签换内容 / PDF 里的跳转都记「离开的那一处」，
  同一轮里紧跟着切标签的跳页算同一步；回去时标签还开着就切过去，关了就按内容重新打开）。PDF「跳转历史」浮窗（`UniCore/Reader/JumpHistory` + `Window/Floating/JumpHistoryCard`，摆位 `App/JumpHistoryPanel`）自己的前进后退仍只在这本书里。
- `Sources/Window/` — 窗口壳与其余界面。顶层文件：`ReaderWindowController`（三段分栏，按职责拆出 `+Toolbar` 工具栏、`+Menu` 响应者链上的菜单动作、`+Notes` 笔记相关动作与笔记小窗、`+WorkspaceMenu` 工作区菜单；`Web/ReaderWindowController+Web` 是网页导入）、`ReaderNSWindow`（`NSWindow` 子类：上屏前的钩子，`undo:` 与阅读区单键在这里分）、`ReaderTabGroups`、`WorkspaceWindows`、`MainMenu`、`Alerts`（写操作没做成时在发起它的窗口上弹 sheet 说原因）、`RefWindowController`（参考窗的独立窗口形态）、`SearchIndexWindow`（「查看索引内容」）、`TOCReviewActions`（自建目录 / 回顾点的界面动作）、`DiagnosticLogExport`、启动页 `WorkspacesWindowController` + `WorkspacesWelcomeView`。子目录：
  - `Sidebar/` 侧栏（见下条）；`Inspector/`（`InspectorViewController` 按页拆出 `+Info` / `+Notes` / `+Reviews` / `+Links` / `+Today` / `+Agent` / `+Widgets`，页与分区的清单 `InspectorTabs`，列表分段 `InspectorParts`，缩略图 `ThumbnailListNSView`，目录树 `TOCOutlineView`、笔记目录 `NoteOutlineView`，图片缩略图 `InspectorImageThumb`；🔴 **真分栏、不叠在阅读区上**——`contentItem.automaticallyAdjustsSafeAreaInsets` 保持默认 `false`，工具栏必须带 `.inspectorTrackingSeparator`，详见 `APPKIT-REWRITE-PLAN.md §9.2`）；
  - `AI/`（Agent 面板的视图，见「Agent 面板」条；原来的网页 AI 面板 2026-12-06 整块删掉，`archive/AI-PLAN.md`）；`Floating/`（浮在阅读区上的卡片：参考窗覆盖层 `RefCard`、跳转历史 `JumpHistoryCard`、搜索结果 `SearchResultsCard`，共用卡片 `FloatingCardView`（摆位 `UniCore/Reader/FloatingCardGeometry`）与系统玻璃外壳 `GlassShell`，决策 9）；
  - `QuickOpen/`（⌘P 快速打开面板，按职责拆出 `+Results` / `+Table`，目录来源 `QuickOpenTOCCache`，条目在 `App/QuickOpenItem`，匹配在 `UniCore/Search/QuickOpenMatch`，`QUICK-OPEN-PLAN.md`）；`Panels/`（工具栏弹出面板 `ToolbarPanels`：目录 / 文字识别 / 平板手写服务；参考窗选书弹窗 `DocPickerController`）；
  - `Sheets/`（完整清单：`NoteSheets` 批注 / 图片笔记编辑、看大图、笔记类型管理；`NewBoardSheet` 新建画板（无限 / 分页、页面大小、模板、页数，`BOARD-NOTE-PLAN.md §9.4`）；`TOCReviewSheets` 自建目录项与回顾点的编辑框；`TrashSheet` 回收站；`BackupsSheet` 备份；`MirrorSheetControllers` + `MirrorReportOutline` 离线副本；`ServerSheets` 从服务器打开 / 上传到服务器；`AgentContextsSheet` 管理上下文、`AgentMemoriesSheet` 管理记忆（两者共用 `Common/RecordListSheet`））；
  - `Common/`（几处共用的件：停手才存 `AutosaveScheduler`、挂闭包的控件 `ClosureControls`、「列表 + 编辑一条」的管理窗 `RecordListSheet`、弹出框 / sheet 的纵向面板 `StackPanel`、工具栏按钮工厂 `ToolbarItems`）；
  - `Exercise/`（习题标签的视图，见「习题」条）；`Markdown/`（整页笔记 `MarkdownDocView`、笔记小窗 `NoteWindowController`、`[[` 补全 `NoteLinkCompleter`、改名联动改链接 `NoteRelink`、没存上的提示条 `SaveFailureBar`）；`Schedule/`（日程标签：`ScheduleTabView` 顶条 + 月历 `ScheduleMonthView`（整个自己画、可拖）+ 事项列表 `ScheduleDayList` + 详情 `ScheduleItemEditor`，`SCHEDULE-PLAN.md §4`；纯逻辑 `UniCore/Schedule/`，执行层 `App/WorkspaceManager+Schedule`，MCP `MCPTools+Schedule`，Inspector「今天」页在 `InspectorViewController+Today`）；`Web/`（网页标签 `WebDocView` 与导入入口，`WEB-DOC-PLAN.md`）；`Image/`（图片标签 `ImageTabView`：笔记目录里的图片文件整窗格显示）。
  设置窗壳 `SettingsWindowController` 在 `Sources/Settings/`（不在 `Window/`）。
- 侧栏（`Window/Sidebar/`，`SIDEBAR-DRAG-PLAN.md`）：`SidebarViewController`（`NSOutlineView` 源列表：书库 / 笔记 / 画板 / 网页 / 习题各段，多选、恰选一篇时打开它；按职责拆出 `+Cells` 每种节点一行的样子、`+Menus` 右键菜单与弹窗、`+Drag` 从 Finder 拖 PDF 进来与同一组里拖拽排序、`+QuickLook` 图片的快速查看、`+SelfTest` 自测访问口）、`SidebarNode`（`NSOutlineView` 要的引用类型节点，种类与身份来自 `SidebarTree.Kind`）、`SidebarViews`（书库一行，下载中带进度）。
  纯逻辑在 `UniCore/Sidebar/SidebarTree`（哪几段、每段哪几行、什么顺序只在这里定）与 `SidebarDiff`（一组兄弟节点怎么增删挪）；手动顺序存取 `App/WorkspaceManager+Order`，排序规则 `UniCore/Markdown/SidebarOrder`；习题一段的行与顺序只在 `UniCore/Exercise/ExerciseGroupNode.build` 一份（平板抽屉也用）。
  🔴 侧栏**按段订阅、按节点身份增量更新**（清理方案第 68 项）：新行种类加在 `SidebarTree`，增删挪用 `SidebarDiff`，别订工作区 `objectWillChange` 整棵重建。材质底上的文字一律 `labelColor`，「不可用」用系统画法（红线 4）。
  测试：`UniCoreTests/SidebarTreeTests`、`SidebarOrderTests`，界面测试 `DisabledLookTests`；自测 `sidebarSegments`、`exercise`、`import`。
- 参考窗（`REF-WINDOW-PLAN.md`）——只读地看另一本书：状态与文档持有在 `App/RefWindowModel`（覆盖层 / 独立窗口两种形态 `mode`，存本机）；覆盖层形态 `Window/Floating/RefCard`（浮在阅读区上、可折叠成气泡），独立窗口形态 `Window/RefWindowController`；页图流 `Reader/Ref/RefPageStreamView`（连续多页、滚动、缩放，仅此而已）；选书用 `Window/Panels/DocPickerController`；平板那边按 `/docmeta` 与 `/page.png` 取（`App/PadRenderService`）。
  🔴 状态一份也不落库、一个字节不上线；带页图的窗口要设 `win.colorSpace = .sRGB`（红线 5）；参考文档的页图、页尺寸、缓存键也按扫描页对齐参数（`DocSession.swift` 的 `RefDocInfo.align` / `displayKey`）。测试：界面测试 `FloatingCardGeometryTests`。
- `Sources/Settings/` — 设置窗：`SettingsWindowController`（窗口壳，全 App 一扇，分页由 `NSTabViewController` 的 `.toolbar` 样式管）+ `SettingsView`（每一页的 SwiftUI 表单，页的清单是 `SettingsTab`：通用 / 平板 / 阅读 / 服务器 / 快捷键 / Agent / 诊断）+ `MCPSettingsView`（Agent 页里的 MCP 服务）+ `ServerSettingsView`（服务器页）。
  🔴 这里是**全 App 唯一允许 SwiftUI 的地方**（红线 2）；每项必须绑 SwiftUI 自己的状态（`Binding` 包静态属性 = 点了没反应，`PITFALLS.md`）；设置键名不写字面量（lint）。测试：界面测试 `PrefsTests`；自测 `prefsFollow`。
- 网页 AI：2026-12-06 清理方案第 57 项整块删掉（原 `Window/AI/` 里的咨询面板，`archive/AI-PLAN.md`）。留下的只有库里的会话绑定（`note.kind = 1`，模型 `UniCore/Notes/AIThread`，读写在 `App/WorkspaceManager+Annotations`）：保留不删、MCP 只读，别再往回加界面。

### 阅读区、草稿纸与平板

- `Sources/Reader/` — 阅读区（AppKit，`PDF-VIEWER-REBUILD-PLAN.md` + `APPKIT-REWRITE-PLAN.md`）：`ReaderView`（主类：输入量、状态、实化页、图层池）+ 扩展 `Render`（出图调度 / 贴片 / 夜间）、`Zoom`（⌘滚轮 / 捏合 / 缩放动画 / 换基准）、`Follow`（滚动回报 + 平板跟随，`UniCore/Reader/ScrollFollower` 由 `NSView.displayLink` 驱动）、`Canvas`（画板页边）、`Marks`（坐标换算 + 标记层刷新）、`Overlay`（图钉 / 气泡 / 橡皮圈 / 提示条）、`Input`（鼠标按指针工具分派 + 键盘 + 拖放）、`TextSelect`、`Lasso`、`Actions`（批注 / 高亮 / 图片笔记 / 书签 / 草稿纸入口）、`Menus`（右键菜单与高亮气泡）、`Snip`（⌥ 拖截图：松手弹一个菜单选「问 Agent / 复制图片 / 存为图片笔记」；⌥⇧ 拖仍直接存图片笔记）；
  `ReaderScrollView`（居中 clip view + ⌘滚轮 + 翻转文档视图）、`ReaderLayers` / `PageMarksLayer`（每页图层树，全部无隐式动画）、`ReaderOverlayView`（覆盖层）、`ReaderPinView`（图钉）、`ReaderBubbleViews`（展开的笔记气泡）、`RadialMenuNSView`（环形选笔盘）、`InkRenderCG`（四种笔型的 CoreGraphics 画法）、`NightMode`（夜间模式偏好）、`EditSurface`（编辑菜单与单键的落点协议，`NSWindow.typingHasFocus` / `undoBelongsToText` 判断焦点在不在能打字的地方）、`ReaderSupportTypes`（选择 / 框选 / 批注草稿 / 菜单命令等纯数据）。
  子目录：`Pane/`（阅读窗格 `ReaderPaneController`：阅读区 + 查找条 + 笔架 + 草稿纸 + 浮层的装配与摆位，也托管笔记 / 画板 / 习题 / 日程 / 网页 / 图片等别的内容；`+Page` 整页内容的摆法；小部件 `ReaderPaneWidgets`；书签命名框 `BookmarkNameSheetController`；自建底部标签栏 2026-11-28 删除，标签 = 系统窗口标签）、`Ref/`（参考窗页流）、`Rack/`（笔架 `PenRackNSView` + 图层面板 `LayerManagerNSView`）、`Scratch/`（草稿纸 / 画板，见下条）。本机指针工具 = `AppModel.pointerTool`（textSelect/ink/lasso/snip，设备级全局，笔架切换）。
  🔴 红线 1：阅读区严禁 `PDFView`，零闪烁纪律（图层一律无隐式动画、图只替换不清空、缩放用滚动视图自带放大倍率）；🔴 「重排 + 钉回」走 `ReaderView.relayout { }`；滚动条只 `needsLayout` + `reflectScrolledClipView(_:)`，别手动 `tile()`（`PITFALLS.md`）。
  测试：界面测试 `PageMarksLayerTests`、`LiveInkBoxTests`、`AnnotationTrackTests`、`NightInvertTests`、`RotatedPageRenderTests`、`PageLayoutTests`；自测 `tiles`、`marks`、`wheelZoom`、`smoke`、`overlayPins`、`findInDoc`、`matchPulse`。
- 草稿纸与画板（`BOARD-NOTE-PLAN.md`；草稿纸需求 `REQUIREMENTS.md §1.8`）：草稿纸是盖在 PDF 之上的一张无限白纸（不改 PDF、不属于任何一页），画板是它的独立版本（工作区里一篇，与 PDF、笔记平级，可分页）。
  模型 `UniCore/Notes/ScratchPadModel`、`BoardModel`；库 `UniStore/LibraryStore+InkLayers`（`scratch_pad` 表，笔迹在 `note` kind=4）与 `+Boards`（`board_note` / `board_item` / `board_page`）；执行层 `App/WorkspaceManager+Annotations`（草稿纸）、`App/WorkspaceManager+Board`（画板）；标签 `App/DocTabModel+Board`；分页操作 `App/DocSession+BoardPages`；落墨链路与三端同步 `App/AppModel+Scratch`、画板的平板同步 `App/AppModel+Board`；题目草稿纸 `App/ExerciseScratch`（一道题一张）。
  视图 `Reader/Scratch/`：`ScratchPadNSView`（按职责拆出 `+Input` 输入、`+Selection` 框选、`+Pages` 分页、`+Images` 画板上的图）、`ScratchCanvasNSLayers`（底纹 / 页面底图 / 笔迹 / 框选装饰 / minimap）、`ScratchInkTiles`（笔迹分块位图）、`ScratchToolbarView`（工具条）、`BoardPagesPanel` + `BoardPageSizeControl`（「页面」面板与尺寸控件）。
  🔴 已落的笔迹走 `ScratchInkTiles` 分块位图——平移只挪块、不重画，新增当场补画进块、删改只重画压到的块，后台出图；别再让笔迹层每帧 `setNeedsDisplay`（2026-10-07 画板滚动卡顿的根因）。框选改数据走 `DocSession.moveScratch` 一族（与平板纸上框选同一份）。
  测试：`UniCoreTests/ScratchStoreTests`、`BoardStoreTests`、`CanvasMarginTests`，界面测试 `ScratchTilesTests`、`BoardSessionTests`、`ExerciseScratchLeaseTests`；自测 `scratchPanEmpty`、`boardBatch`。
- `Sources/Server/` — 平板的局域网服务（契约 `PROTOCOL.md`）：`LANServer`（HTTP 取页图等资源 + WebSocket 实时消息，平板连上先验 token；按需取的图由 `App/PadRenderService` 在服务队列上出）、`WireCodec`（二进制线格式编解码，与安卓 `WireCodec.kt`、测试用 `spike/wire.js` 逐字节一致）、`Pairing`（持久配对 token、配对码指纹、二维码）、`PageRenderer`（给平板的页图出图与编码，默认 JPEG）、`UDPTransport`（UDP RT 上行，纯逻辑 `UniCore/LAN/UDPReorder`，`PROTOCOL.md §6`）、
  `NetInfo` / `NetWatch`（本机全部 IPv4 + 网络变化自动重扫，平板二维码与 MCP 的地址 / `Origin` 放行表共用，`MCP-PLAN.md §23`）。平板相关的 App 一侧：`App/AppModel+PadInput`（上行输入）、`+PadPush`（推当前页、布局与视口）、`+RadialMenu`（环形选笔盘与长按，Mac 端判）、`App/PageDiskCache`（平板页图磁盘缓存）。
  🔴 改协议先改 `PROTOCOL.md`，三端字节级一致；平板笔迹以 Mac 为真源（Mac 全量回传、平板只即时画当前这一笔）；MCP 与它不共用端口和队列。
  测试：界面测试 `WireCodecTests`、`LANQueryTests`、`LANServerPortTests`（端口被占）、`PairingFingerprintTests`、`PadRenderServiceTests`、`PageDiskCacheTests`，`UniCoreTests/UDPReorderTests`，`spike/udp-client-test.js`、`spike/wire-cross-test.js`；自测 `ink`、`padMirror`、`padRequests`、`padExercise`。

### MCP、Agent 与深链

- `Sources/MCP/` + `UniCore/MCP/` — MCP 服务（给外部 Agent 用，`MCP-PLAN.md`）：协议与目录在 `UniCore/MCP/`（`MCPModels` 边界类型与入参读取、`MCPHTTP` 最小 HTTP、`MCPProtocol` JSON-RPC 与会话、`MCPCatalog` 工具注册表（「跟随 Agent」请求头 `x-unireader-agent` 在这里统一拦，`AgentFollow`）、`MCPGuidance` 给模型的说明、`MCPSchemaCheck` 结果逐键对 `outputSchema` 校验、`MCPMarkdownText` 笔记的读与局部改、`MCPStats`），
  App 这边 `MCPServer`（`NWListener`，与 `LANServer` **不共用端口和队列**）+ `MCPFacade`（🔴 **唯一**碰 App 活状态的地方，`@MainActor`，只拼 DTO；按主题拆出 `+View` / `+Annotations` / `+Board` / `+Exercises` / `+Links` / `+Markdown` / `+Search`）+ 离主线程读 PDF 的 `App/DocReader`（私有 `PDFDocument`，`session.pdf` 不出主线程）+ `MCPTools*`（工具目录，按批 / 主题分文件）+ `MCPResources`（资源 = 调同名工具）+ 出图 `MCPBoardRender` / `MCPPageMarks` / `ExerciseInkRender`。
  页码对外 1 起、对内 0 起，**换算只在 `PageNo`**。🔴 写入按「文档开没开」分两条路（开着只改 `DocSession` 数组、直接写库会被对账删掉，见 `MCPFacade.AnnotationTarget`）。设置页在 `Settings/MCPSettingsView.swift`。
  测试：`UniCoreTests/MCPProtocolTests` / `MCPArgsTests` / `MCPCatalogFollowTests` / `MCPLargeResponseTests` / `MCPFieldsTests` / `MCPGuidanceTests` / `MCPSchemaCheckTests` / `MCPMarkdownTextTests` / `WorkspaceStatsTests`，界面测试 `MCPServerTests`、`MCPWorkspaceLookupTests`、`GraphToolTests`、`DocReaderPickTests`；自测 `mcpSchemas`、`mcpReadSchemas`、`mcpImport`、`mcpUpdateAnnotations`、`mcpArgs`。
- Agent 面板（`ACP-AGENT-PLAN.md`）：`Sources/Agent/` 是模型——`AgentConnection`（一个工作目录一个 ACP 子进程，swift-acp 的 `Client`；启动哪个 Agent 在 `AgentConfig`，首批 Kimi）+ `AgentChat`（一段对话，**不落库**；例外是用户点「保存上下文」时 Agent 写的交接摘要 `agent_context`，以及 Agent 记下的记忆 `agent_memory` 与每轮对话记录 `agent_turn`）+ `AgentTranscript`（纯函数：`session/update` 拼条目、回放时剔上下文块）+ `AgentPanelModel`（总开关 / 进程池 / 对话表，按工作区记，`chats(in:cwd:)`；习题「让 Agent 批改」走 `prepare`）+ `AgentChatModels` / `AgentToolText` / `AgentImageFile` / `AgentMention+Workspace`。
  纯逻辑在 `UniCore/Agent/`（上下文 `AgentContextText`、记忆 `AgentMemoryText`、`@` 提及 `AgentMention`、发出去的上下文 `AgentSentContext`、斜杠命令 `AgentCommand`、占用 `AgentUsage`、粘贴 `AgentPaste`）。执行层 `App/WorkspaceManager+AgentContext` / `+AgentMemory`，MCP `MCPTools+AgentContext` / `+Memory`，管理窗 `Window/Sheets/AgentContextsSheet` / `AgentMemoriesSheet`。
  界面 `Window/AI/`，**只住在 Inspector 的「Agent」页**（`InspectorViewController+Agent`；外壳 `AgentChatsView` 一段并行对话一格，里面是 `AgentChatNSView`）：对话记录 `AgentTranscriptView`（增量重排、分段建视图、钉住条目、贴底摘顶 `trimTop`、滚出视口停下 1 秒后释放排版缓存 `schedulePurge`）、条目 `AgentItemViews` / `AgentRowView`（🔴 按 frame 摆、不进约束引擎，条目里别套 `NSStackView`）/ `AgentDisclosureView` / `AgentToolOutputView` / `AgentPlanView`（按 frame 摆、就地更新）、用户消息 `AgentUserMessageView`、输入区 `AgentComposerView` + `@` 候选 `AgentMentionPopup` + 占用 `AgentUsageView` + 排队 `AgentQueueView`、权限请求 `AgentPermissionCardsView`、标题行 `InlinePanelHeaderView` 与菜单 `AgentMenus`、看图 `AgentImageThumbView` / `AgentImageViewer`。
  回复与思考的正文（以及习题、日程说明）走 `Markdown/StaticMarkdownView`（引擎包的只读视图 `MarkdownStaticView`，正文右键接「复制表格 / 复制代码 / 复制全文」）——🔴 **流式碎片只就地换文字、不重建视图**，且按 80ms 并成一次。🔴 `@` 只附 `resource_link`（名字 + 位置），**不带文件内容**；斜杠命令只发那一块文字、不带上下文块；占用只显示 Agent 推的 `usage_update`、不自己估。
  测试：`UniCoreTests/AgentContextTests` / `AgentMemoryTests` / `AgentMentionTests` / `AgentSentContextTests` / `AgentUsageTests`，界面测试 `AgentTranscriptTests` / `AgentToolOutputTests` / `AgentPermissionCardsTests` / `AgentPlanViewTests` / `AgentQueueViewTests` / `AgentUserBubbleTests` / `AgentMentionCellTests` / `AgentFlatRowTests`。坑见 `PITFALLS.md`「Agent 面板」。
- `unireader://` 链接（`URL-SCHEME-PLAN.md`）：`UniCore/Support/DeepLink`（纯 Foundation 的解析 / 生成，`DeepLinkTests`）+ `App/DeepLinkRouter`（找工作区 → 开窗 → 开文档 → 跳位置 → 文字 / 图片笔记交给 `DocSession.revealNote`（`PendingEvent`）展开气泡）+ 拼链接只有 `App/WorkspaceManager+DeepLink` 一份（复制链接、补全、MCP、Agent 上下文、网页查询共用，界面测试 `DeepLinkBuilderTests`）；入口 `AppDelegate.application(_:open:)` 按类型分流、冷启动缓冲 `pendingDeepLinkURL`。
  🔴 **「让某样东西显示出来」只有 `AppDelegate.show(_:in:window:activate:)` 一份**（MCP `open_*` 与链接共用），别在任何一边另写找标签 / 挑窗口的规则。自测 `padRequests`（含链接展开笔记气泡）。
- ~~`web/`~~ — 平板网页采集页，2026-10-30 删除（用户定：App 不带网页，网页由独立服务器提供）。线格式的 JS 编解码器挪到 `spike/wire.js`，只给 node 测试用。

### Markdown 笔记、搜索与其余功能

- `Sources/Markdown/` — Markdown 引擎包（自家 markdown-engine-native，Swift 模块 `MarkdownEngineNative`，2026-12-02 起；
  怎么引用见 `BUILD-DETAILS.md`「markdown-engine-native」）在 UniReader 这边的接法。视图都是包里的（纯 AppKit）：
  编辑 `MarkdownEditorView`（整页笔记 `Window/Markdown/MarkdownDocView`、批注编辑框 `MarkdownEditorHost`），只读 `MarkdownStaticView`
  （气泡 `Reader/ReaderBubbleViews` 的 `BubbleMarkdown`、Agent / 习题 / 日程 `StaticMarkdownView`）。这里的文件：
  `MarkdownLook.swift` = 外观（系统颜色、气泡纸白钉死、批注小尺度标题与列表缩进、阅读背景）、菜单文字走 App 的本地化；焦点判断已挪到 `Reader/EditSurface`（编辑区不是 `NSText`，用 `NSWindow.typingHasFocus`）；
  `MarkdownNoteEditor.swift` = 编辑框字号、打开弹窗把光标放进去；`StaticMarkdownView.swift` = 只读正文；
  `WorkspaceWikiIndex.swift` = `[[…]]` 在不在 / 显示什么（`wikiInfo`，书页显示 `p.N`）、点了解析成 `LinkTarget` 直接交给打开它的地方（`NoteMarkdownLinks.openNoteLink`，规则在 `UniCore/Markdown/NoteLinkClick`）、
  附件文件（`fileURL`）；同文件的 `NoteMarkdownLinks` = 图片找法（先笔记目录再附件）与点链接。
  🔴 **一个工作区一个**（`WorkspaceManager.wiki`，`refreshNotes()` 里换快照，换了经 `changes` 让开着的编辑区 / 气泡重问）——
  名字只在自己工作区里有意义，做成全局单例会把 A 工作区的 `[[极限]]` 连到 B 工作区同名那篇去；
  `FencedBlocks.swift` = ```grapher / ```anim 的自定义块（`NoteCustomBlocks`：报高度、编辑区盖可操作视图、只读处画静态图），具体块在 `GrapherBlocks.swift` / `AnimBlocks.swift`，折叠在 `FoldableBlockView.swift`（状态 `UniCore/Markdown/FencedBlockFold`），静态图缓存 `SnapshotCache.swift`；
  `LatexCheck.swift` = MCP 写入后检查公式（`MDEngine.mathError`）。表格右键菜单、代码着色、frontmatter 属性面板都在引擎包里。
  测试：界面测试 `NoteMarkdownTests`、`NoteReadingBackgroundTests`、`NoteLinkOpenTests`、`BlockPictureScaleTests`、`FoldableBlockViewTests`、`SnapshotCacheTests`、`SampleSheetsTests`。
- `Sources/Anim/` + `UniAnim` 模块 — 笔记里 ```anim 分步演示块（`ANIM-BLOCK-PLAN.md`；解析 / 套件 / 执行 / 布局在 `Packages/UniReaderKit/Sources/UniAnim/`，App 里只留画图的 `AnimPainter` 与编辑区视图 `AnimBlockView`）：`AnimText`（解析 + 写法全文 `AnimReference`）→ 套件展开 `AnimKits` ~ `AnimKits7`（`kit` 行在解析前展开成普通 anim 文字）→ `AnimEngine`（文件 `AnimEngine.swift`，原 `AnimState.swift`；逐步状态，纯函数；结构类元素在 `AnimStructures` / `AnimBTree`）→ `AnimLayout` / `AnimLayout+Structures`（物件 + 稳定 id）→ `AnimPainter`（按 id 插值绘制、`AnimSnapshot` 出图）；`AnimBlockView` 是编辑区里的实时视图。
  `UniAnim` 只依赖 Foundation / CoreText，模块测试 `AnimTests` / `AnimArgsTests` + 跨端向量 `AnimVectorsTests`（改了解析 / 套件 / 执行要 `UNIREADER_WRITE_VECTORS=1` 重生成 `spike/anim-vectors.txt`，并让安卓 `AnimVectorsTest` 过），出图目检 `SampleSheetsTests.testAnimExamples`（界面测试）。编辑区的接入（引擎包的自定义块 `NoteCustomBlocks` / `AnimBlockProvider`）在 `Sources/Markdown/FencedBlocks.swift` 与 `AnimBlocks.swift`，与 grapher 块共用。
- Markdown 笔记（`MARKDOWN-NOTES-PLAN.md`）：纯逻辑在 `UniCore/Markdown/` —— `NoteTree`（`NoteRoot` 两种源 /
  `NoteRef` = 源+相对路径 = **笔记的身份** / `NoteFolder` 多级树 / `NoteIndex` 按名字解析，含 frontmatter 别名）+
  `MarkdownLink`（**只扫描不改写**：保护区、`[[…]]` 目标名、图片引用、frontmatter 别名）+ `MarkdownScan`（逐行分块）+ `MarkdownOutline`（标题目录）+
  `MarkdownImport`（路径与文件工具 + 整目录复制 + 原子写入）。执行层 `App/WorkspaceManager+Markdown`
  （源管理 / 扫描与库对账 / 读写）+ `+NoteEdit`（新建 / 改名 / 挪目录（联动改链接，`Window/Markdown/NoteRelink`）/ 删除）+ `+NoteImport`（导入）；外部编辑器改了文件由 `App/NoteFileWatcher` 发现。
  测试 `UniCoreTests/MarkdownLinkTests`、`MarkdownScanTests`、`MarkdownOutlineTests`、`NoteAliasIndexTests`、`MarkdownAtomicWriteTests`，界面测试 `NoteAliasTests`、`MarkdownSaveFailureTests`；自测 `mdEmbed`、`sharedTabKeepsUnsaved`。
- Markdown 笔记的界面：标签里开一篇 = `TabContent.markdown(NoteRef)`（与 PDF 等互斥，所有按 PDF 记账的地方看到的就是没开 PDF）；
  窗格里的 `MarkdownDocView`（`Sources/Window/Markdown/`）装引擎包的 `MarkdownEditorView`，**自动保存三条**：
  停手 0.8 秒 / 视图离开窗口 / App 退出（`Window/Common/AutosaveScheduler`）；没存上时窗格顶上一条 `SaveFailureBar` +「重试」。存正文**刻意不调 `refreshNotes()`**（打字时每 0.8 秒重扫一遍目录
  + 侧栏整棵树重建，代价完全不对等）。侧栏里是 `SidebarTree.Kind` 的 `md` / `noteFolder` / `noteSection` 等几种，
  选中键 `TabContent.rowID`（`"md:"+NoteRef.key`，与 PDF 的 `docID` 区分开）。平板阅读笔记走 `App/AppModel+MarkdownPad`。
- 习题（`EXERCISE-PLAN.md`，schema v20 / v21 / v22）：纯逻辑 `UniCore/Exercise/`（模型与 payload 编解码 / 判题 `ExerciseModel`，导入校验与规整 / 去重 `ExerciseImport`，MCP 改题的合并 `ExercisePatch`，
  作答内容 `ExerciseResponse`，章节 `ExerciseChapter`，范围与筛选 `ExerciseScope`，侧栏的数 `ExerciseSummary`，分组 `ExerciseGroupNode`，给人看的文字 `Exercise+Display`，平板线上的一项 `ExerciseWire`，只依赖 Foundation）+ 执行层 `App/WorkspaceManager+Exercise`（**唯一**写路径：MCP 与练习界面都走它，
  写完 `exerciseRevision` 加一通知开着的习题标签；习题不进 `DocSession`，所以没有「文档开没开」两条路）。
  标签：`TabContent.exercises(scope)`（选中键 `scope.rowID`）；
  窗格 `ReaderPaneController` 托管 `Window/Exercise/ExerciseTabView`（练习 `ExercisePracticeView`（排版 `+Layout`、选项 `ExerciseOptionRow`）/ 列表
  `ExerciseListView`，练到哪了在 `ExerciseDeck.shared` 里，切标签拆掉重建不丢；`ExerciseDeck` 在 `UniCore/Exercise/`，对工作区只认 `ExerciseWorkspace` 协议，
  模块测试 `ExerciseDeckTests` 用假工作区，改题目本身的几个转发在 App 的 `ExerciseDeck+Workspace`）；「原题」现渲 `App/ExerciseOriginal`（自己一份
  `PDFDocument` + 串行队列，传 `pageAlign`；跨页的题几段拼一张，段落规则 `Exercise.originalSlices`，`EXERCISE-PLAN.md §26`）。
  Agent / 链接带用户到某一道题：`AppDelegate.showExercises` + `ExerciseDeck.present`（§27），MCP `open_exercises` / `render_exercise`，`ex=` 链接。MCP `MCPTools+Exercises` / `+ExerciseGrading` / `MCPFacade+Exercises`。
  🔴 错题本规则（用户定）：答错进（库里与作答同一个事务），**只能手动移出**，答对不动它；答案变了重判作答，判错照样进。
  章节 `exercise.chapter`（目录路径，`ExerciseChapter.path` 按页查 PDF 自带目录、不用书签；侧栏章节树 `ExerciseChapterTree`
  按最早页码排；手动设章节 `Window/Exercise/ExerciseChapterPicker`）、书上的作答（`exercise_attempt.source = mark`，每题至多一条）、
  顶栏筛选 `ExerciseFilter`：`all` / `unanswered`（「只看没做过」）/ `lastWrong`（= 4，「重做上次做错的」，挑题规则 `Exercise.lastResultWrong`，开 = `ExerciseDeck.startLastWrongRound` 重挑一轮、以前的作答不显示）；「哪一组题」都在侧栏选，错题本、收藏都按书 → 章展开（`EXERCISE-PLAN.md §9.5`）。
  **填空 / 主观题**（v21，`EXERCISE-PLAN.md §11`）：作答内容 `ExerciseResponse`（`answer` 列 + `ink` 列）、谁判的 `ExerciseJudge`（`exercise_attempt.judged_by`，后判的为准）；填空程序判只判对、不判错（`Exercise.autoJudge`）。
  练习页里选项那块换成 `Window/Exercise/ExerciseFreeAnswerView`（填空的输入框、交卷后的作答；主观题没交时编辑区浮在练习页上 `ExerciseAnswerCard`，`EXERCISE-PLAN.md §36`；手写演算走每题草稿纸 `ExerciseScratchPane`，`EXERCISE-PLAN.md §29`；老手写的出图 `MCP/ExerciseInkRender`
  给 MCP 和「让 Agent 批改」共用），没交的输入存本机 `ExerciseDraftStore`（`EXERCISE-PLAN.md §35`）；「让 Agent 批改」走 `AgentPanelModel.prepare`
  （输入框放一句话 + 隐藏上下文 `AgentChat.contextNotes`）。MCP 多 `list_exercise_attempts` / `render_exercise_answer` /
  `grade_exercise_attempts`。🔴 重判只动 `judged_by = ''` 的作答。`render_page include_marks` 在 `MCP/MCPPageMarks`。
  **题目笔记 + 重做上次做错的**（v22，`EXERCISE-PLAN.md §12`）：`exercise.note`（用户状态，`upsertExercise` 不碰，只经
  `setExerciseNote` 写）；练习页判完后解析下面一块 `Window/Exercise/ExerciseNoteView`（边写边存，换题 / 切标签先存）。
  其余界面件：复制 `ExerciseCopy`、原题区域 `ExerciseRegionPicker`、标签 `ExerciseTagEditor`、清除做题记录 `ExerciseRecordClear`（先问、再归档后清）。
  **平板同步**（模式2，`EXERCISE-PLAN.md §10.4`，`PROTOCOL.md §4.9`）：`App/AppModel+Exercise`——平板开一组题 = 用 Mac 上
  同一份 `ExerciseDeck`（`exOpen` 记在 `AppModel.padExercise`），`ExerciseDeck.changes`（带 `origin` mac / pad、`change` index / content）
  推给平板；平板改的由开着同一组的 `ExerciseTabView` 据它重画。`DocSession.exerciseScopeKey` 让 `boards.kind = 3`；
  原题图 `/exercise.png` 走 `ExerciseOriginal.jpeg`（同一条渲染队列）。离线副本：两张表进 `MirrorFp.specs`，
  `MirrorApply.livingExercises` 挡孤儿作答；删 PDF 不删题（`EXERCISE-PLAN.md §33`）。
  测试：`UniCoreTests/ExerciseTests` / `ExerciseDeckTests` / `ExerciseScopeTests` / `ExercisePatchTests` / `ExerciseWireTests` / `ExerciseDisplayTests` / `ExerciseDraftStoreTests` / `ExercisePayloadEncodingTests`，`UniStoreTests/DetachedExerciseMergeTests`，界面测试 `ExerciseFreeAnswerTests` / `ExerciseNoteTests` / `ExercisePracticeTests` / `ExerciseOriginalKeyTests` / `QuestionCardLayoutTests`；自测 `exercise`、`padExercise`、`mcpImport`。
- OCR 引擎与后端：设置 › 阅读 三选一，取值归 `App/OCRBackend`（`"off"` / `"paddle"` / `"local"`，键 `PaddleOCR.engineKey`）——**新增引擎只改这里加一个 case + Picker 加一行**，各处问 `OCRBackend.current`，别再比 `"paddle"` 字面量。两个后端的接口是同一套 PP-OCRv6 异步 job，提交/轮询/解析都在 `App/PaddleOCR`（`Config` 装全部差异：endpoint、key、缓存标识、`optionalPayload`、单请求超时、轮询间隔与总预算、结果地址跟不跟服务端回的绝对 URL、连不上的提示语）；本机服务的参数在 `App/LocalOCR`（免 key、地址可改、`/healthz` 健康检查、仓库 `github.com/xVanTuring/ocr-services` 在设置页与 OCR 面板都挂成可点链接）。落库的 JSON 形态在 `App/OCR`，行的分组在 `App/OCRFlow`，读缓存与订结果在 `App/DocSession+OCR`；**识别本身归工作区的后台 OCR `App/OCRJobs`**（`ws.ocrJobs`，2026-12-11 起：排队、每本书自己一份 `PDFDocument` 出图、调接口、落库，标签关了照跑，工作区关库时停；阅读区看到的页插队、「OCR 全部页」排队尾；右键两项在 `Window/OCRMenuItems`，侧栏 PDF 行与阅读区共用；MCP `run_ocr` 也走它、书不用开着；界面测试 `OCRJobsTests`）。🔴 **缓存标识按引擎分开**（`paddle-ppocrv6-w` / `local-ppocrv6-w`）：两边结果不一样（含单字框），混用同一个 provider 会让缓存里的结果来源不明、还会互相覆盖；换引擎 = 旧缓存读不着、按需重跑（旧行留在表里）。`"off"` 按云端标识读，库里已有结果仍可用。测试 `spike/ocr-local-test.swift`（离线 + 假服务 `spike/ocr-stub-server.py` 验异步语义 + 真服务验字段契约），界面测试 `OCRParseTests`（原 `spike/ocr-parse-test.swift`）守 JSONL 解析；库那一侧 `UniStoreTests/OCRStoreTests`。
- ⌘F 全文搜索（`App/TextSearch` + `App/DocSession+Search`，界面测试 `TextSearchTests`（原 `spike/text-search-test.swift`）；浮窗 `Window/Floating/SearchResultsCard`，离屏测试 `SearchResultsCardTests`；命中 `UniCore/Reader/TextMatch`）：OCR 开着时搜**库里整本书**的 OCR 页（`allOCRPayloads` 读一次，按同一套 `OCRWatermark.mask` 滤水印，内存里的 `ocrRuns` 只补刚识别完的页）+ PDF 自带文字层，已有 OCR 命中的页不报原生命中（同 MCP `search_text`）。全部在 `TextSearch.queue` 上跑，语料（独立 `PDFDocument` + 解好的 OCR 与索引）挂在 `DocSession.searchCorpus`，搜索框清空 / 换文档就丢。🔴 别回到「只搜 `ocrRuns`」——它只装着最近翻过的页（2026-10-19 用户报「搜索没有全文去搜」的根因）。自测 `findInDoc`。
- OCR 文本层：消费方（选择/复制/⌘A/分组/调试上色）一律走 `DocSession.ocrVisibleRuns(page:)`——它已滤掉扫描件的平铺水印块（`UniCore/OCR/OCRWatermark`，几何 + 跨页重复判定，不认具体文字）；`ocrRuns` 是真源，只给落库与建指纹用，**别直接消费**（`ocrGroups` 的下标是按可见行算的，混用即错位）。测试 `UniCoreTests/OCRWatermarkTests`、`OCRTextSelectTests`、`OCRLinesTests`。
- 扫描页对齐（`SCAN-ALIGN-PLAN.md`）：纯逻辑 `App/ScanAlign`（变换 / 参数表 / 测量 / 定中心，界面测试 `ScanAlignTests`；真 PDF 出对比图用 `spike/scan-align-real.swift`）+ `App/ScanAlignRunner`（多份 `PDFDocument` 并行测全书）+ 开关与确认 `App/DocTabModel+ScanAlign`。🔴 **「页面」在开着对齐时就是对齐后的那张**：`PageBitmap.displaySize/render/renderTile` 的 `align` 参数**刻意不给默认值**，新增出图口必须传 `session.pageAlign(i)`（漏一处就是那一处的页图和笔迹对不上）；页图缓存键 / 阅读区 `.id` / 平板 `layout.v` 一律用 `DocSession.displayKey`，别用 `contentHash`；与 PDF 原生页坐标互转（选字 / 搜索 / 目录）走 `PageGeometry` 带 `align` 的重载。开关切换 = 清这份内容的 OCR + 整篇重载（`DocTabModel.applyScanAlign`）；库里存在 `page_align`（`UniStore/LibraryStore+ContentCaches`），离线副本 `MirrorAlignTests`。
- 扫描页增强（2026-09-23 加，**只在出图时处理、不改 PDF**）：`App/ScanEnhance`（参数 + Core Image 滤镜链：降噪 → 估纸色 → 原图÷纸色 → 软色阶 → 轻锐化 / 去色，可选 2 倍超采样）+ `PageBitmap.renderEnhanced/renderTileEnhanced`（贴片外扩 `marginPt` 再裁回，防接缝）。开关**按内容哈希记在本机 UserDefaults**（「视图 › 增强扫描页」，不进库、不同步），参数在设置 ›「阅读」。缓存键在页号后插 `#e<参数签名>`（`PageRenderEngine` 的 `enhance`），**不动 `displayKey`**。🔴 本版**只作用于阅读区**（`ReaderView`）；参考窗 / 缩略图 / 草稿纸 / 平板 / MCP / OCR 仍是原图。参数一变屏幕上的旧图记进 `staleImages/staleTiles`，只替换不清空。🔴 **软色阶不能改回硬切**（`(x-lo)/(hi-lo)` 那种）：用户实测嫌颗粒感，根因就是字边灰度被切成非黑即白。样张 + 贴片一致性检查 `spike/scan-enhance-look.swift`；取舍与调研见 `SCAN-ENHANCE-PLAN.md`。
- `Sources/Search/` — 全工作区搜索（`SEARCH-PLAN.md`）：🔴 **打开索引一律走 `SearchService`**（`index(for:refreshInBackground:)` / `openIndex(for:)`，设置页的预热 / 重建 / 状态也在它上面；别再自己拼 `SearchSources.indexID` + `SearchIndex.shared`）；`UniCore/Search/SearchIndex`（索引库，放 `~/Library/Application Support/UniReader/SearchIndex/<workspace_id>.sqlite`，派生数据、不进 `library.sqlite`、不同步）、
  `SearchSources`（要进索引的清单，书的位置与指纹第一次用时才查）、`UniCore/Search/SearchText`（归一化 / 切段 / 打分，只依赖 Foundation，测试 `UniCoreTests/SearchTests`；🔴 改切块要与安卓同步，`SEMANTIC-SYNC-PLAN.md`）、
  `UniCore/Search/Embedding` / `LocalEmbedding`（语义向量：本机 MLX 模型或 OpenAI 兼容接口）、`SemanticSearchSettings`、`KnowledgeGraph`（知识关联的读取，`KNOWLEDGE-LINKS-PLAN.md §4`；链接记在索引的 `edge` 表）。
  「查看索引内容」窗口在 `Window/SearchIndexWindow.swift`；块向量经服务器同步的 App 一侧在 `UniSyncClient/ServerVectorSync`、线格式 `UniSync/SyncVecWire`。界面测试 `SearchServiceTests`；自测 `search`。
- 网页（静态 HTML 课件，`WEB-DOC-PLAN.md`）：文件层 `UniStore/WebAssets`（`Web/<sha256>`）、库 `UniStore/LibraryStore+WebDocs`、取文件 `App/WebDocFiles`、本机浏览器服务 `App/WebDocLocalServer`（只听 127.0.0.1）、
  桥接脚本 `UniCore/WebDoc/WebBridgeScript`、执行层 `App/WorkspaceManager+Web` / `+WebQuery`、界面 `Window/Web/`、MCP `MCPTools+Web`。测试 `UniCoreTests/WebDocTests`，界面测试 `WebScrollTests`、`MainThreadIOTests`。
- 自建目录与回顾点（`TOC-REVIEW-PLAN.md`）：`UniCore/Notes/CustomTOC`、`UniCore/Notes/TOCMerge`、`UniCore/Notes/ReviewMark`、`Window/TOCReviewActions`、`Window/Sheets/TOCReviewSheets`、`App/WorkspaceManager+TOCReview`、MCP `MCPTools+TOCReview`、Inspector 回顾分区 `InspectorViewController+Reviews`。测试 `UniCoreTests/TOCReviewTests`、`TOCMergeTests`。
- 知识关联 `UniCore/Markdown/KnowledgeLinks`（只从正文链接认关系，`KNOWLEDGE-LINKS-PLAN.md`）+ 读取 `Search/KnowledgeGraph` + Inspector「关联」页 `InspectorViewController+Links` + MCP `MCPTools+Links` / `MCPFacade+Links`（测试 `UniCoreTests/KnowledgeLinksTests`）；
  统计 `UniStore/StatsStore` + `UniCore/MCP/MCPStats`（MCP `workspace_stats`，`MCP-PLAN.md §38`，测试 `UniCoreTests/WorkspaceStatsTests`）。
- `Sources/Support/` — `Keychain`（本机密钥唯一下落）、`Probe`（自测计数器，见下条）、`CancelFlag`（跨线程的「别做了」标记）、`FlippedView`（从上往下排的空视图）。本地化 `L()`、卷判断 `VolumeScope` 已挪进 `UniCore/Support/`；进程内存汇总在 `App/MemoryDiag`。
  内容哈希（SHA-256）只有一份：`UniStore` 的 `ContentHash`；PDF 指纹的本机缓存 `UniStore/FileHashCache`（原 `Sources/Services/FileHasher`，2026-12-05 并入）。

### 测试设施

- 自测与 `Probe`（`SELFTEST.md`）：自测模式只在 Debug 包里有（`Sources/SelfTest/`，`#if DEBUG`）。`SelfTest`（启动参数、跑用例的循环、看门狗）、`SelfTestCase`（全部用例的键与标题，**键的唯一清单**；会关工作区的排到最后）、`SelfTestContext`（共用现场：200 页的 PDF 开在一扇窗口里，以及共用动作）、`SelfTestReport`（`progress.log` / `report.txt` / `done`）、`Fixtures`（测试数据）、`SeededRandom`（带种子的随机数，`--seed` 照报告重跑同一遍）、`TestHost`（界面测试把测试包注入 App 跑时的宿主模式）；用例按主题在 `Cases/`（笔迹 / 面板 / 阅读区 / 落库 / 别的标签 / MCP / 编辑菜单 / 平板镜像 / 需求核对），量具在 `Probes/`（收笔交接 `HandoffWatch`、主线程忙闲 `MainBusyMeter`、runloop 观察者 `RunLoopTurnObserver`）。
  计数器 `Support/Probe.swift`：在热路径上记「发生了几次 / 花了多少微秒」，测试前后各取一次；平时 `enabled` 恒为假、第一行就返回；键是同文件的 `ProbeKey`，埋点与检查共用（删了埋点而枚举还在由 lint 的 `probe-keys` 查出来）。
  改它要注意：🔴 每项用例自己收拾现场（开的标签关掉、改的倍率摆回、加的数据删掉），跑完由 `SelfTest` 对比现场；自测与界面测试都用另起包名的副本 + 临时家目录、不动鼠标、不碰用户开着的 UniReader，把窗口拿到前面一律经 `AppFront`（不抢前台）；锁屏时图层类用例会挂（先查锁屏再改代码）。
  怎么跑：`bash scripts/selftest.sh`（约 2 分钟，`--seed` 重跑），界面测试 `bash scripts/uitest.sh`（🔴 别在 Xcode 里直接 ⌘U），全部检查 `bash scripts/check.sh`。测试：界面测试 `SelfTestPartsTests`、`TestHostTests`、`AppFrontTests`。

各条对应的界面/滚动类「关键坑」全文在 `docs/agents/PITFALLS.md`。

## 按目录的文件清单

覆盖 `Sources/**/*.swift` 与 `Packages/UniReaderKit/Sources/**/*.swift` 的每一个文件，一行一个。「一句话」取自文件头注释；「方案文档」指 `docs/` 下；「测试」列模块测试（`<模块>Tests/<名字>`，在 `Packages/UniReaderKit/Tests/` 下）、界面测试（`UniReaderTests/<名字>`，在 `Tests/UniReaderTests/` 下）、自测键（`SelfTestCase.swift`）与 spike 脚本，没有写「—」。新增 / 删除 / 改名源文件时同步改这张表。

### `Packages/UniReaderKit/Sources/UniAnim/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniAnim/AnimBTree.swift` | B 树 / B+ 树元素 `btree`（`ANIM-BLOCK-PLAN.md §17`）：状态与动作。 | ANIM-BLOCK-PLAN.md §17 | `UniAnimTests/AnimTests` |
| `Packages/UniReaderKit/Sources/UniAnim/AnimEngine.swift` | 分步演示的状态：第 k 步的画面 = 初始状态依次执行第 1…k 步的动作（纯函数，`ANIM-BLOCK-PLAN.md §2`）。 | ANIM-BLOCK-PLAN.md §2 | `UniAnimTests/AnimTests`、`UniAnimTests/AnimVectorsTests` |
| `Packages/UniReaderKit/Sources/UniAnim/AnimKits.swift` | 套件（A3，`ANIM-BLOCK-PLAN.md §3.6`）：一行 `kit 名字 参数…` 由引擎推演出整套步骤，结果按算法算出来、保证正确。 | ANIM-BLOCK-PLAN.md §3.6 | `UniAnimTests/AnimArgsTests`、`UniAnimTests/AnimTests`、`UniAnimTests/AnimVectorsTests` |
| `Packages/UniReaderKit/Sources/UniAnim/AnimKits2.swift` | 套件第二批（2026-11-14，`ANIM-BLOCK-PLAN.md §12`）：408 四门课常考的推演题。 | ANIM-BLOCK-PLAN.md §12 | `UniAnimTests/AnimTests`、`UniAnimTests/AnimVectorsTests` |
| `Packages/UniReaderKit/Sources/UniAnim/AnimKits3.swift` | 套件第三批（2026-11-14，`ANIM-BLOCK-PLAN.md §13`）：组成原理「定点数的乘除运算」。 | ANIM-BLOCK-PLAN.md §13 | `UniAnimTests/AnimTests`、`UniAnimTests/AnimVectorsTests` |
| `Packages/UniReaderKit/Sources/UniAnim/AnimKits4.swift` | 套件第四批（2026-11-17，`ANIM-BLOCK-PLAN.md §14`）：计算机网络的首部与分组。 | ANIM-BLOCK-PLAN.md §14 | `UniAnimTests/AnimTests`、`UniAnimTests/AnimVectorsTests` |
| `Packages/UniReaderKit/Sources/UniAnim/AnimKits5.swift` | 套件第五批（2026-11-17，`ANIM-BLOCK-PLAN.md §15`）：IP 地址分类与 CIDR。 | ANIM-BLOCK-PLAN.md §15 | `UniAnimTests/AnimTests`、`UniAnimTests/AnimVectorsTests` |
| `Packages/UniReaderKit/Sources/UniAnim/AnimKits6.swift` | 套件第六批（2026-11-30，`ANIM-BLOCK-PLAN.md §16`）：会旋转的查找树。 | ANIM-BLOCK-PLAN.md §16 | `UniAnimTests/AnimTests`、`UniAnimTests/AnimVectorsTests` |
| `Packages/UniReaderKit/Sources/UniAnim/AnimKits7.swift` | 套件第七批（2026-12-01，`ANIM-BLOCK-PLAN.md §17`）：B 树 / B+ 树。 | ANIM-BLOCK-PLAN.md §17 | `UniAnimTests/AnimTests`、`UniAnimTests/AnimVectorsTests` |
| `Packages/UniReaderKit/Sources/UniAnim/AnimLayout+Structures.swift` | A2 结构的布局（`ANIM-BLOCK-PLAN.md §3.2`）：链表、树、图、二维表，以及指针。 | ANIM-BLOCK-PLAN.md §3.2 | `UniAnimTests/AnimTests` |
| `Packages/UniReaderKit/Sources/UniAnim/AnimLayout.swift` | 分步演示的布局：状态 + 画布宽 → 一帧里要画的物件（框、字、线、叉）。 | ANIM-BLOCK-PLAN.md | `UniAnimTests/AnimTests` |
| `Packages/UniReaderKit/Sources/UniAnim/AnimReference.swift` | ```anim 块的写法全文（MCP `get_anim_reference` 原样给 Agent；`ANIM-BLOCK-PLAN.md §3` 以它为准）。 | ANIM-BLOCK-PLAN.md §3 | `UniAnimTests/AnimTests` |
| `Packages/UniReaderKit/Sources/UniAnim/AnimStructures.swift` | A2 的几种结构（`ANIM-BLOCK-PLAN.md §3.2`）：链表、树、图、指针、二维表的状态与动作。 | ANIM-BLOCK-PLAN.md §3.2 | `UniAnimTests/AnimTests` |
| `Packages/UniReaderKit/Sources/UniAnim/AnimText.swift` | 笔记里 ```anim 分步演示块的文字 → 场景描述（方案 `ANIM-BLOCK-PLAN.md`）。 | ANIM-BLOCK-PLAN.md | `UniAnimTests/AnimTests`、`UniAnimTests/AnimVectorsTests` |

### `Packages/UniReaderKit/Sources/UniCore/Agent/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/Agent/AgentCommand.swift` | Agent 报上来的一条斜杠命令（ACP `available_commands_update`）。 | ACP-AGENT-PLAN.md | `UniCoreTests/AgentUsageTests` |
| `Packages/UniReaderKit/Sources/UniCore/Agent/AgentContextText.swift` | Agent 上下文（`ACP-AGENT-PLAN.md §12`）里的几段文字：让 Agent 写交接摘要的说明、从回复里取标题与正文、带进新对话时给 Agent 看的那一块。 | ACP-AGENT-PLAN.md §12 | `UniCoreTests/AgentContextTests` |
| `Packages/UniReaderKit/Sources/UniCore/Agent/AgentMemoryText.swift` | Agent 记忆与对话记录的纯逻辑（`ACP-AGENT-PLAN.md §21–22`）：记忆的标题、随每段新对话第一句话带上的「工作区记忆」块、对话的标题。 | ACP-AGENT-PLAN.md §21–22 | `UniCoreTests/AgentMemoryTests` |
| `Packages/UniReaderKit/Sources/UniCore/Agent/AgentMention.swift` | 输入框里 `@` 引用的一样东西（PDF、笔记、笔记目录、一组 PDF、画板、习题、批注……）；只给 Agent 名字和位置（`resource_link`），不给内容。 | ACP-AGENT-PLAN.md §8 | `UniCoreTests/AgentMentionTests` |
| `Packages/UniReaderKit/Sources/UniCore/Agent/AgentPaste.swift` | ⌘V 到 Agent 输入框时剪贴板该怎么处理。 | ACP-AGENT-PLAN.md | `UniCoreTests/AgentUsageTests` |
| `Packages/UniReaderKit/Sources/UniCore/Agent/AgentSentContext.swift` | 随一条用户消息发给 Agent、却不在气泡正文里的东西（`@` 引用、引文出处、批改请求、交接摘要、「用户在看什么」）：发送与回放都按同一个 `parse` 从原文认出来，显示在气泡下面一行。 | ACP-AGENT-PLAN.md §18 | `UniCoreTests/AgentSentContextTests` |
| `Packages/UniReaderKit/Sources/UniCore/Agent/AgentUsage.swift` | Agent 报上来的上下文占用（`usage_update` 的 `used` / `size`）。 | ACP-AGENT-PLAN.md | `UniCoreTests/AgentUsageTests` |

### `Packages/UniReaderKit/Sources/UniCore/Exercise/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/Exercise/Exercise+Display.swift` | 习题给人看的文字：题型叫法、题号、页码、标签按钮、结果那行、复制出去的题目。 | EXERCISE-PLAN.md | `UniCoreTests/ExerciseDisplayTests` |
| `Packages/UniReaderKit/Sources/UniCore/Exercise/ExerciseChapter.swift` | 章节节点、标签、章节树。 | EXERCISE-PLAN.md | `UniCoreTests/ExerciseTests` |
| `Packages/UniReaderKit/Sources/UniCore/Exercise/ExerciseDeck.swift` | 一个习题标签练的那一组题 + 练到哪了（`EXERCISE-PLAN.md §4.2`）。 | EXERCISE-PLAN.md §4.2 | `UniCoreTests/ExerciseDeckTests` |
| `Packages/UniReaderKit/Sources/UniCore/Exercise/ExerciseDraftStore.swift` | 填空 / 主观题还没交的作答草稿存在本机小文件里（一个工作区一份、按题 id 记；不进库、不同步）。 | EXERCISE-PLAN.md §35 | `UniCoreTests/ExerciseDraftStoreTests` |
| `Packages/UniReaderKit/Sources/UniCore/Exercise/ExerciseGroupNode.swift` | 侧栏 / 平板抽屉的分组。 | EXERCISE-PLAN.md | `UniCoreTests/ExerciseTests` |
| `Packages/UniReaderKit/Sources/UniCore/Exercise/ExerciseRegionDraft.swift` | 框原题区域的规则：选几页、每页的框、哪几页不显示、能不能存；手指拖框的几何。Mac 与 iOS 共用。 | EXERCISE-PLAN.md §25 | `UniCoreTests/ExerciseRegionDraftTests` |
| `Packages/UniReaderKit/Sources/UniCore/Exercise/ExerciseImport.swift` | 导入 / 改题的校验、规整与去重（MCP `import_exercises` / `update_exercises`）。 | EXERCISE-PLAN.md | `UniCoreTests/ExerciseTests`、自测 `mcpImport` |
| `Packages/UniReaderKit/Sources/UniCore/Exercise/ExerciseModel.swift` | 习题模型（`EXERCISE-PLAN.md`）：题型、payload 编解码、文章与高亮、原题框、`Exercise` 本身（判题、作答回看、续做位置）。 | EXERCISE-PLAN.md | `UniCoreTests/ExerciseTests`、`UniCoreTests/ExercisePayloadEncodingTests` |
| `Packages/UniReaderKit/Sources/UniCore/Exercise/ExercisePatch.swift` | MCP `update_exercises` 的一条与它的合并规则。 | EXERCISE-PLAN.md | `UniCoreTests/ExercisePatchTests` |
| `Packages/UniReaderKit/Sources/UniCore/Exercise/ExerciseResponse.swift` | 一次作答的内容、谁判的、手写演算的点集、payload 脱离 PDF 的那一支。 | EXERCISE-PLAN.md | `UniCoreTests/ExerciseTests` |
| `Packages/UniReaderKit/Sources/UniCore/Exercise/ExerciseScope.swift` | 习题标签的范围（练哪一组题）与顶栏筛选。 | EXERCISE-PLAN.md | `UniCoreTests/ExerciseScopeTests` |
| `Packages/UniReaderKit/Sources/UniCore/Exercise/ExerciseSummary.swift` | 侧栏 / 平板抽屉上的数：每组几道、做了几道。 | EXERCISE-PLAN.md | `UniCoreTests/ExerciseTests` |
| `Packages/UniReaderKit/Sources/UniCore/Exercise/ExerciseWire.swift` | 平板习题列表里一道题的样子（`exDeck.list` 的一项）：字段名与取值是跨端契约，安卓 `ExerciseWire.kt` 照着解。 | PROTOCOL.md §4.9 | `UniCoreTests/ExerciseWireTests` |
| `Packages/UniReaderKit/Sources/UniCore/Exercise/ExerciseWorkspace.swift` | 练一组题要用到的那几样工作区功能：`ExerciseDeck` 只认这个协议。 | EXERCISE-PLAN.md | — |

### `Packages/UniReaderKit/Sources/UniCore/Formula/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/Formula/FormulaContext.swift` | 识别手写式子时带给模型的上下文：框选所在那一页的文字，整页放不下时取离框选最近那一行前后连着的几行（最多 2000 字）。 | HANDWRITING-MATH-PLAN.md §9.5 | `UniCoreTests/FormulaContextTests` |
| `Packages/UniReaderKit/Sources/UniCore/Formula/FormulaInkImage.swift` | 选中的笔迹画成给模型看的图：白底黑笔、线宽统一、四周留边、长边 1024 像素。 | HANDWRITING-MATH-PLAN.md §9 | `UniCoreTests/FormulaInkImageTests` |
| `Packages/UniReaderKit/Sources/UniCore/Formula/FormulaVision.swift` | 手写公式识别的视觉接口那条：拼 OpenAI 兼容的对话请求（图片放在消息里）、取回答、把回答收拾成光秃秃的 LaTeX。 | HANDWRITING-MATH-PLAN.md §9 | `UniCoreTests/FormulaVisionTests` |

### `Packages/UniReaderKit/Sources/UniCore/Ink/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/Ink/CanvasMargin.swift` | 画板模式（v12）的页边软边界（纯数学、无副作用，`Packages/UniReaderKit/Tests/UniCoreTests/CanvasMarginTests.swift` 覆盖）。 | PROTOCOL.md | `UniCoreTests/CanvasMarginTests` |
| `Packages/UniReaderKit/Sources/UniCore/Ink/InkClipboard.swift` | 笔迹剪贴板：框选选中的页内笔迹 + 文字注解 ⇄ 系统剪贴板。 | INK-PAGING-PLAN.md | `UniCoreTests/InkUndoTests` |
| `Packages/UniReaderKit/Sources/UniCore/Ink/InkEdit.swift` | 笔迹编辑纯函数集（无 UI 依赖，测试 `InkEditTests`）。 | INK-PAGING-PLAN.md | `UniCoreTests/InkEditTests` |
| `Packages/UniReaderKit/Sources/UniCore/Ink/InkLayerModel.swift` | 一个笔迹图层：作用域=整篇文档（横跨所有页），相互独立、可各自显示/隐藏。 | INK-PAGING-PLAN.md | — |
| `Packages/UniReaderKit/Sources/UniCore/Ink/InkModel.swift` | 笔迹模型：笔色 `InkColor`、笔迹点 `InkPoint`（`SIMD3<Float>`，存 Float、算 Double）、一笔 `InkStroke` 与它落库 payload 的编解码。 | INK-PAGING-PLAN.md | `UniCoreTests/InkStoreTests` |
| `Packages/UniReaderKit/Sources/UniCore/Ink/InkPaste.swift` | 粘贴的摆放数学（纯函数，不碰会话、不认识视图，spike 可测）。 | INK-PAGING-PLAN.md | — |
| `Packages/UniReaderKit/Sources/UniCore/Ink/InkSelection.swift` | 框选选中的东西怎么改数据：命中 / 平移 / 缩放 / 删除，两种坐标空间各一套。 | INK-PAGING-PLAN.md | `UniCoreTests/InkSelectionTests`、自测 `lasso` |
| `Packages/UniReaderKit/Sources/UniCore/Ink/InkUndo.swift` | 一次可撤销编辑的增量：只存受影响的那几条，前后各一份。 | INK-PAGING-PLAN.md | `UniCoreTests/InkUndoTests` |
| `Packages/UniReaderKit/Sources/UniCore/Ink/InkWindow.swift` | 笔迹按页窗口装载 + 淘汰的纯函数（`INK-PAGING-PLAN.md §4`；`Packages/UniReaderKit/Tests/UniCoreTests/InkWindowTests.swift` 覆盖）。 | INK-PAGING-PLAN.md §4 | `UniCoreTests/InkWindowTests` |
| `Packages/UniReaderKit/Sources/UniCore/Ink/InkWire.swift` | 平板线上消息里笔迹那几样的解 / 编（字典形态，`WireCodec` 在它外面转二进制，`PROTOCOL.md §4`）。 | PROTOCOL.md §4 | — |
| `Packages/UniReaderKit/Sources/UniCore/Ink/LassoGeometry.swift` | 进行中的框选手势形态：拖空白 = 重新框选（自由路径虚线）；拖选中高亮框内 = 移动选中项（预览）；拖手柄 = 缩放（角手柄 = 等比（⇧ 临时自由两轴）、边中点手柄 = 单轴；锚点 = 对角 / 对边中点）。 | INK-PAGING-PLAN.md | — |
| `Packages/UniReaderKit/Sources/UniCore/Ink/PadEraseGesture.swift` | 平板的一次擦除手势。 | INK-PAGING-PLAN.md | — |
| `Packages/UniReaderKit/Sources/UniCore/Ink/EraserMode.swift` | 橡皮模式：整笔 / 局部（Mac 与 iOS 共用）。 | INK-PAGING-PLAN.md | — |
| `Packages/UniReaderKit/Sources/UniCore/Ink/PenPreset.swift` | 笔头类型：真正不同的笔触渲染效果（不只是换个颜色/名字）。 | INK-PAGING-PLAN.md | — |

### `Packages/UniReaderKit/Sources/UniCore/LAN/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/LAN/UDPReorder.swift` | UDP 接收端重排（纯逻辑，与网络 I/O 解耦；契约见 `PROTOCOL.md §6`）。 | PROTOCOL.md §6 | `UniCoreTests/UDPReorderTests`、`spike/udp-client-test.js` |

### `Packages/UniReaderKit/Sources/UniCore/MCP/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/MCP/MCPCatalog.swift` | 工具注册表（方案 §5.1 `MCPCatalog`）：名字 → 说明 / 入参 schema / 出参 schema / 分级 / 处理函数。 | MCP-PLAN.md §5.1 | `UniCoreTests/MCPCatalogFollowTests` |
| `Packages/UniReaderKit/Sources/UniCore/MCP/MCPFields.swift` | 列表工具的 `fields` 参数：每一项只留点名的键（外加 id），点错报参数错并列出能点的。 | MCP-PLAN.md §40 | `UniCoreTests/MCPFieldsTests`、自测 `mcpReadSchemas` |
| `Packages/UniReaderKit/Sources/UniCore/MCP/MCPLargeResponse.swift` | 大响应拦截：读取类工具结果估算超过约 2 万 token 先不回、回提示（怎么缩小 / 带 `allow_large` 再调）。 | MCP-PLAN.md §40 | `UniCoreTests/MCPLargeResponseTests` |
| `Packages/UniReaderKit/Sources/UniCore/MCP/MCPGuidance.swift` | 给模型看的说明（英文），每个主题一个常量：MCP `initialize`、写笔记工具的字段说明、Agent 面板上下文都引这里。 | MCP-PLAN.md | `UniCoreTests/MCPGuidanceTests` |
| `Packages/UniReaderKit/Sources/UniCore/MCP/MCPHTTP.swift` | MCP 端点用的最小 HTTP/1.1：字节 → 请求 与 应答 → 字节 两个纯函数（方案 §4.2 / §11.2）。 | MCP-PLAN.md | — |
| `Packages/UniReaderKit/Sources/UniCore/MCP/MCPMarkdownText.swift` | Markdown 笔记给 Agent 读 / 局部改的纯逻辑（`read_markdown` / `edit_markdown`，只依赖 Foundation；模块测试 `MCPMarkdownTextTests`）。 | MCP-PLAN.md | `UniCoreTests/MCPMarkdownTextTests` |
| `Packages/UniReaderKit/Sources/UniCore/MCP/MCPModels.swift` | MCP 边界上的基础类型（方案 `MCP-PLAN.md §6`）。 | MCP-PLAN.md §6 | `UniCoreTests/MCPArgsTests`、自测 `mcpArgs` |
| `Packages/UniReaderKit/Sources/UniCore/MCP/MCPProtocol.swift` | MCP 协议层（方案 §4）：JSON-RPC 2.0 编解码、旧版（2025-03-26 ~ 2025-11-25）握手与会话、方法调度。 | MCP-PLAN.md | `UniCoreTests/MCPProtocolTests` |
| `Packages/UniReaderKit/Sources/UniCore/MCP/MCPSkills.swift` | MCP `get_skill` 的内容：按主题讲 UniReader 能做什么、怎么写才认得（Markdown 扩展、链接、公式、图形、动画、习题、网页、批量导入）。 | MCP-PLAN.md §40 | `UniCoreTests/MCPSkillsTests`、自测 `mcpReadSchemas` |
| `Packages/UniReaderKit/Sources/UniCore/MCP/MCPImportFiles.swift` | 从本机文件批量导入的纯逻辑：路径解析、读文本 / JSON 文件、`import_exercises` 的题库文件与调用参数合并、整套资料清单 `ImportManifest`（`import_materials`）。 | MCP-PLAN.md §41 | `UniCoreTests/MCPImportFilesTests` |
| `Packages/UniReaderKit/Sources/UniCore/MCP/MCPSchemaCheck.swift` | 结构化结果逐键对 `outputSchema` 校验。 | MCP-PLAN.md | `UniCoreTests/MCPSchemaCheckTests`、自测 `mcpSchemas`、自测 `mcpReadSchemas` |
| `Packages/UniReaderKit/Sources/UniCore/MCP/MCPStats.swift` | MCP `workspace_stats` 的纯函数部分（`MCP-PLAN.md §38`）：入参校验、出参 schema、把 `StatsStore.Report` 拼成结构化结果和给人看的摘要。 | MCP-PLAN.md §38 | — |

### `Packages/UniReaderKit/Sources/UniCore/Markdown/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/Markdown/FencedBlockFold.swift` | 笔记里 ```grapher / ```anim 块的折叠状态（`GRAPHER-BLOCK-PLAN.md §8`，用户 2026-12-07 定：默认展开、记住状态、不改正文）。 | GRAPHER-BLOCK-PLAN.md §8 | `UniCoreTests/FencedBlockFoldTests` |
| `Packages/UniReaderKit/Sources/UniCore/Markdown/ExerciseLinkUpgrade.swift` | 数据升级的纯逻辑：笔记里的习题长链接改成短写法（只换那条地址；安卓 `ExLinkUpgrade` 逐条照抄）。 | URL-SCHEME-PLAN.md §7 | `UniCoreTests/ExerciseLinkUpgradeTests` |
| `Packages/UniReaderKit/Sources/UniCore/Markdown/KnowledgeLinks.swift` | 知识关联（`KNOWLEDGE-LINKS-PLAN.md`，用户 2026-11-12「让一个学科的知识串起来」）：Markdown 笔记、PDF 的页、批注之间的引用。 | KNOWLEDGE-LINKS-PLAN.md | `UniCoreTests/KnowledgeLinksTests` |
| `Packages/UniReaderKit/Sources/UniCore/Markdown/MarkdownFormat.swift` | 工具条按钮对 Markdown 原文的改动（加粗 / 标题 / 列表 / 待办 / 双链），只算「哪一段换成什么、选中哪里」；iOS 键盘上方那一排用。 | IOS-PLAN.md | `UniCoreTests/MarkdownFormatTests` |
| `Packages/UniReaderKit/Sources/UniCore/Markdown/MarkdownImport.swift` | 「把现有笔记目录搬进工作区」用到的路径与文件小工具（`MARKDOWN-NOTES-PLAN.md §4`）。 | MARKDOWN-NOTES-PLAN.md §4 | `UniCoreTests/MarkdownAtomicWriteTests` |
| `Packages/UniReaderKit/Sources/UniCore/Markdown/MarkdownLink.swift` | Obsidian 风格的 Markdown 链接：只扫描，不改写（`MARKDOWN-NOTES-PLAN.md §4.3` 改版）。 | MARKDOWN-NOTES-PLAN.md §4.3 | `UniCoreTests/MarkdownLinkTests` |
| `Packages/UniReaderKit/Sources/UniCore/Markdown/MarkdownOutline.swift` | Markdown 笔记的标题目录：只认标准 `#`（ATX）标题，一到六级。 | MARKDOWN-NOTES-PLAN.md | `UniCoreTests/MarkdownOutlineTests` |
| `Packages/UniReaderKit/Sources/UniCore/Markdown/MarkdownScan.swift` | Markdown 正文的逐行分块：哪些行是开头的 frontmatter、哪些是围栏代码块、其余是正文。 | SEMANTIC-SYNC-PLAN.md | `UniCoreTests/MarkdownScanTests` |
| `Packages/UniReaderKit/Sources/UniCore/Markdown/NoteLinkClick.swift` | 笔记正文里点了一条链接，App 该怎么办（编辑区 ⌘ 点、只读处直接点、批注气泡里点）。 | MARKDOWN-NOTES-PLAN.md | `UniCoreTests/NoteLinkClickTests` |
| `Packages/UniReaderKit/Sources/UniCore/Markdown/NoteTree.swift` | 笔记的来源与目录树（`MARKDOWN-NOTES-PLAN.md §8`，2026-09-20 第三批）。 | MARKDOWN-NOTES-PLAN.md §8 | `UniCoreTests/NoteAliasIndexTests` |
| `Packages/UniReaderKit/Sources/UniCore/Markdown/SidebarOrder.swift` | 侧栏拖拽排序的纯逻辑（`SIDEBAR-DRAG-PLAN.md`）。 | SIDEBAR-DRAG-PLAN.md | `UniCoreTests/SidebarOrderTests` |

### `Packages/UniReaderKit/Sources/UniCore/Notes/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/Notes/AIThread.swift` | 一条「AI 会话绑定」（note 表 kind=1）：旧版网页 AI 面板把平台上的一次网页对话钉到文档某页的记录（只存链接、标题，不存对话正文）。 | REQUIREMENTS.md | `UniCoreTests/AIThreadTests` |
| `Packages/UniReaderKit/Sources/UniCore/Notes/BoardModel.swift` | 画板笔记（`BOARD-NOTE-PLAN.md`）：工作区里一篇独立的无限白板，与 PDF、Markdown 笔记平级。 | BOARD-NOTE-PLAN.md；PROTOCOL.md §4.4 | `UniCoreTests/BoardStoreTests`、`UniCoreTests/BadRowIdTests` |
| `Packages/UniReaderKit/Sources/UniCore/Notes/CustomTOC.swift` | 自建目录的一项（`TOC-REVIEW-PLAN.md §2`）：不改 PDF，目录存在工作区库里。 | TOC-REVIEW-PLAN.md §2 | `UniCoreTests/TOCReviewTests` |
| `Packages/UniReaderKit/Sources/UniCore/Notes/HighlightModel.swift` | 一条文字高亮（荧光笔）。 | REQUIREMENTS.md §1 | — |
| `Packages/UniReaderKit/Sources/UniCore/Notes/HighlightStyle.swift` | 高亮 / 文字笔记在选中文字上怎么画（2026-09-16 起两者共用一套）。 | REQUIREMENTS.md §1 | — |
| `Packages/UniReaderKit/Sources/UniCore/Notes/ImageNoteModel.swift` | 一条图片笔记（`IMAGE-NOTE-PLAN.md`）。 | IMAGE-NOTE-PLAN.md | — |
| `Packages/UniReaderKit/Sources/UniCore/Notes/NoteCard.swift` | 用户手动摆过的笔记卡片（页面上展开的气泡；文字笔记与图片笔记共用，2026-09-16）。 | REQUIREMENTS.md | — |
| `Packages/UniReaderKit/Sources/UniCore/Notes/NoteTypeModel.swift` | 文字笔记类型（工作区级自定义）：名称 + 固定色板 key + SF Symbol 图标。 | REQUIREMENTS.md | `UniCoreTests/NoteTypeTests` |
| `Packages/UniReaderKit/Sources/UniCore/Notes/RemoteNoteChanges.swift` | 同步拉下来的行里，一篇开着的文档哪几类要从库里重读。 | REQUIREMENTS.md | `UniCoreTests/RemoteNoteChangesTests` |
| `Packages/UniReaderKit/Sources/UniCore/Notes/ReviewMark.swift` | 回顾点（`TOC-REVIEW-PLAN.md §3`）：PDF 某页某处 + 标签 + 备注 + 期号。 | TOC-REVIEW-PLAN.md §3 | `UniCoreTests/TOCReviewTests` |
| `Packages/UniReaderKit/Sources/UniCore/Notes/ScratchPadModel.swift` | 一张草稿纸：盖在 PDF 之上的无限白板，不改 PDF 原文、也不属于任何一页。 | BOARD-NOTE-PLAN.md | `UniCoreTests/BadRowIdTests`、`UniCoreTests/ScratchStoreTests` |
| `Packages/UniReaderKit/Sources/UniCore/Notes/TOCEntry.swift` | PDF 目录项（可嵌套）。 | REQUIREMENTS.md | — |
| `Packages/UniReaderKit/Sources/UniCore/Notes/TOCMerge.swift` | 目录 + 书签的合并规则（`REQUIREMENTS.md §1.9`）——纯函数，只认「深度 + 页号」，不认 PDFKit、不认界面，于是能在模块测试里测（`TOCMergeTests`），也给安卓端（`TocMerge`）当参照实现。 | REQUIREMENTS.md §1.9 | `UniCoreTests/TOCMergeTests` |
| `Packages/UniReaderKit/Sources/UniCore/Notes/TextNoteModel.swift` | 一条文字注解（便签）。 | PROTOCOL.md | — |
| `Packages/UniReaderKit/Sources/UniCore/Notes/TrashModel.swift` | 回收站的纯 Foundation 一侧（方案 `BACKUP-PLAN.md §2`）：条目的身份、manifest 的编解码、目录扫描、到期判定、目录名生成。 | BACKUP-PLAN.md §2 | `UniCoreTests/TrashTests` |

### `Packages/UniReaderKit/Sources/UniCore/OCR/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/OCR/OCRLines.swift` | OCR 文本块按阅读顺序分行，以及在其中定位一段引文（MCP 与 App 共用一份分行判据）。 | REQUIREMENTS.md | `UniCoreTests/OCRLinesTests` |
| `Packages/UniReaderKit/Sources/UniCore/OCR/OCRTextSelect.swift` | OCR 行内字符级选择的纯函数（无 UI 依赖，模块测试 `OCRTextSelectTests`）。 | REQUIREMENTS.md | `UniCoreTests/OCRTextSelectTests` |
| `Packages/UniReaderKit/Sources/UniCore/OCR/OCRWatermark.swift` | 扫描件平铺水印（整页斜排的机构名之类）的识别，纯函数、无 UI/无 store 依赖（模块测试 `OCRWatermarkTests`；连真实工作区库的回归是 `spike/ocr-watermark-real.swift`）。 | REQUIREMENTS.md | `UniCoreTests/OCRWatermarkTests`、`spike/ocr-watermark-real.swift` |
| `Packages/UniReaderKit/Sources/UniCore/OCR/TextRun.swift` | 页面文本层的统一「货币」：一段文本 + 归一化包围盒（0~1，左上原点，与 `PageLayout`/`InkStroke` 同约定）。 | REQUIREMENTS.md | — |

### `Packages/UniReaderKit/Sources/UniCore/Reader/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/Pad/PadPairing.swift` | 平板 / 手机与 Mac 配对：配对码指纹、二维码里那条地址的解析。Mac 与 iOS 共用。 | PROTOCOL.md §8 | `UniCoreTests/PadPairingTests` |
| `Packages/UniReaderKit/Sources/UniCore/Pad/PadSelection.swift` | 输入板框选：按「选中的是哪几笔」造一个只圈住它们的多边形（线上的笔迹没有编号）。iOS 用。 | PROTOCOL.md §4.1 | `UniCoreTests/PadSelectionTests` |
| `Packages/UniReaderKit/Sources/UniCore/Reader/FloatingCardGeometry.swift` | 浮在阅读区上的小卡片（参考窗 / 跳转历史 / 搜索结果）的尺寸与摆位。 | PDF-VIEWER-REBUILD-PLAN.md | `UniCoreTests/FloatingCardGeometryTests`、`UniReaderTests/FloatingCardGeometryTests` |
| `Packages/UniReaderKit/Sources/UniCore/Reader/FitWidth.swift` | 页宽用的可用宽（按滚动视图外框算，扣内边距、常驻滚动条与半点余量），阅读区与参考窗共用。 | CLEANUP-PLAN.md | `UniCoreTests/FitWidthTests` |
| `Packages/UniReaderKit/Sources/UniCore/Reader/JumpHistory.swift` | 阅读区跳转历史（`JumpHistory`、一条 `JumpMark`、来源类别 `JumpKind`）：只在内存里，不落库、不上线。 | — | `UniCoreTests/JumpHistoryTests` |
| `Packages/UniReaderKit/Sources/UniCore/Reader/LiveInkBox.swift` | 正在写的那一笔只画它占的那一块：点的外接框外扩一圈、按屏幕像素对齐到 64 像素格（`PageLayerGroup.layoutLive` 用）。 | PDF-VIEWER-REBUILD-PLAN.md | `UniCoreTests/LiveInkBoxMathTests` |
| `Packages/UniReaderKit/Sources/UniCore/Reader/NavHistory.swift` | 一扇窗口的「去过哪里」：工具栏「返回」/ ⌘[ 与 ⌘] 用（2026-11-13 用户报「返回按钮在很多页面都是无效的」，选了「像浏览器：跨标签回到上一个位置」）。 | PDF-VIEWER-REBUILD-PLAN.md | `UniCoreTests/NavHistoryTests` |
| `Packages/UniReaderKit/Sources/UniCore/Reader/PageSnip.swift` | 框选截图的纯几何部分：把阅读区里框出来的一块，折成「逐页 + 页内归一化矩形」的切片列表。 | — | `UniCoreTests/PageSnipTests` |
| `Packages/UniReaderKit/Sources/UniCore/Reader/PenGesture.swift` | 平板笔势的状态：悬停点 `HoverPoint`、环形选笔盘 `RadialState` / `RadialLayout`、长按进度圈 `PressRing`。 | PDF-VIEWER-REBUILD-PLAN.md | — |
| `Packages/UniReaderKit/Sources/UniCore/Reader/ScrollAnchor.swift` | 滚动锚点：文档位置（页 + 页内比例），与视口大小/缩放无关。 | PDF-VIEWER-REBUILD-PLAN.md | — |
| `Packages/UniReaderKit/Sources/UniCore/Reader/ScrollFollower.swift` | 滚动平滑跟随器（纯 tick 驱动，无 AppKit 依赖；阅读区逐帧调用 `step`，见 `ReaderView+Follow.swift`；测试 `FollowerStepTests`）。 | PDF-VIEWER-REBUILD-PLAN.md | — |
| `Packages/UniReaderKit/Sources/UniCore/Reader/TabContent.swift` | 一个标签在显示什么。 | PDF-VIEWER-REBUILD-PLAN.md | `UniCoreTests/TabContentTests`、`UniCoreTests/TabContentKeyTests` |
| `Packages/UniReaderKit/Sources/UniCore/Reader/PageSlotRules.swift` | 页图出多宽（`PageWidthPolicy`：阅读区按屏幕像素精确取；参考窗、草稿纸页底图与平板同一张阶梯）与出完回来写不写（`PageSlotRule` 迟到守门）。 | CLEANUP-PLAN.md | `UniCoreTests/PageSlotRulesTests` |
| `Packages/UniReaderKit/Sources/UniCore/Reader/ReaderGeometry.swift` | 阅读区的几条纯规则：出图优先级（由近及远）、实化范围（缩放中只扩不缩、带上界）、高清贴片的取块与复用、窄内容居中。 | CLEANUP-PLAN.md | `UniCoreTests/ReaderGeometryTests`、自测 `tiles` / `wheelZoom` |
| `Packages/UniReaderKit/Sources/UniCore/Reader/RenderKey.swift` | 页图缓存键（整页 / 贴片、夜间、增强签名按字段比；`string` 是原来那一串，磁盘缓存文件名按它）。 | CLEANUP-PLAN.md | `UniCoreTests/RenderKeyTests`、`UniReaderTests/PageDiskCacheTests` |
| `Packages/UniReaderKit/Sources/UniCore/Reader/TabRestorePlan.swift` | 冷启动恢复一个工作区的标签组：从存档算出开哪几个、哪个装进本窗口、哪些标成「同目录共用」。 | PDF-VIEWER-REBUILD-PLAN.md | `UniCoreTests/TabRestorePlanTests`、自测 `tabsRestore` |
| `Packages/UniReaderKit/Sources/UniCore/Reader/TextMatch.swift` | 一处全文搜索命中（T2）。 | PDF-VIEWER-REBUILD-PLAN.md | — |

### `Packages/UniReaderKit/Sources/UniCore/Schedule/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/Schedule/ScheduleFormat.swift` | 日程界面共用的日期文字（随系统语言）。 | SCHEDULE-PLAN.md | `UniCoreTests/ScheduleFormatTests` |
| `Packages/UniReaderKit/Sources/UniCore/Schedule/ScheduleRows.swift` | 日程页右边那张表的行（`ScheduleRow` / `ScheduleRows`）：选中那天的事项、过期没做完、没排日期；过期判定与 SQL 同一条规矩。 | SCHEDULE-PLAN.md | `UniCoreTests/ScheduleRowsTests` |
| `Packages/UniReaderKit/Sources/UniCore/Schedule/ScheduleText.swift` | 日程的纯逻辑（`SCHEDULE-PLAN.md`）：日历日字符串、时间、月历格子、说明里的链接、随新对话带给 Agent 的那一行。 | SCHEDULE-PLAN.md | `UniCoreTests/ScheduleTests` |

### `Packages/UniReaderKit/Sources/UniCore/Search/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/Search/Embedding.swift` | 语义搜索用的向量模型（`SEARCH-PLAN.md §5`）。 | SEARCH-PLAN.md §5 | — |
| `Packages/UniReaderKit/Sources/UniCore/Search/QuickOpenMatch.swift` | ⌘P 快速打开的匹配与分组（`QUICK-OPEN-PLAN.md §6`、`§8`）。 | QUICK-OPEN-PLAN.md §6 | `UniCoreTests/QuickOpenMatchTests` |
| `Packages/UniReaderKit/Sources/UniCore/Search/SearchIndex.swift` | 全工作区搜索的索引（`SEARCH-PLAN.md`，用户 2026-11-12「把搜索这块整体都强化下」）。 | SEARCH-PLAN.md | `UniCoreTests/SearchTests` |
| `Packages/UniReaderKit/Sources/UniCore/Search/SearchText.swift` | 全工作区搜索的纯文本部分（`SEARCH-PLAN.md`）：归一化、切段、摘要、打分。 | SEARCH-PLAN.md | `UniCoreTests/SearchTests` |

### `Packages/UniReaderKit/Sources/UniCore/Sidebar/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/Sidebar/SidebarDiff.swift` | 一组兄弟节点从旧的身份序列变成新的，要对 `NSOutlineView` 做哪几步。 | CLEANUP-PLAN.md T5 | 自测 `sidebarSegments` |
| `Packages/UniReaderKit/Sources/UniCore/Sidebar/SidebarTree.swift` | 侧栏的树：哪几段、每段哪几行、什么顺序只在这里定（纯数据，节点身份 `Node.id`）；顶上的离线副本提示 `MirrorNotice` 也在这里。 | CLEANUP-PLAN.md T5 | `UniCoreTests/SidebarTreeTests`、自测 `sidebarSegments` |

### `Packages/UniReaderKit/Sources/UniCore/Support/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/Support/CoalescedRefresh.swift` | 同一拍里要求刷新多次，下一拍只刷一次。 | — | `UniCoreTests/CoalescedRefreshTests` |
| `Packages/UniReaderKit/Sources/UniCore/Support/CoalescingRunner.swift` | 同一件事一次只跑一趟；跑的时候又来的请求合成一次，跑完再补一趟。 | — | `UniCoreTests/CoalescingRunnerTests` |
| `Packages/UniReaderKit/Sources/UniCore/Support/CursorRect.swift` | 光标区域的矩形先过这一关再交给 AppKit。 | — | `UniCoreTests/CursorRectTests` |
| `Packages/UniReaderKit/Sources/UniCore/Support/DeepLink.swift` | `unireader://open?…` 链接（契约见 `URL-SCHEME-PLAN.md`）：从别的 App（Obsidian 笔记里的链接、 Agent 写出来的清单、终端 `open`）回到 UniReader 里的某个位置。 | URL-SCHEME-PLAN.md | `UniCoreTests/DeepLinkTests` |
| `Packages/UniReaderKit/Sources/UniCore/Support/DiagLog.swift` | 诊断日志：一个通道一个文件（`~/Library/Logs/UniReader-<通道>.log`），文件在不在就是开关，平时零开销；通道 ws / pad / progress / mcp。 | — | `UniCoreTests/DiagLogTests` |
| `Packages/UniReaderKit/Sources/UniCore/Support/L.swift` | 轻量本地化 helper —— UI 文案一律走它，禁止硬编码字符串字面量。 | — | — |
| `Packages/UniReaderKit/Sources/UniCore/Support/MirrorReport.swift` | 把 `MirrorDiff.Plan` 翻成人话 —— 干跑预览就是这个功能唯一的安全闸，用户要在这里看懂「按下去会发生什么」，所以一行 id 都不许出现在报告里。 | OFFLINE-MIRROR-PLAN.md | `UniCoreTests/MirrorReportTests` |
| `Packages/UniReaderKit/Sources/UniCore/Support/MirrorText.swift` | 离线副本建 / 合并时给人看的话：Store 层（与服务器共用）只交出走到哪一步、为什么建不成，文字在这里用 `L()` 拼。 | OFFLINE-MIRROR-PLAN.md | `UniCoreTests/MirrorTextTests` |
| `Packages/UniReaderKit/Sources/UniCore/Support/PendingEvent.swift` | 一次性的请求（「展开这条笔记的气泡」「日程去这一天」）：发的时候接收方在就当场送到，不在（视图还没建）就先存着，接收方建好接上时送一次。 | — | `UniCoreTests/PendingEventTests` |
| `Packages/UniReaderKit/Sources/UniCore/Support/PersistedList.swift` | 「内存为准、增量落库」里确认写进库的样子。 | — | `UniCoreTests/PersistedListTests` |
| `Packages/UniReaderKit/Sources/UniCore/Support/SnapshotDiff.swift` | 当前列表和上次落库时的快照比，得出要写的（新加的 / 变了的）和要删的（快照里有、现在没了）。 | — | — |
| `Packages/UniReaderKit/Sources/UniCore/Support/StarterWorkspace.swift` | 随 App 发的示例工作区：找到界面语言那一份、拷出来、给新的身份（Mac / iOS 共用；第一次打开时装，见 `App/WorkspaceRegistry.installStarterOnFirstLaunch`）。 | STARTER-WORKSPACE.md | `UniCoreTests/StarterWorkspaceTests` |
| `Packages/UniReaderKit/Sources/UniCore/Support/Throttle.swift` | 节流：两次动作之间至少隔 [interval]。 | — | `UniCoreTests/ThrottleTests` |
| `Packages/UniReaderKit/Sources/UniCore/Support/VolumeScope.swift` | 「这个路径在不在那个卷上」。 | — | `UniCoreTests/VolumeScopeTests` |

### `Packages/UniReaderKit/Sources/UniCore/WebDoc/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniCore/WebDoc/WebBridgeScript.swift` | 注入网页的 `window.unireader`（`docs/WEB-DOC-PLAN.md §5`）：让课件把「学到哪了 / 做题记录」存进工作区、随同步走。 | WEB-DOC-PLAN.md §5 | `UniCoreTests/WebDocTests` |

### `Packages/UniReaderKit/Sources/UniStore/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniStore/BackupRetention.swift` | 备份文件的命名（方案 `BACKUP-PLAN.md §3.1`）。 | BACKUP-PLAN.md §3.1 | `UniStoreTests/BackupRetentionTests` |
| `Packages/UniReaderKit/Sources/UniStore/ContentHash.swift` | 内容哈希（SHA-256，小写十六进制）：PDF 指纹、图片 / 网页按内容寻址、笔记同步、服务器核对上传都用这一份。 | REQUIREMENTS.md §8 | — |
| `Packages/UniReaderKit/Sources/UniStore/FileHashCache.swift` | PDF 内容指纹的本机缓存：文件没变就不重算整文件的 SHA-256（大文件很慢）。 | REQUIREMENTS.md §8 | `UniStoreTests/FileHashCacheTests` |
| `Packages/UniReaderKit/Sources/UniStore/ImageAssets.swift` | 图片本体的文件层（`IMAGE-NOTE-PLAN.md §2.1`）：`<工作区>/Images/<sha256>.<ext>`。 | IMAGE-NOTE-PLAN.md §2.1 | `UniStoreTests/ImageMirrorTests`、`UniStoreTests/ImageStoreTests` |
| `Packages/UniReaderKit/Sources/UniStore/InkCompaction.swift` | 打开工作区时的笔迹整理：把 JSON 点改存二进制列、摘掉 payload 里的 JSON 点；跑在自己的后台连接上，每批一个短事务。 | BINARY-INK-PLAN.md §5 | `UniStoreTests/InkCompactionTests`、自测 `inkCompaction` |
| `Packages/UniReaderKit/Sources/UniStore/InkPayloadFast.swift` | 笔迹 payload 里 `points` 数组的快速解析（绕开 `JSONDecoder` 逐元素解，结果与它逐位相同）。 | BINARY-INK-PLAN.md | `UniCoreTests/InkPayloadFastTests` |
| `Packages/UniReaderKit/Sources/UniStore/InkPointsBlob.swift` | 笔迹点集的二进制形态（schema v18，`BINARY-INK-PLAN.md §2`）：`note.points` / `board_item.points` 列。 | BINARY-INK-PLAN.md §2 | `UniCoreTests/InkBlobTests` |
| `Packages/UniReaderKit/Sources/UniStore/LibraryFileSwap.swift` | 用另一份库文件整体换掉工作区库（还原备份，`BackupService.restore`）。 | REQUIREMENTS.md §8 | `UniStoreTests/LibraryFileSwapTests`、自测 `backupRestore` |
| `Packages/UniReaderKit/Sources/UniStore/LibraryModels.swift` | 工作区数据模型（纯值类型，映射 `library.sqlite` 的表；跨平台可读）。 | REQUIREMENTS.md §8 | `UniStoreTests/CreatedAtPreservedTests`、`UniStoreTests/NamedRowTests` |
| `Packages/UniReaderKit/Sources/UniStore/LibrarySchema.swift` | 工作区库的结构：建表 / 建索引一条一条列出来 + 老库补列的清单 + 一个短的 `apply`。 | REQUIREMENTS.md §8 | `UniStoreTests/LibrarySchemaTests`、`UniStoreTests/SchemaVersionTests` |
| `Packages/UniReaderKit/Sources/UniStore/LibraryStore+Agent.swift` | Agent 上下文 / 记忆 / 对话记录（agent_context v23、agent_memory / agent_turn v25；`ACP-AGENT-PLAN.md`）。 | ACP-AGENT-PLAN.md | `UniCoreTests/AgentMemoryTests`、`UniCoreTests/AgentContextTests` |
| `Packages/UniReaderKit/Sources/UniStore/LibraryStore+Boards.swift` | 画板笔记（board_note / board_item / board_page，v16 / v17）。 | REQUIREMENTS.md §8 | `UniCoreTests/BoardStoreTests` |
| `Packages/UniReaderKit/Sources/UniStore/LibraryStore+ContentCaches.swift` | 按 PDF 内容哈希记的三样：页面几何缓存（page_geom，Mac 私有）、扫描页对齐（page_align，v14）、OCR 结果（ocr_page，v3）。 | REQUIREMENTS.md §8 | `UniStoreTests/MirrorAlignTests`、`UniStoreTests/OCRStoreTests` |
| `Packages/UniReaderKit/Sources/UniStore/LibraryStore+Documents.swift` | PDF 文档：document / variant / location，导入（按 hash + 路径找到或创建）、关联为同一文档、文件原地改了内容。 | REQUIREMENTS.md §8 | `UniStoreTests/LibraryStoreSpikeTests` |
| `Packages/UniReaderKit/Sources/UniStore/LibraryStore+Exercises.swift` | 习题（exercise / exercise_attempt，v20；`EXERCISE-PLAN.md §2`）。 | EXERCISE-PLAN.md §2 | `UniCoreTests/ExerciseTests` |
| `Packages/UniReaderKit/Sources/UniStore/LibraryStore+Images.swift` | 图片本体（image，v13；`IMAGE-NOTE-PLAN.md §2~3`）：按内容 SHA-256 存一份，引用数从 note / board_item 现数。 | IMAGE-NOTE-PLAN.md §2~3 | `UniStoreTests/ImageStoreTests` |
| `Packages/UniReaderKit/Sources/UniStore/LibraryStore+InkLayers.swift` | 笔迹图层（ink_layer，v7）与 PDF 上的草稿纸（scratch_pad，v8）。 | REQUIREMENTS.md §8 | `UniStoreTests/DefaultLayerTests`、`UniCoreTests/ScratchStoreTests` |
| `Packages/UniReaderKit/Sources/UniStore/LibraryStore+MarkdownDocs.swift` | Markdown 笔记的元数据（md_doc，v15）。 | REQUIREMENTS.md §8 | — |
| `Packages/UniReaderKit/Sources/UniStore/LibraryStore+Notes.swift` | note 表：文字笔记 / 高亮 / 书签 / 笔迹 / 图片笔记等（按 `kind` 分），笔迹按页窗口的窄查询、批量写。 | REQUIREMENTS.md §8 | `UniStoreTests/IdAliasTests`、`UniStoreTests/LibraryStoreSpikeTests`、`UniStoreTests/WriteFailureTests`、`UniCoreTests/InkStoreTests` |
| `Packages/UniReaderKit/Sources/UniStore/LibraryStore+Schedule.swift` | 日程（schedule_plan / schedule_item，v26；`SCHEDULE-PLAN.md`）。 | SCHEDULE-PLAN.md | `UniCoreTests/ScheduleTests` |
| `Packages/UniReaderKit/Sources/UniStore/LibraryStore+WebDocs.swift` | 网页课件（web_doc / web_kv，`WEB-DOC-PLAN.md §2`）。 | WEB-DOC-PLAN.md §2 | `UniCoreTests/WebDocTests` |
| `Packages/UniReaderKit/Sources/UniStore/LibraryStore.swift` | 一个工作区的持久层（`<工作区>/UniReader/library.sqlite`）：打开 / 迁移 / meta / 整库操作、只读「偷看」与快照；各表读写按表拆在 `LibraryStore+*`。 | REQUIREMENTS.md §8 | `UniStoreTests/BackupSnapshotTests`、`UniStoreTests/LibraryStoreOpenTests`、`UniStoreTests/PeekTests`、`UniStoreTests/SchemaVersionTests` |
| `Packages/UniReaderKit/Sources/UniStore/MirrorApply.swift` | 应用三方合并的结果（方案 `OFFLINE-MIRROR-PLAN.md` §8.3 第 4~5 步）。 | OFFLINE-MIRROR-PLAN.md | `UniStoreTests/MirrorApplyTests`、`UniStoreTests/DetachedExerciseMergeTests` |
| `Packages/UniReaderKit/Sources/UniStore/MirrorBuilder.swift` | 建离线镜像：把一个工作区整份复制到本机（方案 `OFFLINE-MIRROR-PLAN.md` §8.1）。 | OFFLINE-MIRROR-PLAN.md | `UniStoreTests/MirrorBuildTests` |
| `Packages/UniReaderKit/Sources/UniStore/MirrorDiff.swift` | 离线镜像的三方合并：算出「哪些行要写进源盘、哪些要拉回镜像、哪些冲突」。 | OFFLINE-MIRROR-PLAN.md | `UniStoreTests/MirrorDiffTests`、`UniStoreTests/MirrorAlignTests` |
| `Packages/UniReaderKit/Sources/UniStore/MirrorFingerprint.swift` | 离线副本三方合并的行指纹 `MirrorFp`（列规格；跨端契约，与安卓 `MirrorFp.kt` 字节一致）。 | OFFLINE-MIRROR-PLAN.md | `UniStoreTests/MirrorFpTests` |
| `Packages/UniReaderKit/Sources/UniStore/MirrorStore.swift` | 离线镜像的记账层：`sync_base` 基线表、血缘 meta、借出记录的编解码。 | OFFLINE-MIRROR-PLAN.md | `UniStoreTests/MirrorBuildTests` |
| `Packages/UniReaderKit/Sources/UniStore/MirrorSync.swift` | 离线副本（`OFFLINE-MIRROR-PLAN.md`）的几件事，按两个工作区文件夹来做：建副本、估算、干跑、合并、自动推送、找源盘。 | OFFLINE-MIRROR-PLAN.md | `UniStoreTests/MirrorSyncTests`、`UniStoreTests/ImageMirrorTests`、`UniStoreTests/MirrorAutopushTests`、`UniStoreTests/MirrorMultiTests` |
| `Packages/UniReaderKit/Sources/UniStore/NoteKind.swift` | `note.kind` / `board_item.kind` 的各个值，只在这里定义（跨端契约，只许加新值）。 | REQUIREMENTS.md §8 | `UniStoreTests/NoteKindTests` |
| `Packages/UniReaderKit/Sources/UniStore/SQLite.swift` | 极简 SQLite 封装（系统 libsqlite3；Linux 用随包编的 SQLite）：一条连接一把锁，每条语句、每个事务整段在锁里跑完；按位置读 `Row`、按列名读 `NamedRow`。 | REQUIREMENTS.md §8 | `UniStoreTests/NamedRowTests`、`UniStoreTests/SQLiteQueryErrorTests`、`UniStoreTests/StoreConcurrencyTests`、`UniStoreTests/TransactionIsolationTests`、`UniStoreTests/WriteFailureTests` |
| `Packages/UniReaderKit/Sources/UniStore/SQLiteHelpers.swift` | SQL 小工具：占位符、表在不在、取列名、分批、meta 读写。 | REQUIREMENTS.md §8 | `UniStoreTests/SQLiteHelpersTests` |
| `Packages/UniReaderKit/Sources/UniStore/StatsStore.swift` | 工作区统计（MCP `workspace_stats`）：各种数量一律在 SQL 里 COUNT / SUM / GROUP BY 出来，不读正文、不把整张表搬进内存。 | MCP-PLAN.md §38 | — |
| `Packages/UniReaderKit/Sources/UniStore/TableRelations.swift` | 表之间的父子关系（库里的外键）与「删父行时子行怎么办」，只此一份。 | EXERCISE-PLAN.md §33 | `UniStoreTests/TableRelationsTests` |
| `Packages/UniReaderKit/Sources/UniStore/TrashStore.swift` | 回收站的 SQLite 一侧（方案 `BACKUP-PLAN.md §2`）：把「要删掉的那些行」原样搬进一个独立的小库，以及把它们搬回来。 | BACKUP-PLAN.md §2 | `UniCoreTests/TrashTests` |
| `Packages/UniReaderKit/Sources/UniStore/WebAssets.swift` | 网页（静态 HTML 课件，`docs/WEB-DOC-PLAN.md`）的文件层：`<工作区>/Web/<sha256>`，一个文件一份，按内容寻址。 | WEB-DOC-PLAN.md | `UniCoreTests/WebDocTests` |
| `Packages/UniReaderKit/Sources/UniStore/WorkspaceCopy.swift` | 「复制出一份工作区」共用的几步。 | REQUIREMENTS.md §8 | `UniStoreTests/WorkspaceCopyTests`、`UniStoreTests/SnapshotWritersTests` |

### `Packages/UniReaderKit/Sources/UniSync/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniSync/ServerAPI.swift` | 服务器 HTTP 接口的 JSON 结构：App 的 `ServerClient` 解、服务器编，两边同一份（字段名是跨端契约）。 | SERVER-MODE-PLAN.md | `UniSyncTests/SyncPagingAndAPITests` |
| `Packages/UniReaderKit/Sources/UniSync/SyncClient.swift` | 客户端这一侧的同步算法（方案 `SERVER-MODE-PLAN.md §4.2`）：找本地改动、处理推送结果、应用拉下来的行。 | SERVER-MODE-PLAN.md §4.2 | `UniSyncTests/SyncDetachTests`、`UniSyncTests/SyncPagingAndAPITests` |
| `Packages/UniReaderKit/Sources/UniSync/SyncDeleteGuard.swift` | 「删得太多先问」（`SERVER-MODE-PLAN.md §4.6`）：一次推送里的删除超过阈值就先不推，等用户确认。 | SERVER-MODE-PLAN.md §4.6 | `UniSyncTests/SyncDeleteGuardTests` |
| `Packages/UniReaderKit/Sources/UniSync/SyncNotes.swift` | `Notes/` 里文件的同步（Markdown 正文 + 附件）——App 与服务器共用的那一半（方案 `SERVER-MODE-PLAN.md §4.4 / §13.12`，线格式 `PROTOCOL.md §9.5`）。 | SERVER-MODE-PLAN.md §4.4；PROTOCOL.md §9.5 | — |
| `Packages/UniReaderKit/Sources/UniSync/SyncRows.swift` | 同步里「一行」的定位、读取、指纹与写入：服务器与客户端共用（方案 `SERVER-MODE-PLAN.md §4.1`）。 | SERVER-MODE-PLAN.md §4.1；OFFLINE-MIRROR-PLAN.md §4.1 | — |
| `Packages/UniReaderKit/Sources/UniSync/SyncVecWire.swift` | 块向量经服务器同步的线格式（方案 `SEMANTIC-SYNC-PLAN.md`，契约 `PROTOCOL.md §9.7`）。 | SEMANTIC-SYNC-PLAN.md；PROTOCOL.md §9.7 | `UniSyncTests/SyncWireSpikeTests` |
| `Packages/UniReaderKit/Sources/UniSync/SyncWire.swift` | 连接服务器的同步线格式（方案 `SERVER-MODE-PLAN.md §3.3 / §4.2`）：push / pull 的 HTTP 请求体与响应体。 | SERVER-MODE-PLAN.md §3.3；PROTOCOL.md §9 | `UniSyncTests/SyncWireRoundTripTests`、`UniSyncTests/SyncWireSpikeTests`、`spike/android-server-e2e.sh` |

### `Packages/UniReaderKit/Sources/UniSyncClient/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Packages/UniReaderKit/Sources/UniSyncClient/PushSchedule.swift` | 工作区开着时「什么时候推」（方案 `SERVER-MODE-PLAN.md §4.3`；用户定「在线时改完停 2 秒推送」）。 | SERVER-MODE-PLAN.md §4.3 | `UniSyncClientTests/PushScheduleTests` |
| `Packages/UniReaderKit/Sources/UniSyncClient/ServerClient.swift` | 连 UniReader 服务器的 HTTP 客户端（方案 `SERVER-MODE-PLAN.md §3.3`；接口全表在 `server/Sources/UniServerHTTP/ServerApp.swift` 文件头）。 | SERVER-MODE-PLAN.md §3.3 | `spike/server-client-test.sh` |
| `Packages/UniReaderKit/Sources/UniSyncClient/ServerExport.swift` | 「下载为本地工作区…」的 IO 那一半（方案 `SERVER-MODE-PLAN.md §2`「下载为本地工作区」、§13.15）：把一个服务器工作区（本机缓存）另存成一份普通的本地 `.unrd`。 | SERVER-MODE-PLAN.md §2 | `UniSyncClientTests/ServerExportTests`、`spike/server-client-test.sh` |
| `Packages/UniReaderKit/Sources/UniSyncClient/ServerNoteSync.swift` | 服务器同步里笔记文件的那一半（方案 `SERVER-MODE-PLAN.md §4.4 / §13.12`，线格式 `PROTOCOL.md §9.5`）。 | SERVER-MODE-PLAN.md §4.4；PROTOCOL.md §9.5 | `spike/server-client-test.sh` |
| `Packages/UniReaderKit/Sources/UniSyncClient/ServerSyncIO.swift` | 服务器同步里纯 IO 的那一半：一轮同步、上传准备、文件上传下载、本机缓存放哪。 | SERVER-MODE-PLAN.md | `UniSyncClientTests/ServerDetachTests`、`spike/server-client-test.sh` |
| `Packages/UniReaderKit/Sources/UniSyncClient/ServerVectorSync.swift` | 把搜索索引里本机模型算好的块向量传到服务器，给安卓搜索用（方案 `SEMANTIC-SYNC-PLAN.md §3`，线格式 `PROTOCOL.md §9.7`）。 | SEMANTIC-SYNC-PLAN.md §3；PROTOCOL.md §9.7 | — |

### `Sources/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/UniReaderApp.swift` | `AppDelegate`：启动与单实例守卫、打开工作区（`application(_:open:)` → `deliverWorkspace`）与 `unireader://` 链接的投递、阅读窗口的建立与查找、退出。 | NATIVE-TABS-PLAN.md §10；URL-SCHEME-PLAN.md | — |
| `Sources/main.swift` | App 入口：用 AppKit 起 `NSApplication`（不是 SwiftUI 的 `App`）。 | APPKIT-REWRITE-PLAN.md | — |

### `Sources/Agent/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Agent/AgentChat.swift` | 一段 Agent 对话（一个宿主 × 一个工作目录一份）。 | ACP-AGENT-PLAN.md §12 | — |
| `Sources/Agent/AgentChatModels.swift` | Agent 对话用到的几样数据：发给 Agent 的「用户此刻在看什么」`AgentReaderContext`、权限请求、交接摘要、排队消息、配置项。 | ACP-AGENT-PLAN.md | — |
| `Sources/Agent/AgentConfig.swift` | 内置 Agent 面板启动哪个 Agent（`ACP-AGENT-PLAN.md`）。 | ACP-AGENT-PLAN.md | — |
| `Sources/Agent/AgentConnection.swift` | 一个 ACP Agent 子进程（`ACP-AGENT-PLAN.md`）。 | ACP-AGENT-PLAN.md | `UniReaderTests/AgentFakeAgentTests` |
| `Sources/Agent/AgentImageFile.swift` | 从磁盘读一张图片，转成发给 Agent 的样子（纯 ImageIO，可在任何线程调）。 | ACP-AGENT-PLAN.md | — |
| `Sources/Agent/AgentMention+Workspace.swift` | 由工作区里的东西造 `AgentMention`：输入框 `@` 的候选与侧栏「在 Agent 中引用」都走这里。 | ACP-AGENT-PLAN.md §8 | — |
| `Sources/Agent/AgentPanelModel.swift` | Agent 面板的 App 级模型（`ACP-AGENT-PLAN.md`）：总开关、Agent 进程池、对话表。 | ACP-AGENT-PLAN.md | — |
| `Sources/Agent/AgentToolText.swift` | 工具调用输出里给人看的那部分（纯函数，`AgentTranscript.outputText` 存进条目前过一遍；测试 `Tests/UniReaderTests/AgentToolOutputTests.swift`）。 | ACP-AGENT-PLAN.md | `UniReaderTests/AgentToolOutputTests` |
| `Sources/Agent/AgentTranscript.swift` | 对话条目（`AgentItem` / 图片 / 工具调用 / 计划）与把 ACP `session/update` 拼进条目数组的纯函数 `AgentTranscript`。 | ACP-AGENT-PLAN.md | — |

### `Sources/Anim/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Anim/AnimBlockView.swift` | 编辑区里盖在 ```anim 静态图上的实时视图（`ANIM-BLOCK-PLAN.md §1`）：画布 + 底下一行控制条（上一步 / 播放 / 下一步 / 进度 / 步号 / 编辑文字）。 | ANIM-BLOCK-PLAN.md §1 | — |
| `Sources/Anim/AnimPainter.swift` | 分步演示的绘制：两帧之间按物件 id 配对插值（位置、大小、颜色、线的进度），只在一边有的淡入 / 淡出（线是「长出来」）。 | ANIM-BLOCK-PLAN.md §2 | `UniReaderTests/SampleSheetsTests` |
| `Sources/Anim/AnimPlayer.swift` | ```anim 块的播放：走到第几步、补间、自动播放（Mac 与 iOS 的 `AnimBlockView` 共用）。 | ANIM-BLOCK-PLAN.md §1 | — |

### `Sources/App/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/App/AnnotationTrack.swift` | 一类标注在内存（`DocSession` 上的列表）和库之间怎么搬。 | — | `UniReaderTests/AnnotationTrackTests`、自测 `persistRetry` |
| `Sources/App/AppDelegate+Show.swift` | 「让某样东西在某个工作区里显示出来」只有这一份：`show(_ content: TabContent, in:window:activate:)`，日程 / 网页 / 习题是带去处的包装。 | NATIVE-TABS-PLAN.md §10 | 自测 `showContent` |
| `Sources/App/AppFront.swift` | 把 App / 窗口拿到前面的唯一入口（lint 规则 `front-only-here` 查：别处不许直接调 `NSApp.activate` / `makeKeyAndOrderFront`）。 | SELFTEST.md | `UniReaderTests/AppFrontTests` |
| `Sources/App/AppModel+Board.swift` | 画板笔记的平板同步（`BOARD-NOTE-PLAN.md §4`）。 | BOARD-NOTE-PLAN.md §4 | 自测 `padRequests` |
| `Sources/App/AppModel+Exercise.swift` | 平板上的习题（模式2）：平板开一组题用 Mac 上同一份 `ExerciseDeck`，改动推给平板；原题图的渲染来源 `ExerciseImageSource`。 | PROTOCOL.md | 自测 `padExercise` |
| `Sources/App/AppModel+MarkdownPad.swift` | 平板阅读 Markdown 笔记：被跟随的标签是笔记时，把正文和图片表发给平板（`mdNote`）。 | PROTOCOL.md §4.10；MARKDOWN-NOTES-PLAN.md §21 | — |
| `Sources/App/AppModel+PadInput.swift` | 平板发来的输入：手写路由、框选移动 / 缩放、撤销 / 重做与剪贴板、自由文字笔记。 | PROTOCOL.md | 自测 `ink`、自测 `padRequests` |
| `Sources/App/AppModel+PadPush.swift` | 推给平板的：当前页元信息、文档布局与视口。 | PROTOCOL.md | 自测 `padMirror` |
| `Sources/App/AppModel+RadialMenu.swift` | 环形选笔盘与长按检测（Mac 端判，`unireader-pad-digitizer`）。 | PROTOCOL.md | — |
| `Sources/App/AppModel+Scratch.swift` | 草稿纸的落墨链路与三端同步（AppModel 的一块，抽文件是因为 `AppModel.swift` 已近千行）。 | PROTOCOL.md | 自测 `padMirror` |
| `Sources/App/AppModel+Undo.swift` | 撤销 / 重做：页内笔迹 + 文字注解 / 草稿纸笔迹。 | PROTOCOL.md | 自测 `highlightUndo` |
| `Sources/App/AppModel.swift` | App 级单例：持有唯一的 `LANServer`、管理所有打开中的 `DocSession`、决定平板显示哪个会话；本机指针工具 `PointerTool` 与橡皮模式也在这里。 | PROTOCOL.md | `UniReaderTests/DeviceToolsTests` |
| `Sources/App/BackupService.swift` | 工作区资料库的定时备份（方案 `BACKUP-PLAN.md §3`）。 | BACKUP-PLAN.md §3 | 自测 `backupRestore` |
| `Sources/App/BookmarkModel.swift` | 一条书签（规格见 `REQUIREMENTS.md §1.9`）：挂在「某页某处」的、带名字的定位记录，只用来「回到这里」。 | REQUIREMENTS.md §1.9 | — |
| `Sources/App/DataUpgrade.swift` | 工作区菜单「数据升级…」：旧数据改成新写法（先数、确认、再改；第一项习题长链接改短），以后的升级都加在 `steps` 里。 | URL-SCHEME-PLAN.md §7 | `UniReaderTests/DataUpgradeTests` |
| `Sources/App/DeepLinkRouter.swift` | 把解析好的 `unireader://open?…` 链接（`DeepLink`）变成「哪扇窗、哪个标签、翻到哪、展开哪条笔记」。 | URL-SCHEME-PLAN.md | 自测 `padRequests` |
| `Sources/App/DocReader.swift` | 离主线程读 PDF：按路径另开一份 `PDFDocument`（LRU 4 份，自己的串行队列），MCP 与全工作区搜索共用；`session.pdf` 只许主线程碰。 | MCP-PLAN.md §5.3 | `UniReaderTests/DocReaderPickTests` |
| `Sources/App/DocSession+BoardPages.swift` | 分页画板的页操作（`BOARD-NOTE-PLAN.md §9`）：Mac 本机（页面弹层 / 右键）与平板上行（`boardPageAdd` / `boardPageTemplate`）共用这一份。 | BOARD-NOTE-PLAN.md §9 | — |
| `Sources/App/DocSession+InkSelection.swift` | 框选选中项的移动 / 缩放 / 删除，四条路径共用（Mac 阅读区 / 草稿纸视图、平板页内 / 纸上）：算法在 `UniCore` 的 `InkSelection`，这里只包撤销记账。 | INK-PAGING-PLAN.md | 自测 `inkBatch`、自测 `lasso` |
| `Sources/App/DocSession+InkUndo.swift` | `DocSession` 上的撤销记账与应用（栈本身在 `InkUndo.swift`，那边不认识会话、可被 spike 直接测）。 | INK-PAGING-PLAN.md | 自测 `highlightUndo` |
| `Sources/App/DocSession+OCR.swift` | OCR 文本层：读缓存、缺的交给后台 `OCRJobs`、订识别结果、水印块过滤、进度（状态属性留在主类）。 | REQUIREMENTS.md R-OCR-03 | `UniReaderTests/OCRJobsTests` |
| `Sources/App/DocSession+Search.swift` | 全文搜索（T2）：整本书的 OCR 文字 + PDF 自带文字一起搜（`TextSearch`），防抖后台跑。 | SEARCH-PLAN.md | 自测 `findInDoc` |
| `Sources/App/DocSession.swift` | 一个打开中的文档的运行时状态（每扇阅读窗口一个）：页、笔迹、批注等数组与平板相关状态；每个笔点都写的高频状态用不发 `objectWillChange` 的 `Quiet`。 | INK-PAGING-PLAN.md | `UniReaderTests/SessionWorkspaceTests` |
| `Sources/App/DocTabModel+Board.swift` | 画板笔记标签（`BOARD-NOTE-PLAN.md §3.1~3.2`）：装载 / 离开 / 增量对账落库。 | BOARD-NOTE-PLAN.md §3.1~3.2 | `UniReaderTests/BoardSessionTests`、自测 `boardBatch` |
| `Sources/App/DocTabModel+Loading.swift` | 懒装载与「开着的时候文件被换了内容」（`SERVER-MODE-PLAN.md §13.13`）。 | SERVER-MODE-PLAN.md §13.13 | — |
| `Sources/App/DocTabModel+Persistence.swift` | 写库：手写笔迹、笔迹图层、文字批注 / 高亮 / 图片笔记 / 书签、草稿纸。 | — | 自测 `inkBatch` |
| `Sources/App/DocTabModel+RemoteSync.swift` | 服务器同步开着时，开着的文档接收别的设备的改动（S4）：按 `RemoteNoteChanges` 从库里重读对应几类。 | SERVER-MODE-PLAN.md §6 | — |
| `Sources/App/DocTabModel+ScanAlign.swift` | 扫描页对齐的开关、测量与确认（`SCAN-ALIGN-PLAN.md`）。 | SCAN-ALIGN-PLAN.md | — |
| `Sources/App/DocTabModel.swift` | 一个标签的完整状态与落库：标签内容 `content: TabContent`（PDF / 笔记 / 画板 / 习题 / 日程 / 网页 / 图片互斥），会话 `DocSession`。 | NATIVE-TABS-PLAN.md §10 | 自测 `switchContent`、自测 `leaveContent` |
| `Sources/App/ExerciseDeck+Workspace.swift` | 工作区给 `ExerciseDeck`（在 `UniCore`）用的那几样。 iOS 版也编。 | EXERCISE-PLAN.md | — |
| `Sources/App/ExerciseOriginal.swift` | 练习时的「看原题」：把题目在 PDF 页上的那一块（`payload.region`，没有就整页）现渲出来，不存图。 iOS 版也编。 | EXERCISE-PLAN.md §26 | `UniReaderTests/ExerciseOriginalKeyTests` |
| `Sources/App/ExerciseScratch.swift` | 题目草稿纸（`EXERCISE-PLAN.md §29`，用户 2026-11-14 定）：一道题一张草稿纸，随时能写、交卷后也能接着写，只跟着这道题。 iOS 版也编。 | EXERCISE-PLAN.md §29 | `UniReaderTests/ExerciseScratchLeaseTests` |
| `Sources/App/FormulaRecognition.swift` | 手写公式识别的设置：视觉接口的地址、模型名（偏好设置）与密钥（钥匙串）；识别没做成时给用户看的那句话。 | HANDWRITING-MATH-PLAN.md §9 | `UniReaderTests/FormulaSheetTests` |
| `Sources/App/ImageThumbCache.swift` | 图片笔记的缩略图缓存（气泡 / Inspector / 编辑器共用）：后台解码，解好了经 `loaded` 发出是哪个文件。 | — | `UniReaderTests/ImageThumbSignalTests` |
| `Sources/App/DocSession+Scratch.swift` | 草稿纸的落墨、擦除与增删纸，Mac 的 `AppModel+Scratch` 与 iOS 版共用。 | IOS-PLAN.md §3 | 自测 `ink`、iOS 自测「草稿纸」 |
| `Sources/App/DocSession+Layers.swift` | 图层的增删排序（删之前先归档进回收站），Mac 图层面板与 iOS 版共用。 | BACKUP-PLAN.md §2.4、IOS-PLAN.md | iOS 自测「图层」 |
| `Sources/App/InkClipboard+Pasteboard.swift` | 笔迹剪贴板读写系统剪贴板（内容的编解码在 `UniCore` 的 `InkClipboard`）。 | INK-PAGING-PLAN.md | — |
| `Sources/App/InkColor+AppKit.swift` | `InkColor` 换成屏幕上用的颜色（sRGB，同页图色彩空间）；要 AppKit，所以不在 `UniCore`。 | INK-PAGING-PLAN.md | — |
| `Sources/App/JumpHistoryPanel.swift` | 跳转历史浮窗的摆位与开关（本端记忆：`UserDefaults`，不落库、不上线）。 | — | — |
| `Sources/App/LocalOCR.swift` | 本机 OCR 服务（仓库 https://github.com/xVanTuring/ocr-services ，PP-OCRv6 跑在 MLX 上）的后端参数。 | REQUIREMENTS.md | `spike/ocr-local-test.swift` |
| `Sources/App/MemoryDiag.swift` | 进程真实内存的诊断汇总（设置页「渲染」区块显示；排查时也可以直接打印 `MemoryDiag.report()`）。 | — | — |
| `Sources/App/MirrorMonitor.swift` | 离线副本在工作区这一级的提示与自动推送：一个工作区一个，不论开着几个标签。 | OFFLINE-MIRROR-PLAN.md | 自测 `mirrorPush` |
| `Sources/App/NSView+SafeCursorRect.swift` | `addCursorRect` 的唯一入口：矩形不能用就跳过（lint `cursor-rect` 查直接调用）。 | — | — |
| `Sources/App/NoteBubbleMetrics.swift` | 笔记展开气泡的尺寸口径（文字笔记 / 图片笔记共用）。 | MARKDOWN-NOTES-PLAN.md | — |
| `Sources/App/NoteFileWatcher.swift` | 盯住笔记目录里文件的增删改名（FSEvents）：外部编辑器改了正文，开着的那篇跟着变；增删改名触发重扫。 | MARKDOWN-NOTES-PLAN.md | — |
| `Sources/App/NoteMarkdown.swift` | 笔记正文是 Markdown 源（编辑器与页面气泡都用 Markdown 引擎包 markdown-engine-native 画：编辑 `MarkdownEditorView`、气泡 `MarkdownStaticView`）。 | MARKDOWN-NOTES-PLAN.md | `UniReaderTests/NoteMarkdownTests` |
| `Sources/App/OCR.swift` | 落进 `ocr_page.payload` 的 JSON 形态（跨平台契约）：原始页点尺寸 + 归一化文本框数组。 | REQUIREMENTS.md | — |
| `Sources/App/OCRBackend.swift` | 设置里选中的那个 OCR 引擎。 | REQUIREMENTS.md | — |
| `Sources/App/OCRJobs.swift` | 工作区级的后台 OCR：排队、出图（每本书自己一份 `PDFDocument`）、调接口、落库；标签关了照跑，阅读区看到的页插队先跑，库里已有的页跳过。 | REQUIREMENTS.md R-OCR-03 | `UniReaderTests/OCRJobsTests` |
| `Sources/App/OCRFlow.swift` | OCR 行的「文字流」分析：把一页的行聚成列/块分组（同组 = 空间上连续、可作一段连续选择的块）。 | REQUIREMENTS.md | — |
| `Sources/App/OpenTrace.swift` | 一次「打开文档」的分段计时：同步装载每一步多久、后台的活什么时候到；写 ws 日志，同一份进设置 › 诊断的台账。 | — | 自测 `openTimings` |
| `Sources/App/PadRenderService.swift` | 平板 / 参考窗按需取的图：页图（`/page.png`）、参考文档元信息（`/docmeta`）、画板与笔记上的图（`/image`）、习题原题图（`/exercise.png`）。 | CLEANUP-PLAN.md | `UniReaderTests/PadRenderServiceTests` |
| `Sources/App/PaddleOCR.swift` | PP-OCRv6 异步 job 客户端（逐页图片提交）。 | REQUIREMENTS.md | `UniReaderTests/OCRParseTests`、`spike/ocr-local-test.swift` |
| `Sources/App/PageBitmap.swift` | PDF 页位图渲染原语（纯 CoreGraphics，不碰 AppKit → 任意线程可用）。 | PDF-VIEWER-REBUILD-PLAN.md | `UniReaderTests/NightInvertTests`、`UniReaderTests/RotatedPageRenderTests` |
| `Sources/App/PageDiskCache.swift` | 平板页图的磁盘缓存：编码好的页图字节原样落 `~/Library/Caches/<bundleid>/padpage/`，跨换文档、关窗、重启都还在。 | PDF-VIEWER-REBUILD-PLAN.md | `UniReaderTests/PageDiskCacheTests` |
| `Sources/App/PageGeometry.swift` | 页坐标几何：PDFKit 原生页空间与显示归一化坐标（0~1、左上原点、含旋转与扫描页对齐）互转。 | PDF-VIEWER-REBUILD-PLAN.md | — |
| `Sources/App/PageLayout.swift` | fit-width 连续布局（纯数学）。 | PDF-VIEWER-REBUILD-PLAN.md | `UniReaderTests/PageLayoutTests` |
| `Sources/App/PageRenderEngine.swift` | 页图渲染引擎：单串行后台队列 + 限容 NSCache。 | PDF-VIEWER-REBUILD-PLAN.md | — |
| `Sources/App/PageSnipRender.swift` | 框选截图的出图：按 `PageSnip` 的切片走 `PageBitmap.renderTile` 重新渲染（不截屏幕）。 | PDF-VIEWER-REBUILD-PLAN.md | — |
| `Sources/App/PersistResult.swift` | 「内存为准、增量落库」写完之后怎么记账：写成功的才记进已落库快照，没写成的留着下次补写。 | — | 自测 `persistRetry` |
| `Sources/App/Prefs.swift` | 偏好设置按键订阅。 | — | `UniReaderTests/PrefsTests`、自测 `prefsFollow` |
| `Sources/App/QuickOpenItem.swift` | ⌘P 快速打开里的一条：PDF / Markdown 笔记 / 画板 / 习题的一组、单道题、目录项、正文命中。 | QUICK-OPEN-PLAN.md | — |
| `Sources/App/RefWindowModel.swift` | 参考窗（只读浮窗）的状态与文档持有。 | REF-WINDOW-PLAN.md；PROTOCOL.md | — |
| `Sources/App/ScanAlign.swift` | 扫描页对齐（`SCAN-ALIGN-PLAN.md`）的纯逻辑：每页变换、参数表编解码、像素测量、定中心。 | SCAN-ALIGN-PLAN.md | `UniReaderTests/ScanAlignTests`、`spike/scan-align-real.swift` |
| `Sources/App/ScanAlignRunner.swift` | 扫描页对齐的「整篇测一遍」（方案 §6）：按原始显示空间出灰度图 → `ScanAlignDetector` → `ScanAlignSolver`。 | SCAN-ALIGN-PLAN.md | — |
| `Sources/App/ScanEnhance.swift` | 扫描页增强（2026-09-23 加）：只在出图时处理，不改 PDF。 | SCAN-ENHANCE-PLAN.md | `spike/scan-enhance-look.swift` |
| `Sources/App/Shortcuts.swift` | 快捷键映射表（默认值 + 用户改动，存 `UserDefaults`）：按键 `KeyCombo`、可改的动作 `ShortcutAction`；改了发 `changed` 让主菜单重设。 | — | `UniReaderTests/ShortcutReservedTests` |
| `Sources/App/TOCEntry+PDF.swift` | 从 PDF 自带目录读出 `TOCEntry`（要 PDFKit，所以不在 `UniCore`）。 | — | — |
| `Sources/App/TabContent+Workspace.swift` | 这一处在工作区里还开得出来吗（文档删了、笔记 / 画板 / 网页没了、图片不在了 → 否）：恢复标签组与前进后退共用。 | — | — |
| `Sources/App/TabsModel+Navigation.swift` | 工具栏「返回」/ ⌘[ ⌘] 的跨标签历史：`NavPlace` = 哪个标签里的什么内容 + PDF 的页内位置。 | NATIVE-TABS-PLAN.md §9.2 | — |
| `Sources/App/TabsModel.swift` | 一扇阅读窗口里的那个标签，以及打开（`place`）/ 存档恢复 / 返回历史这些标签一级的规矩。 | NATIVE-TABS-PLAN.md §10 | 自测 `tabsKeepFrame`、自测 `tabsRestore` |
| `Sources/App/TextSearch.swift` | ⌘F 全文搜索（T2）。 | SEARCH-PLAN.md | `UniReaderTests/TextSearchTests`、自测 `findInDoc` |
| `Sources/App/UpdaterService.swift` | Sparkle 2 的 SwiftUI-friendly 薄封装（参考同作者 Perch 项目的 `UpdaterService`，简化版）。 | agents/BUILD-DETAILS.md | — |
| `Sources/App/WebDocFiles.swift` | 网页「按路径取文件」的那一层：内嵌显示（`WebDocSchemeHandler`）与本机浏览器服务共用，同一个路径两边回同样的内容。 | WEB-DOC-PLAN.md §3 | — |
| `Sources/App/WebDocLocalServer.swift` | 「在浏览器中打开」用的本机静态服务（`docs/WEB-DOC-PLAN.md §3.2`）：只听 127.0.0.1，端口由系统给，第一次用到时才起，App 退出就没了。 | WEB-DOC-PLAN.md §3.2 | `UniReaderTests/MainThreadIOTests` |
| `Sources/App/WorkspaceError.swift` | 工作区里一次写操作没做成的原因：这几种的话是写给用户看的；库 / 文件系统的错误原样往上抛。 | — | `UniReaderTests/WorkspaceFailureTests` |
| `Sources/App/WorkspaceEvent.swift` | 工作区里的领域变化。 | — | `UniReaderTests/WorkspaceEventTests` |
| `Sources/App/WorkspaceManager+AgentContext.swift` | Agent 上下文的执行层（`ACP-AGENT-PLAN.md §12`）：`agent_context` 表的读写。 | ACP-AGENT-PLAN.md §12 | — |
| `Sources/App/WorkspaceManager+AgentMemory.swift` | Agent 记忆与对话记录的执行层（`ACP-AGENT-PLAN.md §21–22`）：`agent_memory`、`agent_turn` 两张表（v25）的读写。 | ACP-AGENT-PLAN.md §21–22 | — |
| `Sources/App/WorkspaceManager+Annotations.swift` | 批注类数据的读写：手写笔迹、草稿纸、笔迹图层、笔记类型、文字注解、高亮、书签、图片笔记、旧版 AI 会话绑定。 | — | `UniReaderTests/BadInkLayerIdTests`、`UniReaderTests/ImageFilesArrivedTests` |
| `Sources/App/WorkspaceManager+Board.swift` | 画板笔记的执行层（`BOARD-NOTE-PLAN.md §3`）：`board_note` / `board_item` 两张表的读写 + 侧栏列表。 | BOARD-NOTE-PLAN.md §3 | — |
| `Sources/App/WorkspaceManager+DeepLink.swift` | 指到这个工作区里某处的 `unireader://` 链接只有这一份拼法（复制链接、补全、MCP、Agent 上下文、网页查询共用）。 | URL-SCHEME-PLAN.md | `UniReaderTests/DeepLinkBuilderTests` |
| `Sources/App/WorkspaceManager+Documents.swift` | 书库里的文档：增删改名、分组、排序、扫描页对齐、阅读进度、拷进 / 移出工作区、重定位与合并、文件信息。 | — | 自测 `import` |
| `Sources/App/WorkspaceManager+Exercise.swift` | 习题的执行层：`exercise` / `exercise_attempt` 两张表的读写 + 侧栏的数；唯一写路径，MCP 与练习界面都走它。 | — | — |
| `Sources/App/WorkspaceManager+Markdown.swift` | 工作区里的 Markdown 笔记：源（内建 + 引用）、扫描、读写、导入（`MARKDOWN-NOTES-PLAN.md §4/§8`）。 | MARKDOWN-NOTES-PLAN.md §4 | `UniReaderTests/NoteAliasTests` |
| `Sources/App/WorkspaceManager+Mirror.swift` | 离线镜像在窗口层的入口（方案 `OFFLINE-MIRROR-PLAN.md`）。 | OFFLINE-MIRROR-PLAN.md | 自测 `mirrorMerge` |
| `Sources/App/WorkspaceManager+NoteEdit.swift` | Markdown 笔记的增删改：新建、改名、挪目录（联动改链接）、删除（`MARKDOWN-NOTES-PLAN.md`）。 | MARKDOWN-NOTES-PLAN.md | `UniReaderTests/MarkdownSaveFailureTests` |
| `Sources/App/WorkspaceManager+NoteImport.swift` | 把现有笔记目录复制进工作区、引用转为导入。 | MARKDOWN-NOTES-PLAN.md | — |
| `Sources/App/WorkspaceManager+Order.swift` | 侧栏拖拽排出来的手动顺序（`SIDEBAR-DRAG-PLAN.md`，用户 2026-10-31 要求）。 | SIDEBAR-DRAG-PLAN.md | — |
| `Sources/App/WorkspaceManager+Schedule.swift` | 日程的执行层（`SCHEDULE-PLAN.md`）：`schedule_plan`、`schedule_item` 两张表（v26）的读写。 | SCHEDULE-PLAN.md | — |
| `Sources/App/WorkspaceManager+TOCReview.swift` | 自建目录（note kind=7）与回顾点（note kind=8）的读写（`TOC-REVIEW-PLAN.md`）。 | TOC-REVIEW-PLAN.md | — |
| `Sources/App/WorkspaceManager+Trash.swift` | 回收站的执行层（方案 `BACKUP-PLAN.md §2`）。 | BACKUP-PLAN.md §2 | — |
| `Sources/App/WorkspaceManager+Web.swift` | 网页（静态 HTML 课件，`docs/WEB-DOC-PLAN.md`）的执行层：导入 / 改名 / 删除 / 清理文件 + 页面存的数据（`web_kv`）。 | WEB-DOC-PLAN.md | — |
| `Sources/App/WorkspaceManager+WebQuery.swift` | 网页里 `unireader.query(name, args)` 的查询部分（`docs/WEB-DOC-PLAN.md §5.1`）：只读，查工作区里的习题库与做题状态。 | WEB-DOC-PLAN.md §5.1 | — |
| `Sources/App/WorkspaceManager.swift` | 一个工作区（`.unrd` 包）= 一个实例：持有它的 `LibraryStore`、书库与笔记源、各类执行层（按主题拆在 `WorkspaceManager+*`）。 | REQUIREMENTS.md §8 | — |
| `Sources/App/WorkspaceRegistry.swift` | 工作区登记表：同一路径只开一个 `WorkspaceManager`（引用计数，最后一扇窗关掉就关库）；本机全局的「最近工作区」`RecentWorkspace`。 | REQUIREMENTS.md §8.1 | 自测 `missingRecent`、自测 `registryWindows` |

### `Sources/MCP/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/MCP/ExerciseInkRender.swift` | 老版手写小画板存下的作答手写怎么出图（MCP `render_exercise_answer` 与「让 Agent 批改」共用）。 | EXERCISE-PLAN.md §29 | `UniReaderTests/ExerciseFreeAnswerTests` |
| `Sources/MCP/MCPBoardRender.swift` | 画板出图（MCP `render_board`，`BOARD-NOTE-PLAN.md §10`，用户 2026-11-12：Agent 看不到画板上手写的东西）。 | BOARD-NOTE-PLAN.md §10 | — |
| `Sources/MCP/MCPFacade+Annotations.swift` | 改已有的批注（MCP `update_annotations`）：文字笔记、高亮、书签、图片说明一次改完，有一条不合规就整批不改。 | MCP-PLAN.md §32 | 自测 `mcpUpdateAnnotations` |
| `Sources/MCP/MCPFacade+Board.swift` | 画板笔记（`BOARD-NOTE-PLAN.md §10`，用户 2026-11-12）：列出、出图、打开。 | BOARD-NOTE-PLAN.md §10 | — |
| `Sources/MCP/MCPFacade+Exercises.swift` | 习题（`EXERCISE-PLAN.md §3`）的 MCP 门面：导入 / 列出 / 改 / 删。 | EXERCISE-PLAN.md §3 | 自测 `mcpImport` |
| `Sources/MCP/MCPFacade+Links.swift` | MCP `links`（`KNOWLEDGE-LINKS-PLAN.md §6`）的主线程那一半：认「看的是谁」、算它此刻链出去的（实时正文），给端点拼 DTO。 | KNOWLEDGE-LINKS-PLAN.md §6 | — |
| `Sources/MCP/MCPFacade+Markdown.swift` | Markdown 笔记的结构类操作（`MARKDOWN-NOTES-PLAN.md §15–16`）：改名 / 挪目录 / 换源、挪整个目录、删除、打开、查链接。 | MARKDOWN-NOTES-PLAN.md §15–16 | — |
| `Sources/MCP/MCPFacade+Import.swift` | 批量导入碰 App 状态的那一半：`import_markdown`（覆盖前存盘、覆盖后推新正文给编辑区）、`create_markdown` 的覆盖、`add_note_source`、网页按标题覆盖 / 跳过。 | MCP-PLAN.md §41 | 自测 `mcpImports` |
| `Sources/MCP/MCPFacade+Search.swift` | 全工作区搜索（MCP `search`，`SEARCH-PLAN.md`）的主线程那一半：认工作区、抄下来源清单；查完给命中补链接。 | SEARCH-PLAN.md | — |
| `Sources/MCP/MCPFacade+View.swift` | 读取类工具的目标解析、get_current_view、goto。 | MCP-PLAN.md | 自测 `mcpSchemas` |
| `Sources/MCP/MCPFacade.swift` | 全项目唯一碰 App 活状态的 MCP 入口（`@MainActor`）：把窗口、标签、`DocSession`、工作区拼成给 Agent 的 DTO，只拼装、不读 PDF。 | MCP-PLAN.md §5.1 | — |
| `Sources/MCP/MCPPageMarks.swift` | `render_page` 的 `include_marks`：把这一页上的手写笔迹和高亮叠画在页图上，让 Agent 看到书上的作答。 | EXERCISE-PLAN.md §2.4 | — |
| `Sources/MCP/MCPResources.swift` | MCP 资源（方案 §8，批 2）：给支持资源的客户端一个「把某页当附件拖进上下文」的入口。 | MCP-PLAN.md | — |
| `Sources/MCP/MCPServer.swift` | MCP 服务本体：监听 → 最小 HTTP → 口令 / Origin 校验 → 会话 → `MCPDispatcher`；口令 `MCPToken` 与调用记录；与 `LANServer` 不共用端口和队列。 | MCP-PLAN.md §4 | `UniReaderTests/MCPServerTests` |
| `Sources/MCP/MCPTools+AgentContext.swift` | 批 5：Agent 上下文（`ACP-AGENT-PLAN.md §12`）。 | ACP-AGENT-PLAN.md §12 | — |
| `Sources/MCP/MCPTools+Anim.swift` | ```anim 分步演示块的工具（`ANIM-BLOCK-PLAN.md §4.4`，2026-11-13）：写法说明 + 出图查错。 | ANIM-BLOCK-PLAN.md §4.4 | — |
| `Sources/MCP/MCPTools+Board.swift` | 画板笔记的工具（`BOARD-NOTE-PLAN.md §10`，2026-11-12）：`list_boards` / `render_board` / `open_board`。 | BOARD-NOTE-PLAN.md §10 | — |
| `Sources/MCP/MCPTools+Document.swift` | 批 1：`list_documents` / `open_document` / `get_document` / `read_pages`（方案 §7.4 ~ §7.7）。 | MCP-PLAN.md | — |
| `Sources/MCP/MCPTools+ExerciseGrading.swift` | 习题工具：作答记录与批改（`EXERCISE-PLAN.md §11.4`）。 | EXERCISE-PLAN.md §11.4 | — |
| `Sources/MCP/MCPTools+Exercises.swift` | 批 4：习题（`EXERCISE-PLAN.md §3`）。 | EXERCISE-PLAN.md §3 | — |
| `Sources/MCP/MCPTools+Graph.swift` | ```grapher 函数图形块的工具（`GRAPHER-BLOCK-PLAN.md §7`，2026-12-07）：写法说明 + 出图查错。 | GRAPHER-BLOCK-PLAN.md §7 | `UniReaderTests/GraphToolTests` |
| `Sources/MCP/MCPTools+Links.swift` | MCP `links`（`KNOWLEDGE-LINKS-PLAN.md §6`）：笔记、书页、批注之间的关联——一个对象链到哪、被谁引用；或整个工作区的全部关联。 | KNOWLEDGE-LINKS-PLAN.md §6 | — |
| `Sources/MCP/MCPTools+Markdown.swift` | Markdown 笔记的读写工具：`list_markdown_notes` / `read_markdown` / `edit_markdown` / `update_markdown` / `create_markdown` 等。 | MCP-PLAN.md §19；MARKDOWN-NOTES-PLAN.md §14 | — |
| `Sources/MCP/MCPTools+Memory.swift` | 批 7（2026-11-13）：Agent 记忆与对话记录（`ACP-AGENT-PLAN.md §21–22`）。 | ACP-AGENT-PLAN.md §21–22 | — |
| `Sources/MCP/MCPTools+Notes.swift` | 批 3：`add_bookmark` / `add_note` / `add_highlight`（方案 §7.13 / §9）。 | MCP-PLAN.md | — |
| `Sources/MCP/MCPTools+Reader.swift` | 批 2：`get_current_view` / `goto` / `list_annotations`（方案 §7.10 ~ §7.12）。 | MCP-PLAN.md | — |
| `Sources/MCP/MCPTools+Schedule.swift` | 批 8（2026-11-13）：日程（`SCHEDULE-PLAN.md §6`）。 | SCHEDULE-PLAN.md §6 | — |
| `Sources/MCP/MCPTools+Search.swift` | 全工作区搜索（MCP `search`，`SEARCH-PLAN.md`，2026-11-12）：一次查 PDF 每页文字、Markdown 笔记、批注、习题、Agent 上下文。 | SEARCH-PLAN.md | — |
| `Sources/MCP/MCPTools+Skill.swift` | MCP `get_skill`：不给主题回总览与主题清单，给了回那一篇（内容在 `MCPSkills`）。 | MCP-PLAN.md §40 | 自测 `mcpReadSchemas` |
| `Sources/MCP/MCPTools+Stats.swift` | 统计工具 `workspace_stats`：书库与阅读进度、批注、笔记、画板、习题等各种数量。 | MCP-PLAN.md §38 | — |
| `Sources/MCP/MCPTools+TOCReview.swift` | 自建目录（`set_toc`）与回顾点（`list_reviews` / `add_reviews` / `update_reviews` / `delete_reviews`）。 | TOC-REVIEW-PLAN.md §4 | — |
| `Sources/MCP/MCPTools+Web.swift` | 批 9（2026-11-19）：网页（静态 HTML 课件，`WEB-DOC-PLAN.md §7.1`）。 | WEB-DOC-PLAN.md §7.1 | — |
| `Sources/MCP/MCPTools+Import.swift` | 2026-12-21：`import_markdown` / `add_note_source` 两个工具与导入结果的说明文字。 | MCP-PLAN.md §41 | 自测 `mcpImports` |
| `Sources/MCP/MCPTools+Materials.swift` | 2026-12-21：`import_materials`——按清单依次导笔记目录、网页目录、题库文件，逐项报结果。 | MCP-PLAN.md §41 | 自测 `mcpImports` |
| `Sources/MCP/MCPTools+Workspace.swift` | 批 1：`get_state` / `list_workspaces` / `open_workspace`（方案 §7.1 ~ §7.3）。 | MCP-PLAN.md | — |
| `Sources/MCP/MCPTools.swift` | 工具目录的装配（方案 §7）。 | MCP-PLAN.md | 自测 `mcpReadSchemas` |

### `Sources/Markdown/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Markdown/AnimBlocks.swift` | 笔记里的 ```anim 分步演示块（`ANIM-BLOCK-PLAN.md`）。 | ANIM-BLOCK-PLAN.md | — |
| `Sources/Markdown/FencedBlocks.swift` | 笔记里「画成图、还能操作」的围栏块（```grapher / ```anim）：引擎包的自定义块 `NoteCustomBlocks`，编辑区盖可操作视图、只读处画静态图。 | GRAPHER-BLOCK-PLAN.md；ANIM-BLOCK-PLAN.md | `UniReaderTests/BlockPictureScaleTests` |
| `Sources/Markdown/FoldableBlockView.swift` | 笔记编辑区里 ```grapher / ```anim 块的折叠（`GRAPHER-BLOCK-PLAN.md §8`，用户 2026-12-07 定：默认展开、记住状态）。 | GRAPHER-BLOCK-PLAN.md §8 | `UniReaderTests/FoldableBlockViewTests` |
| `Sources/Markdown/GrapherBlocks.swift` | 笔记里的 ```grapher 图形块（方案见 `GRAPHER-BLOCK-PLAN.md`）。 | GRAPHER-BLOCK-PLAN.md | — |
| `Sources/Markdown/LatexCheck.swift` | Agent 写进来的公式能不能画出来（用户 2026-11-17：给 Agent 加 LaTeX 约束，避免写出渲染不了的公式；不支持的命令以后按需要再加）。 | MARKDOWN-NOTES-PLAN.md | — |
| `Sources/Markdown/MathPopover.swift` | 编辑时不展开的长公式：点它 / 选中按回车弹框改，框里实时预览、写错有提示（引擎 `onMathClick` / `replaceMath`），设置开关键也在这里。 | MARKDOWN-NOTES-PLAN.md §30 | `UniReaderTests/MathPopoverTests` |
| `Sources/Markdown/LinkURLPopover.swift` | 编辑时收成图标的链接地址：点图标弹框改（引擎 `onLinkURLClick`），设置开关键也在这里。 | MARKDOWN-NOTES-PLAN.md §29 | `UniReaderTests/NoteLinkDisplayTests` |
| `Sources/Markdown/MarkdownLook.swift` | UniReader 对 Markdown 引擎包（markdown-engine-native）的公共配置：外观（系统颜色、标题尺度、阅读背景）、菜单文字。iOS 版也编。 | MARKDOWN-NOTES-PLAN.md §27 | `UniReaderTests/NoteReadingBackgroundTests` |
| `Sources/Markdown/MarkdownNoteEditor.swift` | 批注正文 / 图片说明编辑框的几样公共小东西（编辑框本身是引擎包的 `MarkdownEditorView`，由 `MarkdownEditorHost` 装进弹窗）。 | MARKDOWN-NOTES-PLAN.md | `UniReaderTests/NoteCodeColorTests` |
| `Sources/Markdown/SnapshotCache.swift` | 笔记里自定义块（```anim / ```grapher）的静态图缓存（键含出图用到的全部输入，满了整个清掉）。 | MARKDOWN-NOTES-PLAN.md | `UniReaderTests/SnapshotCacheTests`、`UniReaderTests/BlockPictureScaleTests` |
| `Sources/Markdown/StaticMarkdownView.swift` | 只读的 Markdown 正文（Agent 面板的回复 / 思考过程 / 用户消息，习题的题干 / 选项 / 解析，日程说明；`ACP-AGENT-PLAN.md` A3）。 | ACP-AGENT-PLAN.md | `UniReaderTests/SampleSheetsTests`、`UniReaderTests/AgentWideTableScrollTests` |
| `Sources/Markdown/WorkspaceWikiIndex.swift` | 笔记里的 `[[…]]` 指向什么、`![[…]]` 附件是哪个文件。 | MARKDOWN-NOTES-PLAN.md §3 | `UniReaderTests/NoteLinkOpenTests` |
| `Sources/Markdown/WorkspaceWikiIndex+Engine.swift` | 双链索引给 Markdown 引擎用的那一半：`wikiInfo`、图片找法、点链接。本体不碰引擎，iOS 版也编。 | MARKDOWN-NOTES-PLAN.md §3 | `UniReaderTests/NoteLinkOpenTests` |

### `Sources/Reader/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Reader/EditSurface.swift` | 编辑菜单（撤销 / 重做 / 剪切 / 拷贝 / 粘贴 / 删除 / 全选）与阅读区单键快捷键的落点。 | APPKIT-REWRITE-PLAN.md | 自测 `editMenu` |
| `Sources/Reader/InkRenderCG.swift` | 笔迹绘制的 CoreGraphics 版（AppKit 阅读区用，`APPKIT-REWRITE-PLAN.md` §3）。 | APPKIT-REWRITE-PLAN.md | 自测 `scrollInk` |
| `Sources/Reader/NightMode.swift` | 夜间模式：全 App 一个偏好（各阅读区 / 参考窗 / 草稿纸自己听 `NightMode.changes` 换图）。 | APPKIT-REWRITE-PLAN.md | 自测 `prefsFollow` |
| `Sources/Reader/PageMarksLayer.swift` | 一页的标记层（在页图之上、笔迹之下）：文字高亮、文字批注的标记、搜索命中、OCR 调试块。 | APPKIT-REWRITE-PLAN.md | `UniReaderTests/PageMarksLayerTests`、自测 `marks`、自测 `matchPulse` |
| `Sources/Reader/RadialMenuNSView.swift` | 环形选笔盘（平板长按呼出，页锚定于笔尖处；纯显示，扇区判定由 Mac 按笔位算好放进 `RadialState.highlight`）。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/ReaderBubbleViews.swift` | 页面上展开的笔记气泡：正文用引擎包的只读视图（`BubbleMarkdown`），放得下时不接滚轮。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/ReaderLayers.swift` | 每页的图层树（页图 / 贴片 / 笔迹 / 正在写的那一笔）：基类 `QuietLayer` / `QuietShapeLayer` 一律没有隐式动画（零闪烁纪律）。 | PDF-VIEWER-REBUILD-PLAN.md §3 | `UniReaderTests/LiveInkBoxTests`、自测 `ink`、自测 `inkHandoff`、自测 `inkFullPage`、自测 `scrollInk`、自测 `liveOnNewPage` |
| `Sources/Reader/ReaderOverlayView.swift` | 阅读区上方的覆盖层（屏幕点坐标）：框选路径与手柄、橡皮圈、平板笔尖、长按进度环、环形选笔盘、截图框、提示条；图钉与笔记卡片住在 `floatHost`。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/ReaderPinView.swift` | 页面上的一枚图钉（文字批注 / 图片笔记 / 草稿纸 / 书签缎带），浮在阅读区上方的覆盖层里（`ReaderOverlayView`）， 屏幕点固定尺寸，不随页面缩放（与 SwiftUI 版一样）。 | APPKIT-REWRITE-PLAN.md | 自测 `overlayPins` |
| `Sources/Reader/ReaderScrollView.swift` | 阅读区的 clip view：内容比可见区窄时水平居中（缩小到 fit 以下、或画板页边之外还有余量时）。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/ReaderSupportTypes.swift` | 阅读区的几样纯数据类型（2026-09 从原 SwiftUI 版各视图文件里搬出来，内容未改）。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/ReaderView+Formula.swift` | 框选的笔迹识别成公式：右键菜单的两项、走视觉接口（带上这一页的文字）/ 交给 Agent 两条流程、结果存成文字笔记。 | HANDWRITING-MATH-PLAN.md §9 | 自测 `formula` |
| `Sources/Reader/ReaderView+Actions.swift` | 阅读区里的「动作」：批注 / 高亮 / 图片笔记 / 书签 / 草稿纸 / 复制链接 / 卡片与图钉提交 / 问 Agent。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/ReaderView+Canvas.swift` | 画板模式：页边软边界的生长与补偿（v12；做法沿用原 SwiftUI 版，2026-09 改写成 AppKit）。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/ReaderView+Follow.swift` | 滚动锚点：本机滚动上报（节流）、接收别处发来的锚点（平板 / 目录 / 搜索 / 跳转）并平滑跟随。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/ReaderView+Input.swift` | 阅读区输入：鼠标按指针工具分派、键盘、拖放（`MouseTrack` 记一次拖拽）；也实现 `EditSurface`。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/ReaderView+Lasso.swift` | 笔迹框选（指针工具 = 框选，仅页内）：拖空白自由框选、拖选中框内移动、拖手柄缩放。 | APPKIT-REWRITE-PLAN.md | 自测 `lasso` |
| `Sources/Reader/ReaderView+Marks.swift` | 坐标换算 + 标记层（高亮 / 批注标记 / 搜索命中 / 选区）的刷新。 | APPKIT-REWRITE-PLAN.md | 自测 `marks` |
| `Sources/Reader/ReaderView+Menus.swift` | 右键菜单与两个弹出气泡（高亮操作 / 书签），全部系统控件（`NSMenu` / `NSPopover` / `NSSegmentedControl` / `NSButton`）。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/ReaderView+Overlay.swift` | 覆盖层的摆放：图钉 / 气泡（屏幕固定尺寸，跟着页面走）+ 框选 / 截图 / 平板笔尖等临时形状。 | APPKIT-REWRITE-PLAN.md | 自测 `overlayPins` |
| `Sources/Reader/ReaderView+Pages.swift` | 阅读区不挑平台的一半：布局来源、哪些页建图层、笔迹层怎么画怎么交接。iOS 版的 `ReaderView` 也编。 | APPKIT-REWRITE-PLAN.md、IOS-PLAN.md §3 | 自测 `scrollInk`、`inkHandoff` |
| `Sources/Reader/ReaderView+Render.swift` | 出图调度（硬指标 1/2：后台出图 + 预缓存；纪律：白纸占位、只替换不清空）。 | APPKIT-REWRITE-PLAN.md | 自测 `tiles` |
| `Sources/Reader/ReaderView+Snip.swift` | 框选截图：⌥ 拖框一块，松手弹菜单（问 Agent / 复制图片 / 存为图片笔记）；⌥⇧ 拖直接存图片笔记。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/ReaderView+TextSelect.swift` | 文字选择：原生文字页走 PDFKit 的选择引擎，扫描页走 OCR 行内字符级选择。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/ReaderView+Zoom.swift` | 缩放（硬指标 3/4：锚定，不跳位、不闪烁）。 | APPKIT-REWRITE-PLAN.md | 自测 `wheelZoom` |
| `Sources/Reader/PageImageSlots.swift` | 一处页图显示（阅读区 / 参考窗 / 草稿纸页底图）攥着的整页页图：宽度策略、请求 + 迟到守门、声明要哪些键、汇报持有量，三处共用。 | CLEANUP-PLAN.md | 自测 `tiles` / `refNightSwitch` / `scratchPageImage` / `readerNightSwitch` |
| `Sources/Reader/ReaderPalette.swift` | 阅读区 / 参考窗 / 草稿纸共用的纸色与空隙色（夜间 / 白天）。 | CLEANUP-PLAN.md | `UniReaderTests/ReaderPaletteTests` |
| `Sources/Reader/ReaderView.swift` | AppKit 版阅读区（`APPKIT-REWRITE-PLAN.md` §3，2026-09 替代原 SwiftUI 版阅读区）。 | APPKIT-REWRITE-PLAN.md | 自测 `smoke` |

### `Sources/Reader/Pane/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Reader/Pane/BookmarkNameSheetController.swift` | 书签命名框（新建 / 改名共用）。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/Pane/ReaderPaneController+Page.swift` | 窗格里整页内容的样子：顶上让出工具栏的高度（`topInset`），其余铺满。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/Pane/ReaderPaneController.swift` | 阅读窗格（分栏的中间那段）：阅读区或空白提示 + 查找条 + 角标 + 书签命名框 + 确认弹窗，以及这一层认领的菜单命令；也托管笔记 / 画板 / 习题 / 日程 / 网页 / 图片等别的内容。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/Pane/FindBar.swift` | ⌘F 查找栏（系统查找栏的样子，2026-12-13 起替代工具栏搜索框）：只给 PDF：挂在阅读区滚动视图的查找栏位上，走 `DocSession` 的搜索（连 OCR 文字一起搜）。笔记用引擎编辑区自己的系统查找栏（v0.43.0 `usesFindBar`，带替换）。 | APPKIT-REWRITE-PLAN.md | 自测 `findBar`、`UniReaderTests/SearchResultsCardTests`、`NoteFindBarTests` |
| `Sources/Reader/Pane/ReaderPaneWidgets.swift` | 阅读窗格上的小部件：角标 `StatusBadgeView`、「内容不可用」占位 `PlaceholderView`（原来的查找条 `FindBannerView` 2026-12-13 删掉）。 | APPKIT-REWRITE-PLAN.md | `UniReaderTests/GlassCapsuleTests` |

### `Sources/Reader/Rack/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Reader/Rack/LayerManagerNSView.swift` | 图层管理面板（笔架「图层」按钮弹出）：显示 / 隐藏、设为当前、拖动排序、改名 / 改色 / 删除、新建。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Reader/Rack/PenRackNSView.swift` | 画布悬浮「笔架」：收藏笔插槽（点当前笔 = 实时改颜色 / 粗细 / 类型） + 加笔 + 橡皮 / 翻页 + 本机笔 / 框选 / 截图 + 图层。 | APPKIT-REWRITE-PLAN.md | — |

### `Sources/Reader/Ref/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Reader/Ref/RefPageStreamView.swift` | 参考窗里的只读页图流：连续多页、自由滚动、捏合 / ⌘+滚轮缩放，仅此而已。 | REF-WINDOW-PLAN.md §3 | — |

### `Sources/Reader/Scratch/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Reader/Scratch/BoardPageSizeControl.swift` | 分页画板的页面尺寸控件（预设 × 横竖 + 宽高输入）：新建表单与「页面」弹层共用。 | BOARD-NOTE-PLAN.md | — |
| `Sources/Reader/Scratch/BoardPagesPanel.swift` | 分页画板的「页面」面板（工具条那颗按钮弹出，`BOARD-NOTE-PLAN.md §9.4`）。 | BOARD-NOTE-PLAN.md §9.4 | — |
| `Sources/Reader/Scratch/ScratchCanvasNSLayers.swift` | 草稿纸的画布图层：底纹 / 页面底图 / 笔迹 / 框选装饰 / minimap / 纸样小样。 | BOARD-NOTE-PLAN.md | 自测 `scratchPanEmpty`、`UniReaderTests/ScratchMinimapTests` |
| `Sources/Reader/Scratch/ScratchInkTiles.swift` | 草稿纸 / 画板笔迹的分块位图（2026-10-07，用户报「macOS 端分页画板滚动很卡顿」）。 | BOARD-NOTE-PLAN.md | `UniReaderTests/ScratchTilesTests` |
| `Sources/Reader/Scratch/ScratchPadNSView+Images.swift` | 画板上的图：加图、解码、看大图。 | BOARD-NOTE-PLAN.md §3.3 | — |
| `Sources/Reader/Scratch/ScratchPadNSView+Input.swift` | 草稿纸的输入：指针 / 光标、滚轮 / 捏合、拖动（平移 / 落墨 / 框选）、右键菜单。 | BOARD-NOTE-PLAN.md | — |
| `Sources/Reader/Scratch/ScratchPadNSView+Pages.swift` | 分页画板：页的右键菜单与「页面」面板。 | BOARD-NOTE-PLAN.md §9.4 | — |
| `Sources/Reader/Scratch/ScratchPadNSView+BoardImages.swift` | 画板上的图：解码显示、存进工作区并摆上去；iOS 版也编。 | BOARD-NOTE-PLAN.md §3.3 | iOS 自测「画板」 |
| `Sources/Reader/Scratch/ScratchPadNSView+Selection.swift` | 草稿纸上的框选（画布坐标、不夹）：屏幕几何在 `LassoGeometry`，改数据走 `DocSession.moveScratch` 一族（与平板纸上框选同一份）。 | BOARD-NOTE-PLAN.md | — |
| `Sources/Reader/Scratch/ScratchPadNSView.swift` | 草稿纸 / 画板视图：盖在阅读区之上的一张无限白纸（画板标签里铺满窗格）。 | BOARD-NOTE-PLAN.md | 自测 `scratchPanEmpty` |
| `Sources/Reader/Scratch/ScratchToolbarView.swift` | 草稿纸 / 画板的工具条：浮在纸上的胶囊（名字 / 回中 / 适应内容 / minimap / 页面底图 / 纸样 / 缩放读数 / 关闭）。 | BOARD-NOTE-PLAN.md | — |

### `Sources/Search/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Search/KnowledgeGraph.swift` | 知识关联的读取（`KNOWLEDGE-LINKS-PLAN.md §4`）：「关联」面板与 MCP `links` 共用。 | KNOWLEDGE-LINKS-PLAN.md §4 | — |
| `Sources/Search/LocalEmbedding.swift` | 本机下载的嵌入模型（`SEARCH-PLAN.md §5.3 / §5.4`）：Qwen3-Embedding-0.6B 官方 bf16 权重，MLX 在 App 里直接跑。 | SEARCH-PLAN.md §5.3 | — |
| `Sources/Search/SearchService.swift` | 全工作区搜索索引的入口：打开某个工作区的索引、在后台对一遍账、设置页的预热 / 重建 / 状态。 | SEARCH-PLAN.md | `UniReaderTests/SearchServiceTests`、自测 `search` |
| `Sources/Search/SearchSources.swift` | 一本书的文件位置与内容指纹，第一次用时才查、查一次记住（同一份来源清单里指纹和读内容用的是同一个结果）。 | SEARCH-PLAN.md | 自测 `search` |
| `Sources/Search/SemanticSearchSettings.swift` | 语义搜索的设置（设置 › Agent › 搜索，`SEARCH-PLAN.md §7`）。 | SEARCH-PLAN.md §7 | — |

### `Sources/SelfTest/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/SelfTest/Fixtures.swift` | 自测用的测试数据。 | SELFTEST.md | `UniReaderTests/SelfTestPartsTests` |
| `Sources/SelfTest/SeededRandom.swift` | 带种子的随机数（SplitMix64，Steele / Lea / Flood 2014）：同一个种子出同一串数。 | SELFTEST.md | `UniReaderTests/SelfTestPartsTests` |
| `Sources/SelfTest/SelfTest.swift` | 自测模式（Debug 包专用，用法与边界见 `docs/SELFTEST.md`）：启动参数、跑用例的循环、看门狗。 | SELFTEST.md | — |
| `Sources/SelfTest/SelfTestCase.swift` | 一项用例：键（`-SelfTestOnly` 用）、标题、本体。 | SELFTEST.md | — |
| `Sources/SelfTest/SelfTestContext.swift` | 用例共用的现场：那篇 200 页的 PDF 开在一扇窗口里，工作区、报告、随机种子都在这儿；外加用例共用的动作。 | SELFTEST.md | — |
| `Sources/SelfTest/SelfTestReport.swift` | 自测报告：边跑边写 `progress.log`，结束时写 `report.txt` 与 `done`（PASS / FAIL；看门狗中止时由它自己写 ABORT）。 | SELFTEST.md | — |
| `Sources/SelfTest/TestHost.swift` | 界面测试（`Tests/UniReaderTests`，`scripts/uitest.sh`）把测试包注入 App 跑时的宿主模式。 | SELFTEST.md | `UniReaderTests/TestHostTests` |

### `Sources/SelfTest/Cases/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/SelfTest/Cases/BoardPageCases.swift` | 分页画板的页操作：插页 / 删页 / 改背景 / 改尺寸时笔迹跟着页走、撤销栈清空、落库不重写、重开还在。 | BOARD-NOTE-PLAN.md §9 | 自测 `boardPages`、`boardOpenAndPull`、`bigBoardOpen` |
| `Sources/SelfTest/Cases/BoardSyncCases.swift` | 分页画板与平板同步：没显示过的按库里视口广播、后台时平板滚动停手写库、平板回传视口只写三列。 | BOARD-NOTE-PLAN.md §10.1、§12 | 自测 `boardSync`、`boardFollow` |
| `Sources/SelfTest/Cases/EditMenuCases.swift` | 编辑菜单与单键走响应者链的用例：撤销 / 重做、按键、文字框拿焦点、草稿纸开着时落到对的地方。 | SELFTEST.md | — |
| `Sources/SelfTest/Cases/ExerciseGroupCases.swift` | 不关联 PDF 的习题分组：同组同题号更新、别组各是各的；能练、原题 / 到原页灰；改名标题跟着换、同名合并；换组 / 移出；习题标签存档恢复、移除章节、没目录提示。 | EXERCISE-PLAN.md §14、§33 | 自测 `exerciseGroups`、`exerciseTabs` |
| `Sources/SelfTest/Cases/ExerciseScratchCases.swift` | 练习页草稿纸：盖满练习区能写、换题换纸翻回还在、render_exercise_answer 出草稿纸、关闭收起。 | EXERCISE-PLAN.md §29 | 自测 `exerciseScratch` |
| `Sources/SelfTest/Cases/ExerciseImportLoadCases.swift` | Agent 连续导长题：App 执行导入这一侧（写库、侧栏、开着的练习页）每批占主线程多久、最长卡多久。 | TODO.md「已知欠账」 | 自测 `importLoad` |
| `Sources/SelfTest/Cases/ExercisePracticeCases.swift` | 练习页接线：题目链接停在那道；Agent 补答案当场换；Agent 收藏星标亮；到 PDF 原页。 | EXERCISE-PLAN.md §9.2 | 自测 `practiceWiring`、`listSetRegion` |
| `Sources/SelfTest/Cases/FormulaCases.swift` | 公式识别在阅读区这一侧：菜单项、出图、存成文字笔记、连笔迹一起删、都能撤销。 | HANDWRITING-MATH-PLAN.md §9 | 自测 `formula` |
| `Sources/SelfTest/Cases/InkCases.swift` | 笔迹用例：平板写字、收笔交接、批量改、框选与擦除的四条路径、写满字的页、滚过写满字的页、跳到正在写的那一页。 | SELFTEST.md | 自测 `inkPagingJump`、`inkMarginOnOpen`、`inkMemoryWindow` 等 |
| `Sources/SelfTest/Cases/LinkCompleteCases.swift` | 笔记里打 `[[` 的候选列表：贴着光标下方、回车写成 `[[名字]]`、Esc 后不再弹、切标签 / 关窗列表没了。往真编辑区打字、按键。 | MARKDOWN-NOTES-PLAN.md §12 | 自测 `linkComplete` |
| `Sources/SelfTest/Cases/MCPCases.swift` | MCP 工具经工具表真调一遍：入参读取器与 id 前缀解析在真工具里生效（模块测试只测得到函数本身）。 | SELFTEST.md | — |
| `Sources/SelfTest/Cases/MCPContentCases.swift` | MCP 工具结果的内容：命中页、出图、选区、跳转与返回、列表与会话一致、开着 / 关着的文档各走对路、自建目录读回、新建工作区拒绝重复。 | MCP-PLAN.md §16、§17 | 自测 `mcpContent` |
| `Sources/SelfTest/Cases/MCPMarkdownCases.swift` | Agent 改 Markdown 笔记的一组工具：建、同名再建、挪目录、改名联动改链接、插页面图、删除后断链、反向链接。 | MARKDOWN-NOTES-PLAN.md §14~§16、§22 | 自测 `mcpMarkdownTools` |
| `Sources/SelfTest/Cases/MCPNoteMoveCases.swift` | Agent 给笔记改名 / 挪地方时开着的界面：刚打的字不丢、编辑区不关；只改大小写；挪进引用目录；挪目录手动顺序还在。 | MARKDOWN-NOTES-PLAN.md §15、§16 | 自测 `mcpNoteMoves` |
| `Sources/SelfTest/Cases/MCPImportCases.swift` | Agent 从本机文件批量导入：笔记目录（子目录保留、默认不覆盖、覆盖时编辑区换新正文）、长文文件、引用目录、60 道题的题库文件、整套资料清单首跑 / 重跑。 | MCP-PLAN.md §41 | 自测 `mcpImports` |
| `Sources/SelfTest/Cases/MCPRenderCases.swift` | 出图工具真调、解开返回的图看内容：`render_board` 出图方向对；`render_anim` 参考例子出得了图；MCP 资源按 URI 读。 | BOARD-NOTE-PLAN.md §13、ANIM-BLOCK-PLAN.md §7、MCP-PLAN.md §16 | 自测 `mcpRenders`、`mcpResources` |
| `Sources/SelfTest/Cases/NoteSourceCases.swift` | 引用目录「转为导入」；侧栏改名联动改链接（开着那篇没存的字还在）；服务器镜像只读；新建文件夹的两个边角；引用目录的多条路径。 | MARKDOWN-NOTES-PLAN.md §4.3、§10、§11、§13、§22 | 自测 `convertToImported`、`renameRelinks`、`mirrorReadOnly`、`newNoteFolder`、`noteLocations` |
| `Sources/SelfTest/Cases/PadEditCases.swift` | 平板删改名草稿纸、加改删书签的 Mac 侧：经上行处理函数喂消息，查落库与回推的全量。 | REQUIREMENTS.md §1.8、§1.9 | 自测 `padEdits` |
| `Sources/SelfTest/Cases/PadHostCases.swift` | 自测：给 iOS 输入板当服务端（真的 `LANServer` + `AppModel`），只由 `ios/selftest.sh pad` 跑。 | IOS-PLAN.md §7 | — |
| `Sources/SelfTest/Cases/PadMirrorCases.swift` | 平板镜像用例：录下发给平板的每一帧，按平板的规矩拼出它手上那份，每步核对与 Mac 一致；平板习题同理。 | SELFTEST.md | 自测 `padExerciseMode2` 等 |
| `Sources/SelfTest/Cases/PanelCases.swift` | 窗口与面板用例：Inspector、拖窗口、缩略图、习题侧栏、全工作区搜索、批量导入。 | SELFTEST.md | — |
| `Sources/SelfTest/Cases/QuickOpenCases.swift` | ⌘P 快速打开：面板位置与开合、打开到弹出它的标签、两千道题时的弹出耗时与缓存。 | QUICK-OPEN-PLAN.md §5、§6.5、§9 | 自测 `quickOpen`、`quickOpenBrowse`、`quickOpenTOC` |
| `Sources/SelfTest/Cases/ReaderCases.swift` | 阅读区用例：贴片、标记层与拖选、⌘+滚轮缩放、程序化缩放 / 重排后的位置上报、切夜间模式、文档内查找、命中闪烁、高亮撤销、冒烟。 | SELFTEST.md | — |
| `Sources/SelfTest/Cases/RefWindowCases.swift` | 参考窗独立窗口第一次弹出的落点与尺寸。 | REF-WINDOW-PLAN.md §11 | 自测 `refWindowFirstPlacement`、`refZoomSwitch`、`refNightSwitch`、`refScrollStarve` |
| `Sources/SelfTest/Cases/RequirementCases.swift` | `REQUIREMENTS.md §9` 里原先没有任何验证、成本低的几条。 | REQUIREMENTS.md §9 | — |
| `Sources/SelfTest/Cases/ScheduleCases.swift` | 日程页接线：停在今天、换月、添加框回车光标留着、双击格子、打勾落库、拖到别的格子。 | SCHEDULE-PLAN.md §10 | 自测 `scheduleTab`、`scheduleSidebar`、`scheduleDelete`、`scheduleEditor`、`inspectorToday`、`scheduleStrike`、`scheduleBack` |
| `Sources/SelfTest/Cases/SearchFallbackCases.swift` | 语义搜索用不了时退回关键词：本机模型不在 / 接口连不上，照样搜得到、说明原因。 | SEARCH-PLAN.md §8 | 自测 `searchFallback`、`searchBuilding` |
| `Sources/SelfTest/Cases/ServerOfflineCases.swift` | 服务器工作区里书的本机文件：移除 / 再下载、保持离线马上下与重开续下、开着的书与服务器连不上时不许移除（对着 selftest.sh 起的临时服务器）。 | SERVER-MODE-PLAN.md | 自测 `serverOffline`、`serverVectors` |
| `Sources/SelfTest/Cases/StoreCases.swift` | 落库用例：写库失败补写、离线副本推送 / 合并、打开时整理笔迹、备份与还原。 | SELFTEST.md | — |
| `Sources/SelfTest/Cases/SidebarClickCases.swift` | 侧栏 ⌘ 单击只选这一行、另开独立标签（合成鼠标事件投进事件队列）。 | NATIVE-TABS-PLAN.md §10 | 自测 `commandClick`、`keyboardOpen` |
| `Sources/SelfTest/Cases/SidebarDragCases.swift` | 侧栏拖拽排序：书库分组换位置 / 多选 / 跨组放不下、笔记目录只在笔记间换、画板、习题顶层（假拖放信息喂侧栏自己的 validateDrop / acceptDrop）。 | SIDEBAR-DRAG-PLAN.md | 自测 `sidebarDrag` |
| `Sources/SelfTest/Cases/SidebarExerciseCases.swift` | 侧栏习题行：行尾已做 / 共与悬停、错题本只有题数；滚下去后导题停在原处。 | EXERCISE-PLAN.md §16 | 自测 `exerciseRows` |
| `Sources/SelfTest/Cases/StarterCases.swift` | 示例工作区：从 App 包里装一份、按预设开出两个标签，标注 / 笔记 / 画板都在。 | STARTER-WORKSPACE.md | — |
| `Sources/SelfTest/Cases/TabCases.swift` | 别的标签上的用例：画板、草稿纸页面底图、Markdown 笔记、MCP「现在开着什么」、标签换内容。 | SELFTEST.md | — |
| `Sources/SelfTest/Cases/TabChromeCases.swift` | 标签之间的界面状态：切标签侧栏 / Inspector 跟着上一个摆、平板跟过去；三个标签「管理备份」只弹一张表。 | NATIVE-TABS-PLAN.md §10.5.1 | 自测 `tabChrome`、`closeFrontTab`、`snipMenu`、`menuValidation`、`backgroundTabRealize` |
| `Sources/SelfTest/Cases/TOCReviewCases.swift` | 自建目录：加项 / 改名 / 升降级 / 删除放回，开着的那篇跟着变；切 PDF 自带目录再切回；回顾点。 | TOC-REVIEW-PLAN.md §5.1 | 自测 `customTOC`、`reviews` |
| `Sources/SelfTest/Cases/WebDocCases.swift` | 网页课件的数据：页面存的数据进库、重开读得回；改名 / 换首页 / 重新导入数据还在；Agent 改课件标签当场刷新、Agent 写的数据页面读得到；显示与接线（图片 / 样式表、Range、浏览器服务、回首页）。 | WEB-DOC-PLAN.md §8.1 | 自测 `webDocData`、`webDocShow` |

### `Sources/SelfTest/Probes/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/SelfTest/Probes/HandoffWatch.swift` | 收笔交接的逐拍判定（纯逻辑，界面测试 `SelfTestPartsTests` 用构造的数据测；`HandoffWatch` 每一拍从图层上取数喂进来）。 | SELFTEST.md | `UniReaderTests/SelfTestPartsTests` |
| `Sources/SelfTest/Probes/MainBusyMeter.swift` | 主线程 runloop 每一拍从醒来到再睡之间的时长（含 CA 提交：观察者排在最后）。 | SELFTEST.md | — |
| `Sources/SelfTest/Probes/RunLoopTurnObserver.swift` | 主线程 runloop 上的一个观察者（`HandoffWatch` 与 `MainBusyMeter` 共用）：`start` 挂上、`stop` 摘下，释放时自己摘掉。 | SELFTEST.md | `UniReaderTests/SelfTestPartsTests` |

### `Sources/Server/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Server/LANServer.swift` | 局域网手写服务：HTTP 取页图等资源 + WebSocket 实时消息（平板连上先验 token）；已连接的客户端 `ClientInfo`。 | PROTOCOL.md | `UniReaderTests/LANQueryTests` |
| `Sources/Server/NetInfo.swift` | 本机全部在用的 IPv4 地址与网卡名（`NetInfo`）+ 网络变化自动重扫（`NetWatch`）：平板二维码与 MCP 的地址 / `Origin` 放行表共用。 | MCP-PLAN.md §23 | — |
| `Sources/Server/PageRenderer.swift` | 给平板的页图出图与编码（默认 JPEG，省编码时间）。 | PROTOCOL.md | — |
| `Sources/Server/Pairing.swift` | 平板配对：持久的配对 token、配对码指纹（Bonjour TXT `tk`，跨端向量）、二维码。 | PROTOCOL.md §8 | `UniReaderTests/PairingFingerprintTests` |
| `Sources/Server/UDPTransport.swift` | UDP RT 上行接收（仅原生客户端；契约见 `PROTOCOL.md §6`）。 | PROTOCOL.md §6 | `spike/udp-client-test.js` |
| `Sources/Server/WireCodec.swift` | 二进制线格式编解码器（契约见 `PROTOCOL.md`；安卓 `WireCodec.kt` 与测试用的 `spike/wire.js` 逐字节一致）。 | PROTOCOL.md | `UniReaderTests/WireCodecTests`、`spike/wire-cross-test.js` |

### `Sources/ServerSync/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/ServerSync/ServerAccounts.swift` | 连过的服务器（本机全局，方案 `SERVER-MODE-PLAN.md §2`）。 | SERVER-MODE-PLAN.md §2 | — |
| `Sources/ServerSync/ServerDiscovery.swift` | 局域网里的 UniReader 服务器（Bonjour `_unireader-srv._tcp`，方案 `SERVER-MODE-PLAN.md §3.7`）。 | SERVER-MODE-PLAN.md §3.7 | — |
| `Sources/ServerSync/ServerOfflinePrefs.swift` | 服务器工作区里每本书在这台设备上的下载偏好（方案 `SERVER-MODE-PLAN.md §2`「书库里每本书」、§13.15）。 | SERVER-MODE-PLAN.md §2 | — |
| `Sources/ServerSync/ServerSyncCoordinator+Admin.swift` | 启动页右键与工作区菜单：改名、从服务器删除、文件夹改名、上传本地工作区、变回本地工作区。 | SERVER-MODE-PLAN.md | — |
| `Sources/ServerSync/ServerSyncCoordinator+ClosedRound.swift` | 打开前 / 关闭后（没有活连接的时候）的那一轮。 | SERVER-MODE-PLAN.md | — |
| `Sources/ServerSync/ServerSyncCoordinator+Launcher.swift` | 启动页：从服务器打开 / 下载到本机，工作区菜单的「下载为本地工作区」。 | SERVER-MODE-PLAN.md | — |
| `Sources/ServerSync/ServerSyncCoordinator+LiveSession.swift` | 工作区开着时：几秒内推出去（时机在 `PushSchedule`）、服务器一有动静就拉、补拉旧版跳过的新表、块向量上传。 | SERVER-MODE-PLAN.md | — |
| `Sources/ServerSync/ServerSyncCoordinator+PDFs.swift` | PDF：后台预取小文件、按需下载、保持离线 / 移除本机文件。 | SERVER-MODE-PLAN.md | — |
| `Sources/ServerSync/ServerSyncCoordinator.swift` | 服务器工作区的同步调度（方案 `SERVER-MODE-PLAN.md §4.3` 的 S2 档）。 | SERVER-MODE-PLAN.md §4.3 | — |
| `Sources/ServerSync/WorkspaceManager+ServerLive.swift` | 开着服务器工作区时收到别的设备的改动（`SERVER-MODE-PLAN.md §6`，S4）——工作区这一层：让界面跟上已经写进库的行。 | SERVER-MODE-PLAN.md §6 | — |

### `Sources/Settings/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Settings/MCPSettingsView.swift` | 设置 › Agent：MCP 服务的开关 / 监听地址 / 端口 / 口令 / 客户端配置片段 / 最近调用（方案 §10）。 | MCP-PLAN.md §10 | — |
| `Sources/Settings/ServerSettingsView.swift` | 设置 ›「服务器」：连过的服务器、连接新服务器、自动下载的 PDF 大小上限（方案 `SERVER-MODE-PLAN.md §2`）。 | SERVER-MODE-PLAN.md §2；PITFALLS.md | — |
| `Sources/Settings/SettingsView.swift` | 设置窗每一页的 SwiftUI 表单（通用 / 平板 / 阅读 / 服务器 / 快捷键 / Agent / 诊断，页的清单是 `SettingsTab`）。 | — | — |
| `Sources/Settings/SettingsWindowController.swift` | 设置窗（⌘,）：一扇普通窗口，全 app 只有一扇（再按 ⌘, 是把它调到前面）。 | — | — |

### `Sources/Support/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Support/CancelFlag.swift` | 跨线程的「别做了」标记：发起方 `cancel()`，干活的线程隔一阵看一眼 `isCancelled`。 | — | — |
| `Sources/Support/FlippedView.swift` | 从上往下排的空视图（滚动视图的 documentView、卡片正文底板…）。 | — | — |
| `Sources/Support/Keychain.swift` | 极简 Keychain 封装（generic password）：API key 这类本机密钥的唯一下落。 | — | — |
| `Sources/Support/Probe.swift` | 自测与界面测试用的计数器：在热路径上记次数 / 微秒，测试前后各取一次；平时关着，键是 `ProbeKey`。 | SELFTEST.md | `UniReaderTests/SelfTestPartsTests` |

### `Sources/Window/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/Alerts.swift` | 把一次没做成的操作告诉用户：在发起它的那扇窗口上以 sheet 显示——标题「这一步没能完成」，正文是原因。 | APPKIT-REWRITE-PLAN.md | `UniReaderTests/AlertsTests`、`UniReaderTests/WorkspaceFailureTests` |
| `Sources/Window/DiagnosticLogExport.swift` | 帮助 › 导出排查日志…（发布版也有，2026-11-14 用户定：平时用的就是发布版，出了问题当场导出、交回来）。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/MainMenu.swift` | 主菜单（代码构建）：窗口里的命令走响应者链（`target = nil`），快捷键按 `Shortcuts` 重设。 | NATIVE-TABS-PLAN.md §10.3 | `UniReaderTests/MainMenuTests`、`UniReaderTests/ShortcutReservedTests` |
| `Sources/Window/OCRMenuItems.swift` | 右键菜单里的后台 OCR 两项（侧栏 PDF 行、阅读区共用）：没在跑 →「OCR 全部页」，在跑 →「停止 OCR（已识别 n / 共 m 页）」；没配引擎时灰着。 | REQUIREMENTS.md R-OCR-03 | `UniReaderTests/OCRJobsTests`、自测 `sidebarSegments` |
| `Sources/Window/ReaderNSWindow.swift` | 阅读窗口的 `NSWindow` 子类：上屏前一刻的钩子，`undo:` 与阅读区单键在这里分给编辑区或阅读区。 | NATIVE-TABS-PLAN.md §10 | 自测 `editMenu` |
| `Sources/Window/ReaderTabGroups.swift` | 系统窗口标签组里「选中的那扇换了」（`NATIVE-TABS-PLAN.md §10`）：切标签、关掉选中的标签、新开并切过去都走这一条。 | NATIVE-TABS-PLAN.md §10 | — |
| `Sources/Window/ReaderWindowController+Menu.swift` | 响应者链上的菜单动作、菜单项的可用与勾选、编辑菜单（`NATIVE-TABS-PLAN.md §10.3`）。 | NATIVE-TABS-PLAN.md §10.3 | 自测 `editMenu` |
| `Sources/Window/ReaderWindowController+Notes.swift` | Markdown 笔记相关的窗口动作与笔记小窗。 | NATIVE-TABS-PLAN.md §10 | — |
| `Sources/Window/ReaderWindowController+Toolbar.swift` | 阅读窗的工具栏：item 定义与工厂、按状态刷新、工具栏动作、弹出面板。 | NATIVE-TABS-PLAN.md §10 | — |
| `Sources/Window/ReaderWindowController+WorkspaceMenu.swift` | 工具栏上的工作区菜单：最近 / 切换 / 离线副本 / 服务器同步那几项与确认框。 | NATIVE-TABS-PLAN.md §10 | — |
| `Sources/Window/ReaderWindowController.swift` | 阅读窗口（一扇 = 一个标签）：三段分栏、生命周期、窗口级动作；`WindowChrome` 记外壳状态。 | NATIVE-TABS-PLAN.md §10 | `UniReaderTests/BoundedStateTests`、自测 `frame` |
| `Sources/Window/RefWindowController.swift` | 参考窗的独立窗口形态（`RefWindowModel.mode == .window`；用户 2026-09-11 「参考小窗支持独立小窗口（类似 AI 窗口那样）」）。 | REF-WINDOW-PLAN.md | — |
| `Sources/Window/SearchIndexWindow.swift` | 「查看索引内容」窗口（设置 › Agent › 搜索 › 查看索引内容…，`SEARCH-PLAN.md §7`）：一个工作区的搜索索引里有什么。 | SEARCH-PLAN.md §7 | — |
| `Sources/Window/TOCReviewActions.swift` | 自建目录 / 回顾点的界面动作（`TOC-REVIEW-PLAN.md`）：阅读区右键、页边标记、Inspector 目录页与回顾分区共用。 | TOC-REVIEW-PLAN.md | — |
| `Sources/Window/WorkspaceWindows.swift` | 一个工作区的全部阅读窗口（= 标签，`NATIVE-TABS-PLAN.md §10.3`），挂在 `WorkspaceManager.readers`。 | NATIVE-TABS-PLAN.md §10.3 | 自测 `workspaceOnce`、自测 `registryWindows` |
| `Sources/Window/WorkspacesWelcomeView.swift` | 启动页「工作区」的视图（纯 AppKit，数据由 `WorkspacesViewController` 喂进来）：左边图标与三个按钮，右边「本机」+ 每台服务器一段的列表。 | APPKIT-REWRITE-PLAN.md | `UniReaderTests/SampleSheetsTests`、`UniReaderTests/SelectionByIdentityTests` |
| `Sources/Window/WorkspacesWindowController.swift` | 启动页「工作区」窗口：本机最近的工作区 + 每台已连接服务器的工作区；「打开 / 新建工作区」面板 `WorkspacePanels` 也在这里。 | APPKIT-REWRITE-PLAN.md | — |

### `Sources/Window/AI/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/AI/AgentChatNSView.swift` | Agent 面板的一段对话：标题行（历史 / 上下文 / 更多 / 新对话）+ 状态条 + 对话记录 + 权限请求 + 输入区。 | ACP-AGENT-PLAN.md | `UniReaderTests/AgentFakeAgentTests` |
| `Sources/Window/AI/AgentChatsView.swift` | Inspector「Agent」页的外壳：顶上一条标签（一段并行对话一格 + 新建 / 关闭），下面是眼前这段对话的 `AgentChatNSView`。 | ACP-AGENT-PLAN.md | — |
| `Sources/Window/AI/AgentComposerView.swift` | Agent 面板的输入区：待发图片 + 多行输入 + 底行（附件 / 模式 / 模型 / 占用 / 发送）；回车发送，输入法组字时的回车是上屏。 | ACP-AGENT-PLAN.md | `UniReaderTests/AgentComposerDraftTests` |
| `Sources/Window/AI/AgentDisclosureView.swift` | 折叠块：一行表头 + 点开才看得见的正文（思考过程、工具输出共用）。 | ACP-AGENT-PLAN.md | — |
| `Sources/Window/AI/AgentImageThumbView.swift` | 图片缩略图（输入框上待发的 / 对话里发过的）：固定圆角正方形，等比填满、裁掉多余。 | ACP-AGENT-PLAN.md | — |
| `Sources/Window/AI/AgentImageViewer.swift` | Agent 面板里点缩略图看原图：一扇普通的可调大小窗口，全 App 只留一扇（再点别的图就换内容）。 | ACP-AGENT-PLAN.md | — |
| `Sources/Window/AI/AgentItemViews.swift` | 对话记录的各类条目视图（回复、思考、工具调用……）。 | ACP-AGENT-PLAN.md | — |
| `Sources/Window/AI/AgentMarkdownBlocksView.swift` | 只读可选中的文字视图 `AgentSelectableTextView`（右键菜单后面接外面给的项）；原来的「按段显示」视图已删。 | ACP-AGENT-PLAN.md | — |
| `Sources/Window/AI/AgentMentionPopup.swift` | Agent 输入框里 `@` 的候选列表（`ACP-AGENT-PLAN.md §8`）：贴着 `@` 浮在输入框上方，随输入过滤。 | ACP-AGENT-PLAN.md §8 | `UniReaderTests/AgentMentionCellTests` |
| `Sources/Window/AI/AgentMenus.swift` | Agent 面板标题行几枚按钮的菜单。 | ACP-AGENT-PLAN.md | — |
| `Sources/Window/AI/AgentPermissionCardsView.swift` | Agent 面板里的权限请求卡片：标题 + 详情（等宽、最多 5 行）+ 选项按钮。 | ACP-AGENT-PLAN.md | `UniReaderTests/AgentPermissionCardsTests` |
| `Sources/Window/AI/AgentPlanView.swift` | Agent 的计划（ACP `plan` 更新，Kimi 的待办清单）：系统分组框里「计划」一行 + 每项「状态图标 + 会折行的文字」。 | ACP-AGENT-PLAN.md | `UniReaderTests/AgentPlanViewTests` |
| `Sources/Window/AI/AgentQueueView.swift` | Agent 面板输入框上方的「排队中」（`AgentChat.queued`）：回答中按回车排上队的话，这一轮答完依次发出去。 | ACP-AGENT-PLAN.md §12 | `UniReaderTests/AgentQueueViewTests` |
| `Sources/Window/AI/AgentRowView.swift` | 对话记录条目里的一行小件（状态图标 + 工具名、折叠箭头 + 表头）：按 frame 摆、不进约束引擎。 | ACP-AGENT-PLAN.md | `UniReaderTests/AgentFlatRowTests` |
| `Sources/Window/AI/AgentToolOutputView.swift` | 工具调用展开后的输出：浅底块、行号一栏、长的先显示开头。 | ACP-AGENT-PLAN.md | `UniReaderTests/AgentToolOutputTests` |
| `Sources/Window/AI/AgentTranscriptView.swift` | Agent 面板的对话记录：按条目 id 增量更新、长对话分段建视图、贴底时从顶上摘视图、滚出视口的条目停下后释放排版缓存。 | ACP-AGENT-PLAN.md | `UniReaderTests/AgentTranscriptTests` |
| `Sources/Window/AI/AgentUsageView.swift` | 输入框底行的上下文占用（Agent 推 `usage_update` 才显示）。 | ACP-AGENT-PLAN.md | — |
| `Sources/Window/AI/AgentUserMessageView.swift` | 用户发的一句话：靠右，上面一排图片缩略图、下面一个气泡。 | ACP-AGENT-PLAN.md §18 | `UniReaderTests/AgentUserBubbleTests` |
| `Sources/Window/AI/InlinePanelHeaderView.swift` | Agent 面板的标题行：左边图标 + 标题 / 副标题，右边一组系统按钮。 | ACP-AGENT-PLAN.md | — |

### `Sources/Window/Common/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/Common/AutosaveScheduler.swift` | 停手一阵才存一次 + 退出 App 时补存（整页笔记与题目笔记共用）；iOS 版也编，退到后台时补存。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Common/ClosureControls.swift` | 挂闭包的控件。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Common/RecordListSheet.swift` | 「列表 + 编辑一条」的管理窗（Agent 上下文、Agent 记忆共用）。 | APPKIT-REWRITE-PLAN.md | `UniReaderTests/RecordListSheetTests` |
| `Sources/Window/Common/StackPanel.swift` | 弹出框 / sheet 共用的纵向面板基类与小控件。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Common/ToolbarItems.swift` | 工具栏按钮的工厂（阅读窗与参考窗共用）。 | APPKIT-REWRITE-PLAN.md | `UniReaderTests/ToolbarItemsTests` |

### `Sources/Window/Exercise/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/Exercise/ExerciseLinkMarks.swift` | 链到习题的地方显示做没做、对不对：关联页卡片的图标、笔记里 `&ex=` 链接前的图标（引擎 `resolveLink`）。 | MARKDOWN-NOTES-PLAN.md §29 | `UniReaderTests/NoteLinkDisplayTests`、`ExerciseLinkProgressTests` |
| `Sources/Window/Exercise/ExerciseAnswerCard.swift` | 主观题的浮动作答框（`EXERCISE-PLAN.md §36`）：透明浮层里一张能拖、能改尺寸的玻璃卡片（编辑区 + 提交），收起成右下角圆钮；只在主观题没交时露。 | EXERCISE-PLAN.md §36 | `UniReaderTests/ExerciseAnswerCardTests` |
| `Sources/Window/Exercise/ExerciseChapterPicker.swift` | 「设置章节…」那张表（`EXERCISE-PLAN.md §2.3`）：标准 `NSAlert` + 一个下拉框（这本书的目录，按层缩进）+ 一个手填框。 | EXERCISE-PLAN.md §2.3 | — |
| `Sources/Window/Exercise/ExerciseCopy.swift` | 复制习题的文字（`EXERCISE-PLAN.md §34`）：练习页右键与 ⌘C、列表右键（可多选）都走这里；写什么在 `ExerciseCopyText`。 | EXERCISE-PLAN.md §34 | — |
| `Sources/Window/Exercise/ExerciseFreeAnswerView.swift` | 填空 / 主观题的作答区（`EXERCISE-PLAN.md §11.2`）：练习页里选项那一块换成它（填空输入框、交卷后的作答与参考答案；主观题没交时不占地方）。 | EXERCISE-PLAN.md §11.2 | `UniReaderTests/ExerciseFreeAnswerTests` |
| `Sources/Window/Exercise/ExerciseListView.swift` | 列表：一行一题（`EXERCISE-PLAN.md §4.2`）。 | EXERCISE-PLAN.md §4.2；ACP-AGENT-PLAN.md §15 | — |
| `Sources/Window/Exercise/ExerciseNoteView.swift` | 题目笔记（`EXERCISE-PLAN.md §12.1`）：练习页上判完才出现（同解析，用户 2026-10-27 定——重做错题时笔记先把答案剧透了），摆在解析下面。 | EXERCISE-PLAN.md §12.1 | `UniReaderTests/ExerciseNoteTests` |
| `Sources/Window/Exercise/ExerciseOptionRow.swift` | 一个选项：单选钮 / 复选框（标题就是 A、B…）+ 选项正文（引擎渲染）+ 判完的对错标记。 | EXERCISE-PLAN.md | — |
| `Sources/Window/Exercise/ExercisePracticeView+Layout.swift` | 练习页的排版（按 frame 从上往下手摆）：文章栏、题干与原题图、选项 / 作答、结果、解析、笔记。 | EXERCISE-PLAN.md | — |
| `Sources/Window/Exercise/ExercisePracticeView.swift` | 练习：一次一题（`EXERCISE-PLAN.md §4.2`）。 | EXERCISE-PLAN.md §4.2 | `UniReaderTests/ExercisePracticeTests`、`UniReaderTests/MainThreadIOTests` |
| `Sources/Window/Exercise/ExerciseRecordClear.swift` | 清除做题记录（`EXERCISE-PLAN.md §31`）：练习列表右键与侧栏习题行右键共用的那一步——先问、再归档后清。 | EXERCISE-PLAN.md §31 | — |
| `Sources/Window/Exercise/ExerciseRegionPicker.swift` | 「设置原题区域…」那张表（`EXERCISE-PLAN.md §25`，用户 2026-11-12：「练习题的 PDF 参考图，支持设置区间，这样不用显示完整一页」）。 | EXERCISE-PLAN.md §25 | — |
| `Sources/Window/Exercise/ExerciseScratchPane.swift` | 盖在练习页上的眼前这道题的草稿纸（`EXERCISE-PLAN.md §29`）。 | EXERCISE-PLAN.md §29 | `UniReaderTests/QuestionCardLayoutTests` |
| `Sources/Window/Exercise/ExerciseTabView.swift` | 一个习题标签在阅读窗格里的样子：顶上一条（进度 / 全部重做 / 重做上次做错的 / 只看没做过 / 练习·列表），下面是练习页或列表。 | EXERCISE-PLAN.md §4.2 | — |
| `Sources/Window/Exercise/ExerciseTagEditor.swift` | 改题目标签的那张表：一个 `NSTokenField`，候选来自这一组题里已有的标签。 | EXERCISE-PLAN.md | — |

### `Sources/Window/Floating/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/Floating/FloatingCardView.swift` | 浮在阅读区上的小卡片（参考窗覆盖层 / 跳转历史共用）：系统玻璃底，标题条拖动、边角改尺寸；容器变小时显示夹取但不写回。 | CLEANUP-PLAN.md 决策 9 | `UniReaderTests/FloatingCardGeometryTests` |
| `Sources/Window/Floating/GlassShell.swift` | 浮在内容上的系统玻璃外壳：边和阴影都由系统画，App 不自己加投影、不画描边（决策 9）。 | CLEANUP-PLAN.md 决策 9 | — |
| `Sources/Window/Floating/JumpHistoryCard.swift` | 跳转历史浮窗：浮在阅读区上的一条轨迹列表，点哪条去哪儿。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Floating/RefCard.swift` | 参考窗的覆盖层形态：浮在阅读区上的只读 PDF 小窗，可折叠成一枚气泡。 | REF-WINDOW-PLAN.md | — |
| `Sources/Window/Floating/SearchResultsCard.swift` | 搜索结果浮窗：PDF 搜索命中按页分组列出每一处，点哪条去哪儿。 | APPKIT-REWRITE-PLAN.md | `UniReaderTests/SearchResultsCardTests` |

### `Sources/Window/Image/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/Image/ImageTabView.swift` | 图片标签：整个窗格显示一张图片（笔记目录里的图片文件；2026-12-03 用户定：不再弹快速查看，直接开成标签）。 | APPKIT-REWRITE-PLAN.md | — |

### `Sources/Window/Inspector/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/Inspector/InspectorImageThumb.swift` | Inspector「图片」条目左边的缩略图：缓存里没有时先放占位，后台解好了自己换上。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Inspector/InspectorParts.swift` | Inspector 列表的一段内容：固定的头部 + 条目「怎么建」（建不建由滚动位置决定）。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Inspector/InspectorTabs.swift` | Inspector 的页与「笔记」页的分区。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Inspector/InspectorViewController+Agent.swift` | Inspector「Agent」页。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Inspector/InspectorViewController+Info.swift` | Inspector「信息」页。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Inspector/InspectorViewController+Links.swift` | Inspector「关联」页（`KNOWLEDGE-LINKS-PLAN.md §5`）。 | KNOWLEDGE-LINKS-PLAN.md §5 | — |
| `Sources/Window/Inspector/InspectorViewController+Notes.swift` | Inspector「笔记」页：文字 / 高亮 / 图片 / 书签 / 笔迹 / 草稿纸各分区。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Inspector/InspectorViewController+Reviews.swift` | Inspector 笔记页里的「回顾」分区（`TOC-REVIEW-PLAN.md §3`）。 | TOC-REVIEW-PLAN.md §3 | — |
| `Sources/Window/Inspector/InspectorViewController+Today.swift` | Inspector「今天」页（`SCHEDULE-PLAN.md §4.4`）。 | SCHEDULE-PLAN.md §4.4 | — |
| `Sources/Window/Inspector/InspectorViewController+Widgets.swift` | Inspector 各页共用的小零件：分区标题、空提示、条目行……。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Inspector/InspectorViewController.swift` | 右侧 Inspector：顶部分段切「信息 / 缩略图 / 目录 / 笔记 / 关联 / 今天 / Agent」，只刷新看得见的那一页、数据签名没变就不重建。 | APPKIT-REWRITE-PLAN.md §9.2 | 自测 `inspector` |
| `Sources/Window/Inspector/NoteOutlineView.swift` | Markdown 笔记的目录树（Inspector「目录」页，笔记标签时代替 PDF 目录）。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Inspector/TOCOutlineView.swift` | 目录树（Inspector 目录页、工具栏目录弹窗、参考窗三处共用）。 | REQUIREMENTS.md §1.9 | — |
| `Sources/Window/Inspector/ThumbnailListNSView.swift` | 缩略图列表：点击跳页、当前页描强调色；出图复用 `PageRenderEngine`，停下 150ms 仍可见才请求，视图层最多留 48 张。 | APPKIT-REWRITE-PLAN.md | 自测 `thumbs` |

### `Sources/Window/Markdown/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/Markdown/MarkdownDocView.swift` | 一篇 Markdown 笔记在阅读窗格里的样子：整篇编辑区（引擎包 `MarkdownEditorView`），正文以文件为真源，自动保存三条（停手 0.8 秒 / 视图离开窗口 / App 退出）。 | MARKDOWN-NOTES-PLAN.md §5 | `UniReaderTests/MarkdownSaveFailureTests`、自测 `mdEmbed`、自测 `sharedTabKeepsUnsaved`、`UniReaderTests/MarkdownTableTests` |
| `Sources/Window/Markdown/NoteLinkCandidates.swift` | 输入 `[[` 时列哪些候选、选中后写什么、光标在不在一条 `[[…]]` 里（Mac 的 `NoteLinkCompleter` 与 iOS 的 `NoteLinkList` 共用）。 | KNOWLEDGE-LINKS-PLAN.md §3 | — |
| `Sources/Window/Markdown/NoteLinkCompleter.swift` | 输入 `[[` 时的候选列表（`MARKDOWN-NOTES-PLAN.md §12`；2026-11-12 扩到书 / 书页 / 批注 / 笔记段落，`KNOWLEDGE-LINKS-PLAN.md §3`）。 | MARKDOWN-NOTES-PLAN.md §12；KNOWLEDGE-LINKS-PLAN.md §3 | — |
| `Sources/Window/Markdown/NoteRelink.swift` | 笔记改名 / 挪目录之后，联动改别的笔记里指向它的 `[[…]]`（用户 2026-11-17 定，推翻原红线 9 的「改名不改别人的正文」）。iOS 版也编。 | MARKDOWN-NOTES-PLAN.md | — |
| `Sources/Window/Markdown/NoteWindowController.swift` | Markdown 笔记小窗（用户 2026-09-24「方便编辑笔记，类似参考窗口那样」）：一扇独立的小窗口，里面就是整篇笔记的编辑区（`MarkdownDocView`，不带它自己那行标题——窗口标题栏已经写着了）。 | MARKDOWN-NOTES-PLAN.md | — |
| `Sources/Window/Markdown/SaveFailureBar.swift` | 笔记没存上时贴在窗格顶上的一条：「这篇笔记没存上：原因」+「重试」。 | MARKDOWN-NOTES-PLAN.md | `UniReaderTests/MarkdownSaveFailureTests` |

### `Sources/Window/Panels/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/Panels/DocPickerController.swift` | 选文档弹窗：现在只给参考窗选书用（搜索框 + 本工作区文档列表）。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Panels/ToolbarPanels.swift` | 阅读窗口工具栏弹出的面板：目录、文字识别（OCR）、平板手写服务。 | APPKIT-REWRITE-PLAN.md | — |

### `Sources/Window/QuickOpen/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/QuickOpen/QuickOpenController+Results.swift` | 快速打开的结果：过滤、排版、正文（搜索索引）命中。 | QUICK-OPEN-PLAN.md | — |
| `Sources/Window/QuickOpen/QuickOpenController+Table.swift` | 快速打开的键盘操作与结果表格（行视图）。 | QUICK-OPEN-PLAN.md | — |
| `Sources/Window/QuickOpen/QuickOpenController.swift` | ⌘P 快速打开：浮在当前窗口上方居中的一块玻璃，大号输入框 + 按类别分组的结果，四枚范围按钮（⌘1–⌘4）。 | QUICK-OPEN-PLAN.md §8 | — |
| `Sources/Window/QuickOpen/QuickOpenTOCCache.swift` | ⌘P 搜目录用的目录来源（`QUICK-OPEN-PLAN.md §6.2`）。 | QUICK-OPEN-PLAN.md §6.2 | — |

### `Sources/Window/Schedule/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/Schedule/ScheduleDayList.swift` | 日程页右边的事项列表（`SCHEDULE-PLAN.md §4.2`）：选中那一天的事项；看的是今天时，下面再列「过期没做完」；最后是「没排日期」。 | SCHEDULE-PLAN.md §4.2 | `UniReaderTests/ScheduleDayListTests` |
| `Sources/Window/Schedule/ScheduleItemEditor.swift` | 日程页右下：选中的那件事的详情，就地改、改了就存（`SCHEDULE-PLAN.md §4.3`）。 | SCHEDULE-PLAN.md §4.3 | — |
| `Sources/Window/Schedule/ScheduleMonthView.swift` | 日程页左边的月历（6 周 × 7 天，整个自己画、事项可拖）。 | SCHEDULE-PLAN.md §4.1 | — |
| `Sources/Window/Schedule/ScheduleTabView.swift` | 日程标签在阅读窗格里的样子：顶条（月份 / 今天 / 计划 / 请 Agent 安排）+ 左边月历 + 右边选中那天的事项与详情。 | SCHEDULE-PLAN.md §4 | — |

### `Sources/Window/Sheets/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/Sheets/AgentContextsSheet.swift` | 「管理上下文」（`ACP-AGENT-PLAN.md §12`）：列出这个工作区存下的 Agent 上下文，看 / 改标题与摘要、删除（先进回收站）、带到这段对话里。 | ACP-AGENT-PLAN.md §12 | — |
| `Sources/Window/Sheets/AgentMemoriesSheet.swift` | 「管理记忆」（`ACP-AGENT-PLAN.md §21`）：列出这个工作区的 Agent 记忆，看 / 改正文、自己加一条、删除（先进回收站）。 | ACP-AGENT-PLAN.md §21 | — |
| `Sources/Window/Sheets/BackupsSheet.swift` | 工作区备份面板（方案 `BACKUP-PLAN.md §3.5`）：列出快照、立即备份、还原、在 Finder 中显示、删除。 | BACKUP-PLAN.md §3.5 | — |
| `Sources/Window/Sheets/FormulaSheet.swift` | 手写公式识别的结果面板：选中的那块笔迹、排好版的预览、能改的 LaTeX、复制、插入为文字笔记、失败原因与重试。 | HANDWRITING-MATH-PLAN.md §9.2 | `UniReaderTests/FormulaSheetTests` |
| `Sources/Window/Sheets/MirrorReportOutline.swift` | 离线副本同步面板里那份「合并会做什么」的报告（`MirrorSyncController`）：每条一行，有细节的可展开。 | OFFLINE-MIRROR-PLAN.md | `UniReaderTests/MirrorReportOutlineTests` |
| `Sources/Window/Sheets/MirrorSheetControllers.swift` | 离线副本的两张面板：建副本、同步预览（干跑结果 + 确认合并）。 | OFFLINE-MIRROR-PLAN.md | — |
| `Sources/Window/Sheets/NewBoardSheet.swift` | 新建画板笔记（`BOARD-NOTE-PLAN.md §9.4`）：先选模式——无限画布 / 分页；分页再选页面大小（含横竖）、背景模板、初始页数。 | BOARD-NOTE-PLAN.md §9.4 | `UniReaderTests/SelectionByIdentityTests` |
| `Sources/Window/Sheets/NoteSheets.swift` | 批注 / 图片笔记的编辑弹窗、看大图、笔记类型管理；一律以 sheet 弹出（⌘↩ 保存、Esc 取消）。 | APPKIT-REWRITE-PLAN.md | `UniReaderTests/NoteEditorCancelTests` |
| `Sources/Window/Sheets/ServerSheets.swift` | 连接服务器的两张面板：从服务器打开、上传到服务器。 | SERVER-MODE-PLAN.md §2 | — |
| `Sources/Window/Sheets/TOCReviewSheets.swift` | 自建目录项、回顾点的编辑框（`TOC-REVIEW-PLAN.md`）。 | TOC-REVIEW-PLAN.md | — |
| `Sources/Window/Sheets/TrashSheet.swift` | 回收站面板：列出被删掉的条目，逐条恢复、彻底删除、清空。 | BACKUP-PLAN.md §2.7 | — |

### `Sources/Window/Sidebar/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/Sidebar/SidebarNode.swift` | 侧栏里的一个节点（`NSOutlineView` 要引用类型的 item）。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Sidebar/SidebarViewController+Cells.swift` | 侧栏的行视图：段头、书、笔记、网页、图片……每种节点一行的样子。 | APPKIT-REWRITE-PLAN.md | `UniReaderTests/DisabledLookTests` |
| `Sources/Window/Sidebar/SidebarViewController+Drag.swift` | 侧栏拖拽：Finder 拖进来的 PDF + 同一组里拖拽排序（`SIDEBAR-DRAG-PLAN.md`）。 | SIDEBAR-DRAG-PLAN.md | — |
| `Sources/Window/Sidebar/SidebarViewController+Menus.swift` | 侧栏的右键菜单：按条目种类各一个构建函数，以及改名 / 新建 / 删除等弹窗。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Sidebar/SidebarViewController+QuickLook.swift` | 侧栏里的图片：空格 / 右键用系统快速查看（单击开成图片标签）。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Sidebar/SidebarViewController+SelfTest.swift` | 侧栏给自测用的访问口（只在 Debug 包里有）。 | APPKIT-REWRITE-PLAN.md | — |
| `Sources/Window/Sidebar/SidebarViewController.swift` | 侧栏：当前工作区的书库 / 笔记 / 画板 / 网页 / 习题各段（`NSOutlineView` 源列表），按段订阅、按节点身份增量更新；多选、右键、从 Finder 拖 PDF 进来。 | SIDEBAR-DRAG-PLAN.md | 自测 `exercise`、自测 `sidebarSegments` |
| `Sources/Window/Sidebar/SidebarViews.swift` | 书库里一本书的那一行（图标 + 书名；服务器工作区里正在下载的行尾带进度）。 | APPKIT-REWRITE-PLAN.md | — |

### `Sources/Window/Web/`

| 文件 | 一句话 | 方案文档 | 测试 |
|---|---|---|---|
| `Sources/Window/Web/ReaderWindowController+Web.swift` | 网页（`docs/WEB-DOC-PLAN.md`）在窗口这一层的入口：导入 / 重新导入一个课件文件夹。 | WEB-DOC-PLAN.md | — |
| `Sources/Window/Web/WebDocPage.swift` | 网页视图里和平台无关的一半：`WKWebView` 配置、取文件的协议 `unireader-web://`、页面消息怎么答、本机记着的位置。iOS 也编它。 | WEB-DOC-PLAN.md §3 | 自测 `webDocShow` |
| `Sources/Window/Web/WebDocView.swift` | 网页标签在阅读窗格里的样子：顶条（后退 / 前进 / 首页 / 重新载入 / 标题 / 在浏览器中打开）+ `WKWebView`。 | WEB-DOC-PLAN.md §3 | `UniReaderTests/BoundedStateTests`、`UniReaderTests/WebScrollTests` |
