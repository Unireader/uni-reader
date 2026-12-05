# 代码审查：存储 / 同步 / 服务器（只读，2026-12-05）

范围：`Sources/Store/`、`Sources/Sync/`、`Sources/ServerSync/`、`Sources/Server/`（平板用的局域网服务）、`server/`（不含符号链接的自有源码与 `server/Tests/`）。
方法：Linux 实例上只用 grep / 读文件，没有编译。死代码先去掉注释再数引用，范围包括 `Sources/`、`server/Sources`、`server/Tests`、`spike/`，涉及跨端契约的再查 `android/`。

已在 `docs/CLEANUP-NOTES.md` 里的不重复列：三.表里 `LibraryStore.swift` 2410 行按表拆（本文 C.1 给出具体拆法）、四.1「没有测试 target、spike 迁移」（本文 F 给出可迁清单）、四.2 spike 写死的旧断言。

先回答几个专门问到的问题：

- **离线镜像（`Mirror*`）有没有因为服务器模式而过时？没有。** 「保留离线副本」菜单仍在（`Sources/Window/ReaderWindowController.swift:1535`），`WorkspaceManager+Mirror` / `MirrorSheetControllers` 都在用；而且 `MirrorFp` / `MirrorDiff` / `MirrorApply` / `MirrorStore.syncBase` 已经成了服务器同步的核心（`SyncClient`、`HostedWorkspace.pushLocked` 都调它们）。真正的问题是**名字**：通用的「行指纹 + 三方判定 + 写入 + 基线表」挂着 Mirror 的名字，连接口子也叫 `withMirrorDB`，读代码的人会误以为只和离线副本有关（见 D.1、D.18）。
- **`try?` 吞掉写入错误**：本区内是 `writeNotesBatch` / `writeBoardItemsBatch` 逐条 `try?`（D.11）；更大的面在 App 层：`try? store.<写方法>` 共 66 处（`WorkspaceManager.swift` 37 处）。根子是 `SQLiteDB.close()` 的设计「关了之后抛错、上层一律 `try?` 退化成空操作」（`Sources/Store/SQLite.swift:74-80`），于是「库已关」和「磁盘满 / 约束冲突」分不出来（D.11）。
- **服务器测试数量**：`server/Tests` 里实际有 **70** 个 `func test…`（核心 59 + HTTP 11），文档写 59（E.9）。spike 里有 **17 个**只依赖 `Sources/Store` / `Sources/Sync` 的脚本可以直接搬进 `server/` 的 `swift test`（F.1）。

---

## A. 死代码 / 没人用的代码（10 条）

| # | 位置 | 证据 | 建议 | 把握 |
|---|---|---|---|---|
| A.1 | `Sources/ServerSync/ServerSyncCoordinator.swift:188-209` `prepareToOpen` | 全仓库只有定义和注释提到（同文件 :9 自己写着「旧，已无调用方」、:125、:782）；`spike/`、`server/` 都没有 | 删函数，顺手改 :9 :125 :782 三处注释 | 高 |
| A.2 | `Sources/Store/LibraryStore.swift:780` `setMarkdownPath`、`:791` `setMarkdownGroup`、`:794` `setMarkdownSortOrder` | 去注释后全仓库 0 处引用（含 spike）；安卓是自己的 Kotlin 存储，不调这里 | 删 | 高 |
| A.3 | `Sources/Server/WireCodec.swift:111` `phaseName` | 0 处引用；解码那边是内联比较（`:924`、`:931`） | 删 | 高 |
| A.4 | `Sources/ServerSync/WorkspaceManager+ServerLive.swift:16` 集合里的 `"location"` | `location` 不在 `MirrorFp.specs` 里，也不是通道表，同步永远不会带它（`OFFLINE-MIRROR-PLAN §4`「绝不同步」） | 从集合里去掉 | 高 |
| A.5 | `Sources/Sync/SyncClient.swift:307-329` `round`（同步版） | 只有 `server/Tests/UniServerCoreTests/Fixture.swift:36` 用；App 走 `roundAsync`（`ServerSyncIO.swift:46`）。两份几乎逐行相同 | 测试改用 `roundAsync`（XCTest 支持 `async` 测试），删同步版 | 高 |
| A.6 | `Sources/Store/LibraryStore.swift:1010` `linkVariant`、`:775` `renameMarkdownDoc`、`:1969` `allAgentTurns`、`:217` `trashSummary` | 生产代码 0 处，只有 spike 调（`store-test.swift:48`、`markdown-link-test.swift:329`、`agent-memory-test.swift:112`、三个 spike 调 `trashSummary`） | 产品里确实不用的就删，spike 改测真正在用的路径（如「关联为同一文档」现在走 `mergeDocument`，`WorkspaceManager.swift:773`） | 中 |
| A.7 | `Sources/Store/WebAssets.swift:282` `storedHashes` | 只有 `spike/web-doc-test.swift:78,146` | 同上：要么当测试辅助移出产品代码，要么删 | 中 |
| A.8 | `Sources/ServerSync/ServerClient.swift:129` `vectorPage` | App 不从服务器拉向量（只有安卓拉），只有 `spike/server-client-test.swift:589-602` 用来测服务器接口 | 留着就在注释里写明「只给端到端测试」；或把这段测试挪到 `server/Tests` 直接调 `WorkspaceVectors` | 中低 |
| A.9 | `Sources/Server/LANServer.swift:285-300`（`/page.png` 不带 `i=` 时用 `currentPageIndex`、不带 `w=` 时用 `defaultPageWidth`）及 `:84-86` `defaultPageWidth` | 注释自己说这两条兜底是给「浏览器采集页」的，采集页 2026-10-30 已删；安卓唯一客户端每次都带 `i` 和 `w`（`android/…/pad/PageFetcher.kt:228-229`） | 缺参数直接回 400，删兜底与相关注释 | 中 |
| A.10 | `server/Sources/UniServerCore/HostedWorkspace+Watch.swift:18` `changeState`（public） | 生产代码不用，只有测试（`WatchTests` 7 处、`HTTPTests.swift:552`） | 作为测试接口可以留，但改成 `internal` + `@testable import`，别占 public 接口 | 低 |

---

## B. 重复代码（19 条，另列「刻意的跨端两份」）

### B-1 该收成一份的

1. **服务器分页拉取的循环写了 5 遍**：`SyncClient.swift:111-117`（`catchUp`）、`:284-296`（`fetchPulled`）、`:316-322`（`round`）、`:346-352`（`roundAsync`）、`ServerSyncIO.swift:83-92`（`fetchCatchUp`）。→ 一份 `SyncClient.fetchPulled(since:filter:pull:)`，其余调它。
2. **补拉旧版跳过的新表两份实现**：`SyncClient.catchUp`（`SyncClient.swift:102-121`）与 `ServerSyncIO.fetchCatchUp` + `applyCatchUp`（`ServerSyncIO.swift:83-106`）。后者注释原话「与 `SyncClient.catchUp` 的后半段同一套规则（那份在 `Sources/Sync/`、服务器也编，这里不去改它）」——明说是绕开不改。→ 把 `SyncClient.catchUp` 拆成「拉（只走网络）」和「清基线 + 应用 + 记上（只碰库）」两个函数放在 `Sources/Sync/`，`closedRound` 与 `catchUpWhileOpen` 都调这两个。
3. **整表重写基线两份**：`MirrorStore.rebuildSyncBase`（`MirrorStore.swift:109-122`）与 `SyncClient.writeBase`（`SyncClient.swift:51-63`），都是「建表 → DELETE → 逐行 INSERT」一个事务。→ `MirrorStore.writeSyncBase(db, base)` 一份，`rebuildSyncBase` = `writeSyncBase(specState(db))`。
4. **`bind(Any?) -> SQLiteDB.Value` 两份逐字相同**：`MirrorApply.swift:90-99`、`SyncRows.swift:135-144`。→ `SQLiteDB.Value.init(any:)` 放 `SQLite.swift`。
5. **SQL 小工具到处手写**：占位符 `Array(repeating: "?", …)` / `map { _ in "?" }` 22 处（`LibraryStore` 9、`TrashStore` 6、`MirrorApply:214`、`MirrorStore:160`、`SyncRows:65,116`、`SyncClient:107`、`ServerSyncIO:100`、`ServerTrash:112`）；`PRAGMA table_info` 取列名 5 处（`LibraryStore.swift:610`、`MirrorApply.swift:87`、`SyncRows.swift:110`、`TrashStore.swift:356`、`ServerTrash.swift:72,80`）；查表在不在 `sqlite_master` 5 处（`MirrorStore.swift:224,296`、`SyncRows.swift:146`、`TrashStore.swift:352`、`ServerTrash.swift:73`）；按 500 个一批的 `IN (...)` 循环 3 处（`MirrorStore.swift:153-170`、`SyncRows.swift:59-73`、`ServerTrash.swift:107-109`）。→ `SQLiteDB` 的一个扩展（`placeholders(n)` / `columns(of:schema:)` / `hasTable` / `queryIn(chunked:)`）。
6. **meta 读写各写一遍**：`INSERT INTO meta(key,value) … ON CONFLICT` 9 处（`LibraryStore.swift:669`、`SyncClient.swift:71,93`、`ServerExport.swift:230`、`MirrorBuilder.swift:193`、`HostedWorkspace.swift:430,489`、`HostedWorkspace+Notes.swift:192`、`ServerStore.swift:119`）；`SELECT value FROM meta WHERE key` 约 24 处（本区 17 处，如 `SyncClient.swift:66,85,126`、`ServerSyncIO.swift:25`、`HostedWorkspace.swift:103,120,123,455,484`）。→ `SQLiteDB.metaValue(_:)` / `setMetaValue(_:_:)` 一处。
7. **「偷看一眼工作区库」四份**：`LibraryStore.peekWorkspaceName`（`:621-627`）、`peekIdentity`（`:646-660`）、`ServerSyncIO.serverLink`（`ServerSyncIO.swift:20-30`）、`HostedWorkspace.install` 里的版本偷看（`HostedWorkspace.swift:102-104`）。`ServerSyncCoordinator.endpoint`（`:162-168`）一次调用就开两条短连接（`serverLink` + `peekIdentity`）。→ 一个 `LibraryStore.peek(folder:) -> Identity`（含 `srv_url` / `srv_id` / `schema_version`），用只读连接（见 G.6）。
8. **「variant 在本机哪个文件」的路径换算三份**：`WorkspaceManager.resolvedPath`（`Sources/App/WorkspaceManager.swift:520`）、`ServerSyncIO.localPDF`（`ServerSyncIO.swift:142-152`，注释写「口径同 `WorkspaceManager.resolvedPath`」）、`ServerSyncIO.prepareUpload`（`:396-402`）。→ 一个纯函数（`LibLocation` + 工作区根 → URL）放 Store 层。
9. **往 `location` 表插行的裸 SQL 五处**：`LibraryStore.swift:817,850`、`ServerSyncIO.swift:408`、`ServerExport.swift:198`、`MirrorBuilder.swift:157`。后三处是对快照库（裸 `SQLiteDB`）写，用不上 `LibraryStore` 的方法——根子见 C.1 的拆法（每张表的读写写成「对一条连接的函数」）。
10. **网页清单里的文件哈希收集三份**：`LibraryStore.webFileHashes`（`:1318`）、`ServerSyncIO.downloadMissingWebFiles`（`:178`）、`ServerSyncIO.prepareUpload`（`:420`），另有 `MirrorBuilder.webFilesToCopy`（`MirrorBuilder.swift:228`）。→ 都用一份对连接的函数。
11. **「复制出一份工作区」三套流程**：`MirrorBuilder.create`（`MirrorBuilder.swift:96-222`，`VACUUM INTO` → 拷 PDF / 图片 / 网页 → 换身份 meta → 基线）、`ServerExport.prepare`（`ServerExport.swift:66-218`，同样的前几步）、`ServerSyncIO.prepareUpload`（`ServerSyncIO.swift:381-428`）。`ServerExport` 已经借用了 `MirrorBuilder.imagesToCopy` / `webFilesToCopy`，说明公共部分存在。→ 抽一个「快照库 + 按库里的行拷文件资产」的工具，三者只保留各自不同的那步（身份怎么换、基线要不要）。
12. **表名的日常说法两份，而且都不全**：`ServerSyncCoordinator.tableName`（`:97-112`，走 `L()`）缺 `agent_memory` / `agent_turn` / `schedule_*` / `web_doc` / `web_kv`；`MirrorReport.tableName`（`MirrorReport.swift:30-48`，写死中文）缺 `agent_*` / `schedule_*` / `web_*`。缺的会把原始表名显示给用户（`MirrorReport.swift:32-33` 注释里用户就问过「这是什么意思」）。→ 在 `MirrorFp.TableSpec` 上加一个说法字段（与 `specs` 同处维护，加表时不会漏），App 侧再本地化。
13. **外键连带删除的关系写了三处**：`ServerTrash.children`（`ServerTrash.swift:14-19`）、`HostedWorkspace.parentTables`（`HostedWorkspace.swift:52`，就是前者的键）、`TrashStore.documentTables` / `boardTables`（`TrashStore.swift:23-34`）。→ 一份表关系（可从 `PRAGMA foreign_key_list` 现取，或在 `TableSpec` 上声明父表），三处派生。
14. **`struct Key { table; rowId }` 同一个模块里两份**：`SyncClient.swift:23`、`HostedWorkspace.swift:210`（服务器把 `Sources/Sync` 编进同一个模块）。→ 用一个。
15. **客户端私有 meta 键分散**：`SyncClient.detach` 删 3 个（`SyncClient.swift:124-131`），`ServerExport.makeStandalone` 再用 `LIKE 'srv\_%'` 补删（`ServerExport.swift:223-234`，注释点名「如补拉记号 `srv_catchup`」），服务器 `install` 又另有一张 `deviceLocalMeta`（`HostedWorkspace.swift:46-48`）。→ 见 D.6。
16. **同步行的 note 列映射三份**：`LibraryStore.upsertNote`（`:1184-1198`，按位置绑定）、`LibraryStore.note(_:)`（`:2297-2307`，按名字读）、`HostedWorkspace+Web.webEdits` 手拼字典（`HostedWorkspace+Web.swift:262-273`）。→ 一份 `LibNote ↔ 行` 的转换，网页写入也走它。
17. **HTTP 的 JSON 结构体客户端、服务器各一份**：App `ServerClient.Paired` / `Info` / `WorkspaceInfo` / `Change`（`ServerClient.swift:51-61,182-187`）对服务器 `PairResponse` / `InfoResponse` / `WorkspaceDTO` / `WaitDTO`（`server/Sources/UniServerHTTP/ServerApp.swift:658-666,723`）。字段名一改就静默对不上。`SyncNotes.ListResponse` 已经是两边共用一份的先例（`Sources/Sync/SyncNotes.swift:43`）。→ 这几个结构体挪进 `Sources/Sync/`（服务器 HTTP 层要用就标 `public`，或像笔记清单那样由核心层编码成字节）。
18. **小端字节读写器两份**：`WireCodec.BW` / `BR`（`WireCodec.swift:166-206,573-626`）与 `SyncWire` 的 `Writer` / `Reader`。协议不同但原语相同。→ 低优先级，可共用一个字节读写器。
19. **`PageDiskCache` 放错目录**：在 `Sources/Server/PageDiskCache.swift`，但阅读区也在用（`Sources/App/PageRenderEngine.swift:349,377`，`PageDiskCache.reader`）。→ 挪到 `Sources/App/` 或 `Sources/Support/`。

### B-2 刻意的跨端两份（保持同步，不要合并）

| Mac / 服务器 | 另一份 | 有没有自动核对 |
|---|---|---|
| `Sources/Sync/SyncWire.swift` + `SyncVecWire.swift` | 安卓 `local/server/SyncWire.kt` | 有：`spike/sync-wire-vectors.txt`（`sync-wire-test.swift` ↔ `SyncWireTest`） |
| `Sources/Store/MirrorFingerprint.swift`（`MirrorFp.specs`） | 安卓 `local/store/MirrorFp.kt` | 有：`spike/mirror-fp-vectors.txt` |
| `MirrorDiff` / `MirrorApply` / `MirrorStore` / `MirrorBuilder` / `MirrorReport` | 安卓 `local/mirror/*` | 有：`MirrorDiffTest` 等 |
| `LibraryStore.migrate()` 建表语句 | 安卓 `local/store/Schema.kt`（`DDL` + `ADD_COLUMNS`，`:400`） | **没有**：「逐字相同」只靠人看（F.4） |
| `Sources/Sync/SyncDeleteGuard.swift` | 安卓 `local/server/SyncDeleteGuard.kt` | spike `sync-delete-guard-test.swift`，没有跨端向量 |
| `SyncNotes` + `ServerNoteSync` | 安卓 `local/server/NoteSync.kt` | 端到端 `spike/android-server-e2e.sh` |
| `SyncClient.catchUpTables`（`SyncClient.swift:81`） | 安卓 `SyncClient.CATCH_UP_TABLES`（`SyncClient.kt:86`） | 没有 |
| `Sources/Server/WireCodec.swift` | 安卓 `pad/WireCodec.kt`、`spike/wire.js` | 有：`wire-codec-test` / `wire-cross-test.js` |
| `Sources/Store/InkPointsBlob.swift` | 安卓 `local/store/InkPointsBlob.kt` | 有：`spike/ink-blob-vectors.txt` |
| `LANServer.pageWidthSteps`（`LANServer.swift:83`） | 安卓 `shared/PageWidths.kt` | **没有** |
| `Pairing.fingerprint` | 安卓 `MacDiscovery` | 有：`pairing-fp-test.swift` |
| `MirrorFp.syncedMetaKeys`（`MirrorFingerprint.swift:217`） | 安卓 `MirrorFp.kt:263` | 两边**故意不同**（安卓没有三个排序键），注释已写 |

---

## C. 过长的文件与函数

### C.1 超过 800 行的文件（3 个）

**`Sources/Store/LibraryStore.swift`（2422 行，CLEANUP-NOTES 三. 已记）** —— 具体拆法：

关键一步不是「按 `extension LibraryStore` 切文件」，而是**把每张表的读写写成「对一条连接的函数」**（`enum NoteTable { static func upsert(_ db: SQLiteDB, _ n: LibNote) … }`），`LibraryStore` 只做薄的转发。这样 B.9 / B.10 / B.16 那些对快照库写的地方（`ServerSyncIO`、`ServerExport`、`MirrorBuilder`、服务器 `HostedWorkspace+Web`）都能复用同一份 SQL 和行映射，`withMirrorDB` 的口子也能收窄（D.1）。

| 新文件 | 来自现在的行 | 约行数 |
|---|---|---|
| `LibraryStore.swift`（打开 / 关闭、id 别名、整库快照、给 Mirror / Trash / Stats 的转发） | 1-220 | 200 |
| `LibrarySchema.swift`（建表 + 补列，见 D.9） | 221-619 | 380 |
| `LibraryStore+Meta.swift`（meta、身份、偷看） | 621-703 | 90 |
| `DocumentTable.swift`（document / variant / location / 导入 / 合并 / 原地改内容） | 705-748, 802-1021 | 270 |
| `MarkdownDocTable.swift` | 749-800 | 50 |
| `NoteTable.swift`（note、笔迹窄查、批量写） | 1023-1205 | 180 |
| `InkLayerTable.swift` + `ScratchPadTable.swift` | 1206-1286 | 80 |
| `InkCompaction.swift`（v18 整理） | 1434-1492 | 60 |
| `WebDocTable.swift` | 1287-1358 | 70 |
| `BoardTable.swift` | 1360-1432, 1493-1507 | 90 |
| `ImageTable.swift` | 1509-1595 | 90 |
| `ExerciseTable.swift` | 1597-1901 | 300 |
| `AgentTables.swift`（context / memory / turn） | 1903-1989 | 90 |
| `ScheduleTable.swift` | 1991-2096 | 105 |
| `ContentCaches.swift`（page_geom / page_align / ocr_page） | 2098-2215 | 120 |
| 行映射（2217-2422）**拆散**，各自跟着所属表的文件走 | — | — |

**`Sources/ServerSync/ServerSyncCoordinator.swift`（1118 行）** —— 按职责拆成扩展文件：

| 新文件 | 来自 | 内容 |
|---|---|---|
| `ServerSyncCoordinator.swift` | 1-168, 1070-1118 | 状态、冲突 / 删除确认、退出、错误分类 |
| `+ClosedRound.swift` | 170-250 | 打开前 / 关掉后那一轮 |
| `+LiveSession.swift` | 252-588 | 开着时的会话：`tick` / `watchLoop` / `pullWhileOpen` / `push` / 补拉 / 向量 |
| `+PDFs.swift` | 590-750 | 预取、下载、保持离线、移除本机文件 |
| `+Launcher.swift` | 752-908 | 启动页：从服务器打开 / 下载到本机 / 导出 |
| `+Admin.swift` | 910-1068 | 改名、从服务器删除、文件夹改名、上传、变回本地 |

另外把「什么时候推」的判断（`Session` 里的 `dirtyAt` / `quietBeforePush` / `minPushInterval` / `heartbeat` / `dbPending`，`:254-292,338-356`）抽成一个纯值类型，才能测（F.5）。

**`Sources/Server/WireCodec.swift`（1035 行）** —— 两个函数就占了 765 行（见 C.2）。按 `PROTOCOL.md §4` 的小节拆：`WireCodec+Control`（§4.1）、`+State`（§4.2）、`+Realtime`（§4.3）、`+Scratch`（§4.4）、`+Board`（§4.8）、`+Exercise`（§4.9）、`+Markdown`（§4.10 / §4.11），每个文件里放该组 opcode 的编码和解码，`encode` / `decode` 只按 opcode 分派。

（接近上限的：`Sources/Server/LANServer.swift` 781 行，`route` 与 `handle` 各约 80 行。）

### C.2 超过 80 行的函数（13 个，不含测试）

| 函数 | 位置 | 行数 | 拆法 |
|---|---|---|---|
| `WireCodec.decode` | `WireCodec.swift:627-1034` | 408 | 同上，按 opcode 组分到各文件，主函数只剩分派表 |
| `UniServerApp.router` | `server/Sources/UniServerHTTP/ServerApp.swift:51-437` | 387 | 按路由组拆成 `addPairingRoutes` / `addWorkspaceRoutes` / `addSyncRoutes` / `addFileRoutes` / `addNoteRoutes` / `addVectorRoutes` / `addWebReaderRoutes`，与文件头的路由表分组一致 |
| `LibraryStore.migrate` | `LibraryStore.swift:223-607` | 385 | 见 D.9 |
| `WireCodec.encode` | `WireCodec.swift:213-569` | 357 | 同 `decode` |
| `ServerExport.prepare` | `ServerExport.swift:66-218` | 153 | 按注释里已有的 ①~④ 拆成四个私有函数；与 B.11 一起做 |
| `UniReaderServer.main` | `server/Sources/unireader-server/UniReaderServer.swift:25-158` | 134 | 每个子命令一个函数 |
| `MirrorBuilder.create` | `MirrorBuilder.swift:96-222` | 127 | 按注释 ①~⑥ 拆；与 B.11 一起做 |
| `HostedWorkspace.pushLocked` | `server/Sources/UniServerCore/HostedWorkspace.swift:213-323` | 111 | 带着 `swiftlint:disable:next function_body_length`（`:212`）。按注释 ①~⑥ 拆：`normalize` / `decide` / `archiveDeletes` / `applySpecRows` / `outcomes` / `pushChannels` |
| `MirrorApply.write` | `MirrorApply.swift:139-224` | 86 | 孤儿 / 唯一键撞车的几种跳过判断挪成一个 `skipReason(row:)`（服务器 `HostedWorkspace.skipReason` 是同一套规则的事后版，可共用） |
| `StatsStore.exercises` | `StatsStore.swift:382-464` | 83 | 分组统计各一个函数 |
| `MirrorApply.apply` | `MirrorApply.swift:347-427` | 81 | 源盘一侧 / 镜像一侧各一个函数 |

---

## D. 补丁式写法（19 条，给出更合适的做法与把握）

1. **`withMirrorDB` 名义上是「唯一例外」，实际是到处用的连接口子**（`LibraryStore.swift:108-116`）。注释写「只此一处……别拿它当拿连接的口子用」，实际生产代码约 30 处在用：App 的 `ServerSyncIO.swift:43,224`、`ServerSyncCoordinator.swift:300,348,395,429,476,536,979,1040,1059`、`WorkspaceManager+Exercise.swift:135`；服务器 `HostedWorkspace*.swift` 十几处；其中 `withMirrorDB { $0 }` 直接把连接带出作用域（`ServerSyncIO.swift:43`、`ServerSyncCoordinator.swift:395,429,476,536`）。→ 承认现实：Store / Sync 层的协作者（`TrashStore`、`MirrorStore`、`StatsStore`、`SyncClient`、服务器核心）本来就按连接工作，给一个名字诚实的 `connection`（只在 Store / Sync 层用），配合 C.1 的「每张表 = 对连接的函数」；App 层（`ServerSyncCoordinator`、`WorkspaceManager+Exercise`）改调 `LibraryStore` 上有名字的方法。**把握：注释与代码不符是确定的；新接口的形状中等。**
2. **跨线程共用一条连接时，`transaction` 不持锁**（`SQLite.swift:198-202`；锁只按单条语句，`:24-36` 注释承认「别的线程能读到未提交的中间态」，但没说写）。后台线程的 `compactInkPoints` 每批开 `db.transaction`（`LibraryStore.swift:1476`，由 `WorkspaceManager.swift:240-245` 在打开工作区时放到全局队列跑），同一时刻主线程可能也在开事务（开工作区后 `watchLoop` 发现修订号不一致会立刻 `pullWhileOpen` → `SyncClient.applyPulled` 的 `db.transaction`，`SyncClient.swift:244`）。结果是其中一边 BEGIN 报「已在事务中」失败；或者主线程的单条写（落笔存库）被并进后台那个事务，后台回滚时一起丢。`SyncClient.swift:186-190` 的注释已经意识到「在别人的事务中途插进 BEGIN / ROLLBACK 会把别人的写一起带走」，但只用在了推送那一步。→ 两种正经做法选一：① 所有多语句事务都走同一个持锁到 COMMIT 的入口（`exclusiveTransaction` 那样，但等待而不是返回 false）；② 后台维护（整理笔迹、离线镜像合并）用自己的第二条连接（WAL 下有 `busy_timeout` 兜底）。**把握：中高。**
3. **补拉两份**（B.2），注释明说「这里不去改它」。→ 拆 `SyncClient.catchUp`。**把握：高。**
4. **分页循环 5 份**（B.1）。**把握：高。**
5. **只为测试留着的同步版 `round`**（A.5）。**把握：高。**
6. **客户端私有 meta 键没有一份清单**：`SyncClient.detach`（`SyncClient.swift:124-131`）漏了 `srv_catchup`（`:78`），于是 `ServerExport.makeStandalone` 用 `LIKE 'srv\_%'` 补删（`ServerExport.swift:227`）；「变回本地工作区」（`ServerSyncCoordinator.swift:1051-1060` → `SyncClient.detach`）仍会留下 `srv_catchup`。→ `SyncClient.clientPrivateMetaKeys = [srv_url, srv_id, srv_pulled_rev, srv_catchup]`，`detach` 用它，`makeStandalone` 只调 `detach`；同理服务器的 `deviceLocalMeta` 与 `exportSnapshot` 删的服务器私有键各成一份清单。**把握：高。**
7. **表名说法两份且不全**（B.12）。**把握：中。**
8. **外键关系三份**（B.13）。**把握：中。**
9. **`migrate()` 是一个 385 行的函数**（`LibraryStore.swift:223-607`）：一大段 DDL + 一串 `addColumnIfMissing` + 每个版本一行注释；不在事务里；最后无条件写 `schema_version`（见 G.2）。安卓 `Schema.kt` 已经是声明式的（`DDL` 列表 + `ADD_COLUMNS` 列表，`Schema.kt:400`，整个迁移包在一个事务里，`:460-470`）。→ Mac 改成同样的形状：`LibrarySchema.createStatements`（每张表一条）+ `LibrarySchema.addedColumns: [(version, table, column, decl)]` + 一个短的 `migrate(db)`（一个事务、只升不降）。两边形状一致之后，「逐字相同」可以写测试自动比（F.4）。**把握：高。**
10. **行映射的样板代码**（`LibraryStore.swift:2217-2422`，约 200 行 `r["x"] as? String ?? ""`）：每列一个默认值，列名写错、类型变了都静默成默认值；时间解析失败一律变成「现在」（G.11）。→ `SQLiteDB.Row` 加按列名取值（`r.text("id")`、`r.date("created_at")`），每个模型一个 `init(row:)`，跟着 C.1 拆到所属表的文件；热路径照旧用按位置的 `query(_:row:)`。**把握：中。**
11. **批量写逐条 `try?`、不报不记**（`LibraryStore.swift:1056-1061`、`:1427-1432`）：磁盘满、库已关、约束冲突全部静默，调用方以为写成了（快照已更新，下次对账不会重写）。App 层同类 66 处 `try? store.<写>`。→ `SQLiteDB` 区分「库已关」（专门的错误类型，上层可以安心忽略）和其它失败；批量写返回没写成的 id 并打日志，调用方据此不更新快照。**把握：中。**
12. **局域网服务里给已删除的浏览器采集页留的兜底**（A.9）。**把握：中。**
13. **`MirrorReport` 在 Store 层写死中文**（`MirrorReport.swift:17-58` 及以下各处）：服务器也编这个文件，所以没法用 `L()`；但它的输出直接显示在界面上（`Window/Sheets/MirrorSheetControllers`），违反「UI 文案一律走 `L`」。→ Store 层只产出结构化结果（类别、数量、书 id），文字在 App 层拼。**把握：中低。**
14. **偷看工作区库四份、用读写连接**（B.7、G.6）。**把握：中。**
15. **`pushLocked` 过长并压了 lint 警告**（C.2）。**把握：高。**
16. **复制工作区三套流程**（B.11）。**把握：中。**
17. **HTTP JSON 结构体两份**（B.17）。**把握：中。**
18. **通用同步核心挂着 Mirror 的名字**：`MirrorFp` / `MirrorDiff` / `MirrorApply.write` / `MirrorStore.syncBase` 现在同时是离线副本和服务器同步的核心，`MirrorDiff.Side` 的 `.source` / `.mirror` 在服务器场景下要靠注释翻译成「服务器 / 本机」（`SyncClient.swift:9`、`HostedWorkspace.swift:11`）。→ 只在 Mac 侧把通用部分归到一个中性的名字下（例如 `RowSync`），离线副本专有的（`MirrorBuilder`、`MirrorReport`、借出记录 / 血缘 meta）保留 Mirror。⚠️ 安卓同名文件、文档里大量「`MirrorFp.specs`」引用都要跟着改，成本不小，**建议只在清理时一并评估，把握：低。**
19. **`LibraryStore` 的回收站 / 镜像转发方法一长串**（`LibraryStore.swift:89-219`）：每个只是把私有的 `db` 传给 `TrashStore` / `MirrorStore`，是为了守「连接不出这个类」，而这条约定已被 D.1 打破。→ 随 D.1 一起定：要么真守（这些转发保留、`withMirrorDB` 收掉），要么承认 Store 层按连接协作（转发全删）。不要两头都占。**把握：中。**

---

## E. 注释 / 文档与代码对不上（16 条）

1. `Sources/Store/LibraryStore.swift:108-116` `withMirrorDB` 注释「唯一例外、只此一处」——实际约 30 处（D.1）。
2. `Sources/Store/LibraryStore.swift:7` 类注释「非线程安全，请在主线程使用」——实际 `compactInkPoints`（后台队列）、`inkRows`（`:1078` 注释自己说「在后台线程调」）、`SyncClient.localChanges`（`ServerSyncCoordinator.swift:542-544` 的 `Task.detached`）都在后台用同一实例。
3. `Sources/ServerSync/ServerSyncCoordinator.swift:6-11` 文件头的时机表：「开着时……只推不拉：不往开着的文档里写（那是 S4 的事）」——S4 已做（`watchLoop` `:390`、`pullWhileOpen` `:468`、`WorkspaceManager+ServerLive.applyRemoteRows`）；`prepareToOpen` 一行应随 A.1 删掉；`:125`、`:782` 也还在引用 `prepareToOpen`。
4. `docs/agents/STRUCTURE.md:21`「开着时**不往开着的文档里写**服务器的改动（S4 才做）」——同上，已过时。
5. `docs/agents/STRUCTURE.md` **没有 `Sources/Store/` 的条目**（`LibraryStore` / `SQLiteDB` / `Mirror*` / `InkPointsBlob` / `InkPayloadFast` / `ImageAssets` / `WebAssets` / `StatsStore` 都只在别的条目里顺带提到），而 `AGENTS.md`「结构要点」要求「改哪个模块，先读 STRUCTURE.md 对应条目」。`Sources/Server/` 条目（`:14-15`）也没列 `WireCodec` / `PageRenderer` / `PageDiskCache` / `Pairing`。
6. `Sources/Sync/SyncClient.swift:186-190` `recordPushed` 注释「工作区开着时（只推不拉）单独用它」——开着时现在也拉；而且它给出的理由（别在别人事务中途 BEGIN）恰好和 `applyPulled` 在同一条连接上开事务相矛盾（D.2）。
7. `docs/PROTOCOL.md:986`（§9.5）「开着工作区时只推，不问服务器、不改本机已有文件」——`pullWhileOpen` 收到通知后跑 `syncNotes(mode: .full, skip: 编辑器里没存的)`（`ServerSyncCoordinator.swift:508-509`），会下载、改本机文件。
8. `docs/PROTOCOL.md:992`（§9.5）「安卓……引用目录镜像没做」——`SERVER-MODE-PLAN.md` 现状摘要写「2026-12-01 补上」。
9. `Sources/Store/MirrorFingerprint.swift:212`「⚠️ 安卓 `MirrorFp.kt` 的白名单还没有它（`note_sources`）」——安卓已有（`android/…/local/store/MirrorFp.kt:259-263`）。
10. `server/AGENTS.md:11`「`swift test` 共 59 项」——实际 70 个测试函数（`grep -E '^\s+func test' server/Tests` = 70：核心 59、HTTP 11）；`docs/SERVER-MODE-PLAN.md:43` 的「以后者（59）为准」与 `docs/WEB-DOC-PLAN.md:184` 的「59 项」一起过时。
11. `Sources/Store/LibraryStore.swift:602-604` 迁移注释停在 v27 → v28，v29（默认图层行 id，`REQUIREMENTS.md §8`）没有写进来；按这个文件的写法每个版本都该有一行。
12. `Sources/Server/WireCodec.swift:3`「逐字节镜像 `Sources/Resources/wire.js`」——该文件不存在，已挪到 `spike/wire.js`（`PROTOCOL.md` 文首也这么写）；`:113` 同。
13. `Sources/Server/LANServer.swift:11`「HTTP 分发采集页」、`:45`「HTTP 路由拼采集页」、`:50`「浏览器永远 WS」、`:85`「浏览器采集页就不带」、`:188`「由 ContentView 在主线程调用」（现在是 `AppModel.swift:1665`，`ContentView` 已不存在）；`Sources/Server/Pairing.swift:44`「供平板扫码打开采集页」。
14. `docs/SERVER-MODE-PLAN.md` 现状摘要「Mac（S2 / S4）…代码：`Sources/ServerSync/`（…）」漏了 `ServerDiscovery` 和 `WorkspaceManager+ServerLive`（`STRUCTURE.md:115` 是全的）。
15. `Sources/Store/SQLite.swift:24-36` 只讲了并发读看到中间态，没讲跨线程事务与写的风险（D.2）；与 `exclusiveTransaction` 的注释（`:182-188`）合起来看才知道 `transaction` 不安全。
16. `Sources/Store/SQLite.swift:74-80`「上层一律 `try?`，于是自动退化成 no-op」被当作设计写进注释，这正是 D.11 的根子；改设计时这段要一起改。

---

## F. 可测性

**现状**：`server/Tests` 70 个 XCTest（`SyncTests` 14、`NoteFilesTests` 11、`HTTPTests` 11、`PageImagesTests` 7、`SyncWireTests` 6、`WatchTests` 6、`WebReaderTests` 5、`VariantSupersedeTests` 4、`WorkspaceAdminTests` 3、`VectorsTests` 2、`ServerStoreTests` 1），覆盖服务器推拉 / 冲突 / 级联补记 / 回收站 / 笔记文件 / 长轮询 / 网页写入 / 版本不符。App 侧客户端靠 `spike/server-client-test.swift`（158 个 `check`，起临时服务器跑真 HTTP）。

1. **可以直接搬进 `swift test` 的 spike（17 个）**——只编 `Sources/Store/*.swift`（个别加 `Sources/Sync/*.swift`）：`store-test`、`store-concurrency-test`、`id-alias-test`、`default-layer-test`、`backup-snapshot-test`、`image-store-test`、`image-mirror-test`、`ocr-store-test`、`mirror-fp-test`、`mirror-diff-test`、`mirror-apply-test`、`mirror-build-test`、`mirror-multi-test`、`mirror-autopush-test`、`mirror-align-test`、`sync-wire-test`、`sync-delete-guard-test`。
   最省事的落点：在 `server/Package.swift` 加一个测试 target（例如 `StoreTests`），`@testable import UniServerCore`——服务器模块已经通过符号链接包含了 Store + Sync，不用改任何 `internal`；好处是这些用例从此也在 CI 的 Linux 容器里跑（`server/AGENTS.md`「发布」那条 CI），顺带抓 Linux Foundation 差异。spike 的顶层 `check(...)` 写法改成 `XCTAssert` 是机械活。
   再加一两个 App 纯逻辑文件就能跑的（`trash-test` + `TrashModel`、`exercise-test` + `Exercise`、`schedule-test` + `ScheduleText`、`web-doc-test`、`agent-*-test`）属于 App 层，建议放 App 自己的单元测试 target（xcodegen 支持），不要为此把 App 文件链进服务器模块。
2. **`SQLiteDB` 的出错路径没有测试**：查询中途 `sqlite3_step` 出错时应该抛错而不是返回半截结果（G.1）。可以用一个会在第 N 行报错的自定义 SQL 函数，或关闭只读卷来测。
3. **跨线程事务没有测试**：`store-concurrency-test.swift` ② 只测了「后台事务 + 并发读」（`:69-99`），没测「后台事务 + 主线程写」「两个线程同时开事务」。应断言：两边的写都在、没有一边报「已在事务中」；改完 D.2 后这条就是回归测试。
4. **建表语句跨端一致没有自动核对**：`LibraryStore.migrate` 与安卓 `Schema.kt` 号称「逐字相同」，但没有任何测试。做完 D.9 后可以加一个脚本：从两边抽出每张表的 `CREATE TABLE` 与补列清单做文本比对；同时断言「v1 一路补列上来的库」与「新建库」的列集合相同。另加一条：打开 `schema_version` 比本版本新的库时版本号不被改小（G.2）。
5. **`ServerSyncCoordinator` 完全没有测试**（推送的去抖 / 最短间隔 / 兜底、推拉互斥、删除确认后放行、补拉等推送空下来）。它依赖 `WorkspaceManager` / AppKit，整类不好测；先把 C.1 说的「什么时候推」抽成纯值类型，测：停手 2 秒后才推、两次推之间至少 5 秒、60 秒兜底、`dbPending` 为假时只推笔记文件、推送进行中不拉。
6. **`LANServer` 的 HTTP 路由没有测试**（`route` / `requestTarget` / `splitQuery`，`LANServer.swift:277-385`）。这几个是纯函数式的，挪成 `static` 后可单测：缺参数回 400、宽度归档、`/` 回 410。
7. **`SyncClient.detach` 之后不该留任何 `srv_*` 键**——目前没人测（G.4）。
8. **`writeNotesBatch` 部分失败**：库关闭后调用要能区分出来（D.11 改完后加）。

---

## G. 正确性疑点（12 条，简述）

1. **查询中途出错被当成「没有更多行」**：`Sources/Store/SQLite.swift:133` 与 `:179` 的 `while sqlite3_step(stmt) == SQLITE_ROW` 循环结束后不检查返回码，`SQLITE_IOERR` / `SQLITE_BUSY` / 拔盘等错误会静默返回半截结果。在同步里，`SyncClient.localChanges`（`SyncClient.swift:146-172`）若读到半截的指纹表，会把读不到的行当成「本机删了」推删除；`SyncDeleteGuard` 只在超过 50 行或 20% 时才拦。→ 循环后 `rc != SQLITE_DONE` 就抛错。**把握：行为确定；实际触发频率低。**
2. **迁移会把更新的库的版本号改小**：`LibraryStore.swift:605-606` 无条件写 `schema_version = 29`；没有「库比本版本新就拒绝 / 只读」的判断；`migrate` 也不在事务里。安卓只在更低时才写（`Schema.kt:469`，注释「库更新时不回写」），服务器有专门的拒绝（`HostedWorkspace.swift:103-108`）。旧版 Mac 打开新版写过的工作区（外置盘、离线副本、安卓模式1 的库）会把版本号降下来，之后版本号不再能说明库的真实结构。**把握：高。**
3. **后台事务与主线程事务撞在同一条连接上**（D.2）：`LibraryStore.swift:1476`（经 `WorkspaceManager.swift:240-245`）对 `SyncClient.swift:244`（经 `ServerSyncCoordinator.swift:488`），打开服务器工作区时两者恰好同时发生。**把握：中。**
4. **「变回本地工作区」留下 `meta.srv_catchup`**：`SyncClient.swift:124-131`。影响小（之后再上传会把这个键带上服务器、进快照），但说明私有键没有一份清单（D.6）。**把握：高（影响低）。**
5. **`peekWorkspaceName` 不关连接**：`LibraryStore.swift:621-627` 靠 `deinit` 关，违反同文件 `:644-645` 写的「用完当场 `close()`（不靠 deinit——可移动硬盘会弹不出去）」。**把握：高（影响低）。**
6. **偷看用读写连接**：`SQLiteDB(path:)` 一打开就执行 `PRAGMA journal_mode=WAL` / `foreign_keys`（`SQLite.swift:57-58`），偷看却不需要写：`LibraryStore.swift:624,649`、`ServerSyncIO.swift:22,264`、`HostedWorkspace.swift:102`。在只读卷上会打开失败 → 被当成「不是工作区 / 不是服务器工作区」。已有 `SQLiteDB(readOnlyPath:)`（`:63-72`）可用。**把握：中。**
7. **`endpoint(for:)` 每次开两条短连接**：`ServerSyncCoordinator.swift:162-168`，在每次推送、每轮长轮询都调；与工作区的活连接同时打开同一个文件（「同一路径同一实例」红线的边缘）。→ 打开会话时算一次、存在 `Session` 里。**把握：中低。**
8. **局域网服务的查询串不做百分号解码**：`LANServer.swift:375-385` `splitQuery`；现在能用只因为值都是 UUID / 数字。**把握：高（影响低）。**
9. **局域网服务的取图接口不要令牌**：`/page.png`、`/docmeta`、`/image`、`/exercise.png`（`LANServer.swift:285-345`）——同一局域网里任何设备都能取当前在看的页面图和文档信息。注释写明是有意的，但与服务器那条「所有接口都要令牌」（`server/AGENTS.md` 规则 7，来自 `REMOTE-ACCESS-PLAN.md §2` 的教训）不一致，值得请用户再确认一次。**把握：设计选择，提请确认。**
10. **服务器回收站对文档删除多归档了习题**：`ServerTrash.swift:14-16` 把 `exercise` 列为 `document` 的连带子表，但 v28 起删文档时题目是被摘下来（`MirrorApply.swift:150-153` 的 `UPDATE exercise SET document_id=NULL`），不会被删；于是回收站里多出一份「被删的题和作答」，找回时会误导。**把握：中（只多存，不丢数据）。**
11. **时间解析失败变成「现在」**：`LibraryStore.swift:2219-2420` 各行映射里 `ISO.date(...) ?? .now`；之后这一行被改写时 `created_at` 跟着被改成当时，静默改了数据。**把握：中（影响低）。**
12. **删文档那一批里，被摘下的题的作答可能被跳过**：同一批里既有「删文档」又有「这道题的 upsert（还带着旧 `document_id`）」时，题的 upsert 被当孤儿跳过（`MirrorApply.swift:169-173`），`livingExercises` 也把它算作不活（`:127-136`），于是同批的作答被跳过——而题本身其实还在（已摘下）。在拉取路径上，跳过的行基线不动，但修订号已前进，这些作答之后不会再被拉到。**把握：低，建议写一个测试确认再动。**
