# 代码审查：应用状态 / 会话层（只读审查，2026-12-05）

范围：`Sources/App/` 下 `AppModel*.swift`、`DocSession*.swift`、`DocTabModel*.swift`、`TabsModel*.swift`、`WorkspaceManager*.swift`、
`WorkspaceRegistry.swift`、`ExerciseScratch.swift`、`AIPanelDock.swift`、`AppDelegate+Schedule.swift`、`DeepLink.swift`、`DeepLinkRouter.swift`，
以及 `Sources/UniReaderApp.swift`。范围外的文件只用来核对引用。

已在 `docs/CLEANUP-NOTES.md` 里的条目只引用编号，不重复展开：
一.1（对账写了五六遍）、二.1（侧栏靠 `objectWillChange` 整棵重建）、二.2（通知两套并存）、三（大文件表里的 `AppModel` / `DocTabModel`）、
四.1（spike 用 `sed` 截源码）、五.1（`TODO.md` 性能欠账过时）、六（性能诊断代码）。本报告在这些条目上补的是**具体清单、行号和改法**。

行号以本次读到的工作区为准（分支 `perf/round1`，提交 `6275f2c`）。

---

## 总览：这一层最值得先做的三件结构性改动

1. **标签内容做成一个枚举**（B2）：现在「这个标签在显示什么」有三份各自维护的写法——`DocTabModel` 里 7 个互斥的可选属性、
   `TabsModel.StoredTab`、`NavPlace.Target`。合成一份 `TabContent`，能一次删掉 6 处七项相或的判断和 5 个各写一遍的 `switch`。
2. **「内存快照 ↔ 库」做成一个通用的 `PersistedList<Item>`**（B1，扩展 CLEANUP 一.1）：不只是 `persist*`，`clear*` / `load*` /
   `applyRemote` 里的 6 段、`DocSession` 上的 12 个 `persisted*` 属性都能收进去；顺带修掉「写库失败也照样更新快照」（G1）。
3. **定一条变化通知的规矩**（D1，扩展 CLEANUP 二.2）：界面已经是 AppKit，`ObservableObject` + `objectWillChange` 一路转发是 SwiftUI 时期留下的；
   建议改成「按领域分的发布者 + 一次性请求直接调方法」，下面给出现状清单和具体规矩。

---

## A. 没用的代码 / 调试残留

每条都附了核对用的命令。除注明的以外，都查过 `#selector`、`@objc`、UserDefaults 字符串键、通知名、MCP 工具名这些间接引用。

### A1. `ZoomProbe` 整个枚举没人用（约 155 行）— 把握：高
- 位置：`Sources/UniReaderApp.swift:94-248`
- 证据：`grep -rn "ZoomProbe\." Sources --include=*.swift | grep -v "^Sources/UniReaderApp.swift"` → 0 条。
  `grep -rn "ZoomProbe" Sources spike docs`（不含 history/records/archive）只剩定义本身和 `Sources/App/ProgressLog.swift:6` 一句注释。
  它的 `frame` / `inkDraw` / `mark` 是给 SwiftUI 版阅读区（`contentBody` 求值，见 `UniReaderApp.swift:143`）打点用的，阅读区改 AppKit 后没人调。
- 建议：整段删；`ProgressLog.swift:6` 的注释同步改。

### A2. 通知名 `.openWorkspaceRequested` 没人发也没人收 — 把握：高
- 位置：`Sources/UniReaderApp.swift:805`
- 证据：`grep -rn "openWorkspaceRequested" Sources spike` → 只有定义。
- 建议：删。

### A3. 通知 `.appDidFinishLaunching` 只发不收 — 把握：高
- 位置：定义 `Sources/UniReaderApp.swift:813`，发送 `:402`
- 证据：`grep -rn "appDidFinishLaunching" Sources` → 只有这两行，没有任何 `publisher(for:)` / `addObserver`。
- 建议：删定义和那一行 `post`。

### A4. 通知 `.readerFind` 只收不发 — 把握：高
- 位置：定义 `Sources/UniReaderApp.swift:815`，唯一订阅 `Sources/Window/AI/ConsultPanelNSView.swift:50`
- 证据：`grep -rn "readerFind" Sources` → 没有 `post`。定义处注释自己写着「网页 AI 停用期间没有人发」。
- 建议：随网页 AI 的去留一起处理（见 A12）。

### A5. `WorkspaceRegistry.window(for:)` 没有调用方 — 把握：高
- 位置：`Sources/App/WorkspaceRegistry.swift:272`
- 证据：`grep -rn "window(for" Sources --include=*.swift` → 只有定义和 `TabsModel.swift:343` 一句注释。
- 建议：删；`windowsBySession` 的其余用途见 D10。

### A6. `WorkspaceRegistry.rootWindows` 只喂一行日志；一段孤立的文档注释 — 把握：高
- 位置：`Sources/App/WorkspaceRegistry.swift:396`（`noteRootWindow`）、`:403-408`（`closeRootWindow` 里只用来算日志里的「登记过」）、
  `:410`（`rootWindows`）；孤立注释 `:383-394` 描述的是已删掉的 `RootView.isStrayWindow`，下面没有对应的函数。
- 证据：`grep -rn "rootWindows" Sources` → 只在这几行；`grep -rn "isStrayWindow" Sources` → 只在注释里。
- 建议：`rootWindows` 与 `noteRootWindow` 删；孤立注释删；`bindRootWindow/closeRootWindow` 的去留见 D10。

### A7. 阅读区「快照种子」整套已经不会生效 — 把握：高（`docs/TODO.md:69` 已记，这里补全要删的点）
- 位置：`DocSession.ReaderSnapshot` + `readerSnapshot`（`Sources/App/DocSession.swift:209-227`）、`readerSeedPending`（`:228-234`）；
  清理处 `Sources/App/DocTabModel.swift:642-643`、`:833-834`；读取处 `Sources/Reader/ReaderView.swift:432-435`。
- 证据：`grep -rn "readerSnapshot\s*=" Sources` → 只有两处赋 `nil`；`grep -rn "readerSeedPending\s*=\s*true" Sources` → 0 条。
- 建议：一起删。删完后 `ReaderView.swift:433` 恒走 `restoreZoom`，再看 `restoreZoom` / `restoreHFrac`（`DocSession.swift:188-194`）
  与 `readZoom` / `readHFrac` 是否还需要两份（把握：低，要看阅读区重建时用哪份）。

### A8. `TabsModel.noteWorkspacePath` / `DocTabModel.noteWorkspacePath` 没有调用方 — 把握：高
- 位置：`Sources/App/TabsModel.swift:341`、`Sources/App/DocTabModel.swift:450-453`
- 证据：`grep -rn "noteWorkspacePath" Sources --include=*.swift` → 只有这两个定义（改名时登记跟新路径的事由 `WorkspaceRegistry.replaceRecent` 直接改 `windowPaths` 做了，`WorkspaceRegistry.swift:563-580`）。
- 建议：删两处。

### A9. `NSLog("环形盘呼出…")` 调试残留 — 把握：中
- 位置：`Sources/App/AppModel.swift:1009`
- 问题：项目已有按文件开关的 `PadLog`，这条每次长按都无条件写系统日志（注释里说是为一次安卓排查加的）。
- 建议：改成 `PadLog.log` 或删除。

### A10. 「打开集」整套只剩一个升级兜底在用 — 把握：中（要用户决定还要不要这条兜底）
- 位置：`WorkspaceManager.windowDocs / openDocs / restoreDocIds`（`Sources/App/WorkspaceManager.swift:60-62`）、
  `setWindowDoc / closeWindow / syncOpenDocs / forgetOpen / persistOpenDocs`（`:293-338`）、读 `:215-216`；
  调用方 `Sources/App/DocTabModel.swift:383`（`closeWindow`）、`:482`、`:616`（`setWindowDoc`）。
- 证据：`grep -rn "restoreDocIds" Sources` → 唯一消费者是 `Sources/App/TabsModel.swift:526`，只在「这台机器上没有 v2 标签记录」时才走。
  `meta.open_documents` 是本机私有键、不同步（`Sources/Store/MirrorFingerprint.swift:206`）。`WorkspaceManager.swift:306-309` 注释说它给
  「平板书库的 open 标记用」，实际 `AppModel.broadcastLibrary` 是按 `sessions` 现算的（`Sources/App/AppModel.swift:1562`）——注释不对。
  每换一次文档还要排一次 WAL 写（`persistOpenDocs` → `setOpenDocuments`）。
- 建议：问用户是否还要支持「从 v2 标签记录之前的版本直接升级」。不要的话整套删掉，`TabsModel.restoreTabs` 的第三条分支一起删。

### A11. 旧格式兼容分支 — 把握：低（取决于最低支持的升级起点）
- `TabsModel.restoreTabs` 的 v1 分支 `Sources/App/TabsModel.swift:518-523`、存档里专为降级留的 `"docs"` 字段 `:493`、旧前缀
  `StoredTab.separateExercisePrefix = "exs:"` `:395` 和 `:410-412`；
- `WorkspaceRegistry` 的老最近列表迁移 `recentsKey`（`Sources/App/WorkspaceRegistry.swift:67`、`loadRecents :428-436`、`migrateRecents :448-474`）。
- 建议：定一个最低升级版本，过了就删。

### A12. 网页 AI（咨询 AI）停用后留着的整条链路 — 把握：低（`STRUCTURE.md` 写明「代码留着」，属于产品决定）
- 开关：`Sources/AI/AIPanelModel.swift:262` `static let available = false`（2026-09-19 起）。
- 本范围内跟着失效的：`Sources/App/AIPanelDock.swift` 整个文件；`DocSession.windowID` 的存在理由（`DocSession.swift:128-138`，说的是 SwiftUI 的
  `AIInlineLayer` 崩溃）；`DocTabModel` 订阅 `AIPanelModel.shared.$threadUpsert / $noteRequest`（`DocTabModel.swift:353-358`）和认领函数
  `applyAIThreadUpsert / applyAINoteRequest`（`:1283-1306`）；A4 的 `.readerFind`。
- 建议：请用户明确「删」还是「留」。留的话至少把这些位置在 `STRUCTURE.md` 里列成「停用中」，免得被当成在用的代码去维护。

### A13. 空目录 `Sources/Models/`、`Sources/Views/` — 把握：高（范围外，顺带）
- `docs/agents/STRUCTURE.md:122` 自己写着「目前是空目录」。`ls Sources/Models Sources/Views` → 空。删掉，文档那句也删。

---

## B. 重复代码

### B1. 标注类数据的「清空 / 装载 / 对账 / 收远端」四件事每类各写一遍 — 把握：高（扩展 CLEANUP 一.1）
- 清空：`clearInkLayers / clearTextNotes / clearAIThreads / clearHighlights / clearImageNotes / clearBookmarks / clearScratch`
  `Sources/App/DocTabModel.swift:1166, 1227, 1259, 1311, 1339, 1368, 1404`
- 装载（「快照先于数组赋值」这条纪律每处注释里各讲一遍）：`loadInkLayers / loadTextNotes / loadAIThreads / loadHighlights / loadImageNotes / loadBookmarks / loadScratch`
  `:1177, 1235, 1264, 1316, 1344, 1374, 1415`
- 对账：`persistInkLayers / persistTextNotes / persistAIThreads / persistHighlights / persistImageNotes / persistBookmarks / persistScratchPads`
  `:1211, 1243, 1270, 1323, 1352, 1386, 1447`；画板两个 `Sources/App/DocTabModel+Board.swift:196-222`
- 收远端：`applyRemote` 里 6 段一模一样的「库里变了且本机干净才换」`Sources/App/DocTabModel.swift:1527-1569`，外加自带的 `dictionary(_:)`
  `:1583-1585`（与 `SnapshotDiff.snapshot` 是同一件事，但遇到重复 id 的处理不同——一个当场崩、一个后者覆盖）。
- 存储：`DocSession` 上 12 个 `persisted*` 属性（`Sources/App/DocSession.swift:268, 344, 383, 394, 408, 410, 413, 462, 480, 485, 491, 498`）。
- 应在哪一处：`Sources/App/PersistedList.swift`（纯 Foundation，可直接编进 spike），形如
  `struct PersistedList<Item: Identifiable & Equatable> { var items; var snapshot; mutating load(_:); clear(); diff() -> SnapshotDiff; commit(diff, succeeded:); reloadIfClean(_:) -> Bool }`，
  每类只留一个「怎么写库」的小协议实现（单条 upsert/delete 或一个事务批量）。`load` 内部保证先换快照再换数组，纪律变成结构，不再靠注释。

### B2. 「标签里显示的是什么」有三份写法 — 把握：高
- `DocTabModel` 的 7 个互斥可选属性：`docID / noteRef / boardID / exerciseScope / showsSchedule / webDocID / imageRef`
  `Sources/App/DocTabModel.swift:36, 43, 59, 62, 74, 77, 80`，以及按它们写的 `tabTitle`（`:111-123`）、`isEmptyTab`（`:126-128`）、`rowID`（`:131-139`）。
- 七项相或的判断 6 处：`Sources/App/DocTabModel.swift:459, 513, 528, 540, 551`、`Sources/App/DocTabModel+Board.swift:13`；
  另有两处只判一部分：`DocTabModel+Board.swift:22`、`DocTabModel.swift:584`、`TabsModel.swift:358-359`。
- 第二份：`TabsModel.StoredTab`（`Sources/App/TabsModel.swift:383-437`）+ 从 7 个属性拼回它的 `storedTab(_:)`（`:440-450`）+ `isRestorable`（`:462-472`）
  + `restoreTabs` 里的 `apply` switch（`:541-549`）。
- 第三份：`NavPlace.Target`（`Sources/App/TabsModel+Navigation.swift:5-13`）+ `place(of:)`（`:34-47`）+ `dropUnreachablePlaces`（`:90-104`，
  其中「图片文件在不在」与 `TabsModel.swift:470` 逐字重复）+ `visit` 的 switch（`:115-124`）。
- 选中键也算了两遍：`DocTabModel.rowID` 与 `StoredTab.key` 规则几乎相同（PDF 一个带 `pdf:` 前缀、一个不带）。
- 应在哪一处：`enum TabContent { case pdf(String), markdown(NoteRef), board(UUID), exercises(ExerciseScope), schedule, web(String), image(NoteRef) }`，
  `DocTabModel` 只存一个 `content: TabContent?`，`key` / `init?(key:)` / `isReachable(in:)` / `title(in:)` 都挂在枚举上；
  `StoredTab` 和 `NavPlace.Target` 直接用它。「互斥」从此由类型保证。

### B3. 「平板跟随的会话变了，把各种镜像重发一遍」的清单写了 7 遍 — 把握：高
- `Sources/App/AppModel.swift:247-258`（服务启动）、`:266`（追加队列作废）、`:270-287`（新客户端）、`:1477-1483`（`unregister`）、
  `:1494-1499`（`setActive`）、`:1510-1516`（`selectPadDoc`）、`:1543-1551`（`sessionDocumentChanged`）。每份漏几项的情况各不相同。
- 应在哪一处：`AppModel` 上一个 `resyncPad(_ scope: PadResync)`（`scope` 是 `.all / .followedSession / .document` 这类），各处只调它。

### B4. 线上点集解码写了两份，逐字相同 — 把握：高
- `points(_:)` `Sources/App/AppModel.swift:1387-1394` 与 `scratchPoints(_:)` `Sources/App/AppModel+Scratch.swift:164-171`。
- 合成一个（放在线格式解码那边或 `InkPoint` 上）。

### B5. 平板框选选区的解析写了两份 — 把握：高
- `lassoHits` `Sources/App/AppModel.swift:771-783` 与 `scratchLassoHits` `Sources/App/AppModel+Scratch.swift:90-104`（多边形尾部 / `x0..y1` 矩形）。
- 应在哪一处：`struct PadSelection { init(_ obj: [String: Any]); func contains(_ p: SIMD2<Double>) -> Bool }`，两边只留各自「哪些算候选」。

### B6. 橡皮擦算法写了两份 — 把握：高
- 页内 `eraseNear` `Sources/App/AppModel.swift:1403-1446`；草稿纸 `eraseScratchNear` `Sources/App/AppModel+Scratch.swift:243-289`。
  两种模式、判「擦到没有」、只在变了才写回，逻辑一样；差别只是候选过滤、半径单位和 z 槽位。草稿纸那份有外框预筛（PITFALLS 记过的那次修法），页内那份没有。
- 应在哪一处：`InkEdit.erase(strokes:erasePts:radius:mode:include:) -> [InkStroke]?`（纯函数，`spike/ink-edit-test.swift` 能直接测），两边各传自己的参数。

### B7. 笔迹转线上字典写了两份 — 把握：高
- `strokeDicts` `Sources/App/AppModel.swift:1313-1319` 与 `scratchDicts` `Sources/App/AppModel+Scratch.swift:427-432`，只差一个 `page` 字段。

### B8. 尺子笔落点 / 撤销参数解析各写两份 — 把握：中
- `inkLineTo` `Sources/App/AppModel.swift:1218-1224` 与 `scratchInkLineTo` `Sources/App/AppModel+Scratch.swift:189-194`（共用了 `linePressure`，其余照抄）；
- `redo` 字段解析 `Sources/App/AppModel.swift:826` 与 `Sources/App/AppModel+Scratch.swift:78`。

### B9. 页面尺寸 / 纵横比在 `AppModel` 里算了 5 遍，其中 3 遍漏了旋转 — 把握：重复为高，旋转问题为中
- 用 `PageBitmap.displaySize`（含旋转）：`pageAspect(of:page:)` `Sources/App/AppModel.swift:885-889`、`refDocMeta` `:468`。
- 手写 `bounds(for: effectiveBox)`（不含旋转）：`currentPageAspect` `:1103-1107`、`push()` `:1664`、`pushLayout` `:1716-1717`。
- 应在哪一处：`DocSession.pageSize(_ i: Int) -> CGSize`（内部就是 `PageBitmap.displaySize(page, align: pageAlign(i))`），全部改用它。
  旋转的影响见 G6。

### B10. 「工作区副本优先、取第一个还在的文件」写了 4 遍 — 把握：高
- `Sources/App/WorkspaceManager.swift:534`（`fileInfo`）、`:578`（`openTarget`）、`:609`（`refDocIndex`）、`:825`（`currentFilePath`）；范围外还有 `Sources/Store/MirrorBuilder.swift:244`。
- 应在哪一处：`WorkspaceManager`（或 `LibraryStore`）一个 `bestLocation(documentId:requireExisting:)`。

### B11. 工作区 meta 的 JSON 读写有现成的帮手却没用 — 把握：高
- 帮手 `metaJSON / setMetaJSON` 是 `private`，在 `Sources/App/WorkspaceManager+Order.swift:14-22`；
- 手写的：`noteTypes / saveNoteTypes` `Sources/App/WorkspaceManager.swift:912-924`、`referencedNoteSources / saveReferencedSources`
  `Sources/App/WorkspaceManager+Markdown.swift:24-27, 102-107`。键名也是两种写法（字面量 `"note_types"` / 常量 `Self.exerciseOrderKey`）。
- 应在哪一处：`LibraryStore.metaJSON(_:as:) / setMetaJSON(_:_:)`，键名统一成常量。

### B12. 回收站归档函数 10 个，骨架完全一样 — 把握：高
- `Sources/App/WorkspaceManager+Trash.swift:21-282`（`archiveDocument / InkLayer / WebDoc / Board / Notes / Exercises / ExerciseAttempts / AgentContexts / AgentMemories / Schedule`）：
  都是「建目录 → 调 store 归档 → 核对条数 → 写 manifest → 打日志；失败删目录、打日志、返回 nil」。
- 应在哪一处：一个 `archive(kind:title:documentTitle:expect:label:_ body: (URL) throws -> Counts) -> URL?`，10 个函数各剩两三行。

### B13. 「等价于 SwiftUI onChange 的订阅」帮手抄了一份 — 把握：高
- `DocTabModel.on` `Sources/App/DocTabModel.swift:197-210` 与 `ExerciseScratchHost.on` `Sources/App/ExerciseScratch.swift:99-107`（注释自己写「同 `DocTabModel.on`」）。
- 应在哪一处：`Publisher` 扩展 `onChange(store:_:)`。

### B14. 画板会话的装配 / 清理写了两份 — 把握：高
- 装配：`DocTabModel+Board.loadBoard` `Sources/App/DocTabModel+Board.swift:38-79` 与 `ExerciseScratchHost.init` `Sources/App/ExerciseScratch.swift:58-91`
  （快照先于数组、`scratchPads = [b.asPad]`、`openPadID = b.id` 那一串）。
- 清理：`leaveBoard` `:128-145` 与 `closeBoardIfGone` `:148-164` 中间 9 行一样；`persistBoardRow(); persistBoardPages(); persistBoardStrokes(); persistBoardImages()` 在 `:122`、`:131` 各一遍。
- 应在哪一处：`DocSession.installBoard(_:strokes:images:)` / `clearBoard()` / `flushBoard(_ ws:)`。

### B15. 删草稿纸在 Inspector 里另写了一份，注释还说「同一条路径」 — 把握：高
- 正本 `AppModel.removeScratchPad` `Sources/App/AppModel+Scratch.swift:378-384`；照抄 `Sources/Window/Inspector/InspectorViewController.swift:1512-1517`。
- `Sources/App/AppModel+Scratch.swift:341` 的注释「与 Inspector 里的删除是同一条路径」不成立。Inspector 那份还用了 PITFALLS 里专门警告过的就地 `removeAll`。
- 改法：Inspector 调 `app.removeScratchPad`。

### B16. 平板加书签重写了一遍 `addBookmark` — 把握：高
- `Sources/App/AppModel.swift:1611-1620` vs `DocSession.addBookmark` `Sources/App/BookmarkModel.swift:93-101`。
  后者注释说「必填这条判据只在这里守一次」，前者又守了一次（`Bookmark.validTitle`）。原因只是平板要自带 id。
- 改法：`addBookmark(id: UUID = UUID(), page:frac:title:)`，平板那边调它。

### B17. 画板「视口 ↔ 同步位置（页 + 页内比例）」换算写了 5 处 — 把握：高
- `Sources/App/AppModel+Board.swift:46-48`（`boardSyncAnchor`）、`:81-82`（`scheduleDetachedBoardSave`）；
  范围外 `Sources/Reader/Scratch/ScratchPadNSView.swift:467, 541, 563`。
- 应在哪一处：`BoardLayout` 上一对互逆函数 `anchor(viewportY:zoom:anchorLine:)` / `viewportY(anchor:zoom:anchorLine:)`，并配往返测试（F8）。

### B18. 「按 sha 找图片文件」两种做法 — 把握：中
- `AppModel+Board.broadcastBoardImages` 逐个扩展名去探文件 `Sources/App/AppModel+Board.swift:112-118`；
  `WorkspaceManager.imageInfo(sha256:)` 查表拿扩展名 `Sources/App/WorkspaceManager.swift:1037-1049`。统一用后者。

### B19. 「让某样东西在某个工作区里显示出来」有 4 个变体 — 把握：中高
- `AppDelegate.showDocument` `Sources/UniReaderApp.swift:526-540`、`showInWorkspace` `:556-566`（被 `showMarkdown / showBoard / showWebDoc` 用）、
  `showSchedule` `Sources/App/AppDelegate+Schedule.swift:7-18`、`showExercises` `Sources/App/AppModel+Exercise.swift:342-364`。
  都是「已有标签就切过去 → 否则眼下那扇窗或新开一扇 → 开 → 找真正装着它的那扇 → 视情况激活」。
  另外 `showExerciseSource / showExercises` 这两个 `AppDelegate` 扩展放在了 `AppModel+Exercise.swift`（`:318-364`），位置不对。
- 改法：只留 `showInWorkspace(ws, content: TabContent, activate:)` 一个，其余变成一行包装；`AppDelegate` 的扩展挪到 `AppDelegate+Show.swift`。
  `showDocument` 里「跨工作区先找」的特殊规则（`tabShowing`，`:596-601`）要么保留成参数，要么去掉，别让一个变体悄悄不同。

### B20. 链接失败的处理与链接定位各写了几遍 — 把握：中
- 「没有窗口就先开一扇再弹框」：`AppDelegate.deliverDeepLink` `Sources/UniReaderApp.swift:310-315` 与 `DeepLinkRouter.open(_ link:)` `Sources/App/DeepLinkRouter.swift:40-48`。
- 「跳过去 + 展开气泡 + 窗口到前面」：`DeepLinkRouter.route` `:93-101` 与 `open(_ target: LinkTarget, in:)` 三个分支 `:179-212`（后者还为复用 `target(for:)` 现拼一个假的 `DeepLink`）。
- 改法：`DeepLinkRouter` 里一个 `reveal(_ target: Target, in tab:)`；`LinkTarget` 直接转成 `Target`。

### B21. 一扇窗口有 4 个身份 — 把握：中
- `ReaderWindowController.windowId`（范围外 `Sources/Window/ReaderWindowController.swift:44`）、`TabsModel.windowID`（`Sources/App/TabsModel.swift:17`）、
  `DocSession.windowID`（`Sources/App/DocSession.swift:138`，由 `DocTabModel.swift:162` 抄成和 `TabsModel.windowID` 一样的值）、`DocSession.id` = `DocTabModel.id`。
  「一个标签 = 一扇窗口」之后它们一一对应。`WorkspaceRegistry` 里又按其中两个各记了一张表（D10）。
- 改法：留一个（建议 `DocTabModel.id`），其余删。

### B22. `NSAlert` 样板 — 把握：低
- `Sources/UniReaderApp.swift:466-471`、`:605-611`、`Sources/App/DeepLinkRouter.swift:247-261`。抽一个 `presentError(title:error:)`。

### B23. 通知名前缀三种写法 — 把握：低
- `"UniReader.xxx"`（`WorkspaceManager+*.swift`）、`"com.xvan.UniReader.xxx"`（`UniReaderApp.swift:802-815`）、`"UniReaderTrashAnnotationsRestored"`（`Sources/App/TrashModel.swift:21`）。
  若按 D1 改成按领域的发布者，大部分会消失；剩下的统一一个前缀。

---

## C. 过长的文件和函数

### 超过 800 行的文件
| 文件 | 行数 | 按职责拆 |
|---|---|---|
| `Sources/App/AppModel.swift` | 1752 | ① `PadRenderService`（`:351-540`：平板 / 参考窗各一份 `PDFDocument`、页图缓存、`renderPage`、`refDocMeta`、图片提供者；跑在服务队列上，单独一个加锁的类，`AppModel` 持有它）；② `AppModel+PadInput.swift`（`handleInk` `:544-702` 改成按 `type` 查表的分派 + 框选 / 剪贴板 / 文字笔记 / 书签上行 `:704-921, 1605-1630`）；③ `PadHoldDetector`（长按 / 环形盘判定 `:923-1110`，做成纯状态机，时钟和定时器从外面给，见 F4）；④ `DeviceToolSettings`（笔 / 橡皮 / 锁定 / 相对粗细与它们的广播 `:96-190, 1112-1197`）；⑤ `AppModel+Ink.swift`（落墨 API 与擦除 `:1199-1286, 1394-1447`）；⑥ `AppModel+PadMirror.swift`（全部 `broadcast*` / `push*` `:1288-1385, 1556-1752`）；⑦ `AppModel+Sessions.swift`（`register…sessionDocumentChanged` `:1449-1555`） |
| `Sources/App/DocTabModel.swift` | 1613 | ① `TabContent`（B2）；② `+Load.swift`（`select / load / realize / stage / buildTOC / verifyContentHash / relocate / 文件变了` `:457-848`）；③ `+ScanAlign.swift`（`:866-948`）；④ `+Progress.swift`（`:950-1022`）；⑤ `+InkPaging.swift`（`ensureInkWindow / applyInkBatch / evictInk / ensureInkPageLoaded / persistInk` `:1021-1160`）；⑥ 七类标注改用 `PersistedList`（`:1162-1470` 预计从约 300 行降到 60 行左右）；⑦ `+Remote.swift`（现有扩展 `:1473-1613` 单独成文件，配合 F15 抽出分类函数） |
| `Sources/App/WorkspaceManager.swift` | 1119 | ① `+Package.swift`（`.unrd` 迁移 / 改名 `:116-200, 341-407`）；② `+Bookkeeping.swift`（后台小写 + 进度 `:265-340, 665-710`）；③ `+Documents.swift`（导入 / 删除 / 分组 / 排序 `:446-516`）；④ `+Locations.swift`（`resolvedPath … rekeyLocation` `:517-848`，配 B10 的 `bestLocation`）；⑤ `+ScanAlign.swift`（`:621-663`）；⑥ `+Annotations.swift`（`:849-1110` 的薄包装；或者让 `PersistedList` 直接用 store 的类型化接口，这一大段薄包装可以大部分删掉）；⑦ `+Images.swift`（`:987-1091`） |
| `Sources/App/DocSession.swift` | 1030 | ① 值类型 `Quiet / ScrollAnchor / HoverPoint / RadialState / RadialItem / RadialLayout / PressRing / TextMatch / RefDocInfo`（`:1-122`）挪到 `SessionTypes.swift`、`RadialLayout.swift`，spike 就不必 `sed` 截源码（F10）；② 全文搜索 `:607-712` 成 `DocSession+Search.swift`；③ OCR `:714-989` 成单独的 `OCRSession` 对象（它有自己的队列 / 在途数 / 缓存读 / 水印指纹，一整套状态机）；④ `visibleStrokesByPage` 抽成纯函数（F9）；⑤ `persisted*` 进 `PersistedList` |
| `Sources/App/WorkspaceManager+Markdown.swift` | 859 | 源管理 `:16-107` / 扫描与对账 `:109-230` / 盯外部改动 `:231-305` / 正文读写 `:331-370` / 增删改与挪动 `:371-698` / 导入与转导入 `:699-834` 各一份 |
| `Sources/UniReaderApp.swift` | 816 | 文件名里的 `UniReaderApp` 类型早已不存在。拆成：`DiagnosticLogs.swift`（`wsLog / wsTime / PadLog` `:1-92`）；删掉 `ZoomProbe`（A1）；`AppDelegate.swift`（启动 / 退出 / 重新打开 / Dock 菜单）；`AppDelegate+Windows.swift`（开窗 / show 系列 / spawn / route / forget `:459-635`）；`AppDelegate+Volumes.swift`（`:639-701`）；通知名各回各的拥有者 |

### 超过 80 行的函数
| 位置 | 行数 | 怎么拆 |
|---|---|---|
| `AppModel.init` `Sources/App/AppModel.swift:237-349` | 113 | 订阅分成 `bindServer()` / `bindNotes()` / `bindProviders()`；两段重发清单换成 B3 的 `resyncPad` |
| `AppModel.handleInk` `Sources/App/AppModel.swift:544-702` | 159 | 设备级消息（`padGeom / penset / eraser / lock / relInk`）一个分派表、会话级消息一个分派表 `[String: (AppModel, [String: Any], DocSession) -> Void]`；`ink / erase / probe` 交给 `PadHoldDetector` + 落墨 API |
| `DocTabModel.bind` `Sources/App/DocTabModel.swift:212-359` | 148 | 七类标注的「对账 + 广播」改成 `PersistedList` 自己绑定（一行一类）；三条通知订阅成 `bindWorkspaceEvents()`；平板 / AI 认领按 D2 删掉 |
| `DocTabModel.load` `Sources/App/DocTabModel.swift:629-728` | 100 | 两段「全部清空」（`:647-651`、`:656-671`）合成 `resetContent()`（见 G3）；装载各段成 `loadAnnotations(id)`；进度恢复成 `restoreProgress(id, pdf)` |
| `DocTabModel.applyRemote` `Sources/App/DocTabModel.swift:1482-1581` | 100 | 前半「这些行属于哪几类」抽成纯函数（F15）；后半 6 段换成 `PersistedList.reloadIfClean` |

接近上限、值得一起看的：`TabsModel.restoreTabs` `Sources/App/TabsModel.swift:505-577`（约 72 行，见 F18）、
`AppModel+Exercise.pushExerciseDeck` `Sources/App/AppModel+Exercise.swift:143-206`（约 64 行，见 F16）。

---

## D. 补丁式写法

### D1. 变化通知的现状清单与建议的一条规矩 — 把握：高（扩展 CLEANUP 二.2）

**现状（本范围内）**
1. `ObservableObject` + `@Published`：`DocSession` 43 个（`Sources/App/DocSession.swift`）、`AppModel` 16 个、`DocTabModel` 13 个、`WorkspaceManager` 11 个、`WorkspaceRegistry` 2 个。
2. 一路转发：会话 → 标签 `Sources/App/DocTabModel.swift:218-220` → 窗口 `Sources/App/TabsModel.swift:59-61`。订阅方在多层同时订：
   `Sources/Reader/Pane/ReaderPaneController.swift:112`（`tabs`）、`:209`（会话）、`:213`（标签）——会话的每次变化这里收到三遍。
   同文件 `:200-205` 的 `bindSession`「会话换了就重接」也是多标签时期的写法：现在 `tab` 与 `session` 都是 `let`，永远不会换。
3. 为躲开这条转发而加的四种绕法：`@Quiet`（`DocSession.swift:12-23`，用在 `:331, 396, 505, 508, 511`）；故意不发布并写长注释的普通属性
   （`readHFrac :192`、`canvasMarginLive :265`、`currentSelection :570`、`scrollAnchor :525`）；`foreignAnchor`（`:530`，只发「别处来的」锚点）；
   回调 `onAnchorChanged :534`、`onWillJump :601`、`inkEnsureLoaded :285`；独立的 `PassthroughSubject`（`inkWindowRequests :282`、`boardScrollFromPad :419`）。
4. `NotificationCenter`：`WorkspaceManager` 一侧 12 个名字（`exercisesDidChange / exerciseDoneDidChange / exerciseAttemptDidRecord / scheduleDidChange / customTOCDidChange / reviewMarksDidChange / agentContextsDidChange / agentMemoriesDidChange / agentTurnsDidChange / webKVDidChangeRemotely / markdownNotesChangedOnDisk / markdownNoteSavedInApp`），
   其中 `exerciseRevision` 既是 `@Published` 又在 `didSet` 里发通知（`Sources/App/WorkspaceManager.swift:47-49`，一次变化两条路各广播一遍），
   `exerciseDone` 刻意只发通知（`:44-46`），`setExerciseOrder` 手动 `objectWillChange.send()` 再发通知（`Sources/App/WorkspaceManager+Order.swift:74-76`）。
5. 「放进一个 `@Published` 可选值，等对的那个人来取」的一次性请求：见 D2、D11。

**建议的规矩（一条，全工程统一）**
- 模型类一律 `@MainActor final class`，不再 `ObservableObject`（只有设置页的 SwiftUI 表单需要的那几个保留）。
- **界面要画的状态**：按领域分发布者，订阅方只订自己画的那几段。会话上可以是一个 `changes: PassthroughSubject<SessionChange, Never>`
  （`SessionChange` 是 `.document / .ink / .annotations / .toc / .search / .ocr / .scratch / .board` 这样的集合），或者干脆所有属性都用 `@Quiet` 的做法、按 `$名字` 订。
  不再有任何「把整个对象的变化往上转发」。
- **一次性的命令 / 请求**：直接调拥有者的方法（谁拿得到目标就调谁），不经发布者中转。
- **工作区级的领域变化**：`WorkspaceManager` 上类型化的发布者（`documentsChanged`、`exercisesChanged(revision)`、`exerciseDoneChanged`…），
  订阅方拿得到工作区对象，不必再用 `object: self` 去过滤全局通知。`NotificationCenter` 只留给系统级事件（卷挂载 / 卸载）。
- 做完后 PITFALLS「高频状态别挂 `@Published`」那一条（`docs/agents/PITFALLS.md:406-408`）和 CLEANUP 二.1 的侧栏补丁可以一起收掉。

### D2. 「广播再认领」的平板 / AI 请求 — 把握：高
- 位置：`AppModel.PadOpenDocRequest / PadCanvasRequest / PadBoardRequest`（`Sources/App/AppModel.swift:35-59`，写入 `:641`、`:1533`、`Sources/App/AppModel+Board.swift:133, 146`），
  认领方 `Sources/Window/ReaderWindowController.swift:578-596`、`Sources/App/DocTabModel.swift:347-351`；
  AI 面板的 `threadUpsert / noteRequest` 认领 `Sources/App/DocTabModel.swift:353-358, 1290-1306`。
- 问题：每扇窗口 / 每个标签都收到，各自比 `sessionID` 再认领、再清空；`DocTabModel.on` 注释里专门讲了「在 willSet 里反手改另一个 `@Published`」的重入问题就是这么来的。
  用户记忆里也写过「别靠广播认领」。
- 更好的做法：`AppModel` 直接找到目标再调用——`AppDelegate.shared?.controller(forSession:)`（`WorkspaceWindows` 已经能按标签找窗口，`Sources/Window/WorkspaceWindows.swift:79`）
  然后 `c.tabs.open(docID)` / `tab.setCanvasMode(on)` / `tabs.openBoard(id)`。D16 做完后 `AppModel` 是 `@MainActor`，就不再有「够不着」的理由。

### D3. 「来自平板时别回发」的三个重入标记 — 把握：高
- 位置：`applyingRemoteEraser / applyingRemoteLock / applyingRemoteRelInk`（`Sources/App/AppModel.swift:138, 152, 166`），用在 `:551-570`、`:1154-1172`。
- 问题：广播挂在属性的 `didSet` 上，于是平板写进来时只能临时关掉它。
- 更好的做法：`didSet` 只负责存盘、不广播；本机界面改值走 `setEraser(...)` 这样的方法（存 + 广播），平板上行直接赋值。
  或者把这几项合成一个 `DeviceToolSettings` 值，更新时带上来源（本机 / 平板）。

### D4. 删笔时「先错发一遍再纠正一遍」 — 把握：高
- 位置：`removePen` `Sources/App/AppModel.swift:1184-1195`（注释写明 `pens` 的 `didSet` 先带着旧下标广播一次，改完下标再广播一次纠正）。
- 更好的做法：笔列表和当前下标是一份状态（`struct PenState { pens; active }`），一次改完、一次广播。与 D3 一起做。

### D5. 平板镜像有两条路同时在发 — 把握：中高
- 修改处直接发：`broadcastStrokes(); broadcastNotes()` 在 `Sources/App/AppModel.swift:810, 818, 855, 880, 1276`；草稿纸 `broadcastScratchStrokes()` 在 `Sources/App/AppModel+Scratch.swift:130, 145, 151, 160`。
- 订阅里又发：`textNotes` 一变就 `broadcastNotes()`（`Sources/App/DocTabModel.swift:302-305`），`scratchStrokes` 一变就 `scratchStrokesChanged`（`:329-332`）。
  为了不重复发，`scratchStrokesChanged` 里加了「和平板手上那份一模一样就当是迟到的订阅、不发」的判断（`Sources/App/AppModel+Scratch.swift:467-472`）。
  而页内笔迹恰好相反：订阅只落库不广播（`DocTabModel.swift:273-275`），全靠修改处自己发——两种笔迹两套规矩。
- 更好的做法：镜像只由变化订阅驱动（对比平板手上那份 → 能追加就追加，否则全量），修改处一律不直接发；「零命中也要回一份让平板结束预览」这种需要，显式调一个 `resendMirror()`。

### D6. 草稿纸平板擦除的一组临时标记 — 把握：中
- 位置：`scratchPadErasing / scratchFullDeferred / scratchEraseIdle / scratchErasePending / scratchFullSentAt / scratchFullPending`（`Sources/App/AppModel.swift:80-87`），
  逻辑在 `Sources/App/AppModel+Scratch.swift:225-240`（主线程这一轮攒齐再擦）、`:484-500`（0.2 秒节流）、`:503-508`（0.5 秒没新点当抬笔）、`:512-522`。
- 问题：行为本身是需要的（PITFALLS 记过的卡死修法），但它是 6 个散在 `AppModel` 上的变量加三处定时器。
- 更好的做法：一个小的通用 `Throttle` / `Coalescer`（节流与「同一轮合并」），加一个「平板擦除手势」对象封装开始 / 结束 / 超时，`AppModel` 只持有它。

### D7. 「这一轮刚到」用 `main.async` 清标记；回放历史用重入标记 — 把握：中
- 位置：`noteArrival` `Sources/App/TabsModel+Navigation.swift:55-58`（置 `arrivingThisTurn`，下一拍清掉）、`pdfWillJump` `:62-65` 读它；
  `isNavigatingHistory` `:108-109`。
- 问题：靠「同一轮 runloop」判断「切标签之后紧跟的跳页算同一步」。
- 更好的做法：把意图显式传下去——打开时带一个 `then: JumpMark?`（打开并跳到某处，作为一步记历史），或者 `navHistory.transaction { 切标签; 跳页 }`；
  回放时调用不记历史的那条路（`revisit` 已经存在），不必靠全局标记。

### D8. 全部窗口关掉后等 0.6 秒再出启动页 — 把握：中低
- 位置：`AppDelegate.forget` `Sources/UniReaderApp.swift:627-633`（「弹盘切副本、换工作区时是先关后开，中间那一瞬没有窗口」）。
- 说明：`handleUnmount`（`:684-701`）本身已经是先开副本再关旧窗；真正会出现「一扇都没有」的是异步开窗——服务器工作区的 `WorkspaceRegistry.route` 走 `Task` 先同步再开窗（`Sources/App/WorkspaceRegistry.swift:313-323`）。
- 更好的做法：异步开窗期间在注册表里记一个「正在为某工作区开窗」，`forget` 看这个状态决定出不出启动页，而不是固定等 0.6 秒。把握降为中低。

### D9. 恢复其余标签放到「下一拍」 — 把握：中低
- 位置：`TabsModel.restoreTabs` `Sources/App/TabsModel.swift:562`（「本窗口此刻还没上屏」）。
- 更好的做法：由窗口生命周期驱动——`ReaderWindowController` 在 `showWindow` 之后调 `tabs.restoreRemaining()`，不靠猜时序。

### D10. `WorkspaceRegistry` 的双触发收尾和几张按窗口记的表 — 把握：中高
- 位置：`maybeTeardown` 要在两处都调（`Sources/App/WorkspaceRegistry.swift:196-224` 的注释讲的是「AppKit willClose 与 SwiftUI onDisappear 没有先后保证」），
  调用处 `releaseKey :182-194` 与 `noteWindow(_:nil) :334-344`；按窗口记的表 `retain :53`、`windowPaths :60`、`windowsBySession :274`、`rootWindowWorkspace :411`。
- 问题：现在关窗只有一条有序的路——`ReaderWindowController.shutdown()`（`Sources/Window/ReaderWindowController.swift:790-806`）先 `tabs.closeWindow()`（结清进度和打开集）、
  再 `closeRootWindow`（放手实例），SwiftUI 那个不确定因素已经不存在。同时 `WorkspaceWindows`（`workspace.readers`）已经知道每个工作区的全部窗口。
- 更好的做法：`WorkspaceRegistry` 只管「路径 → 实例」和打开 / 关闭；窗口数 = `manager.readers.all.count`，`hasWindow` / `activateWindow` / `requestActivation` 都问 `readers`；
  收尾在 `shutdown` 的最后一步调一次。四张表可以删掉三张。

### D11. 「放一个值等视图来取」的一次性请求 — 把握：中
- 位置：`DocSession.revealNoteID`（`Sources/App/DocSession.swift:462-467`，视图在就当场取，不在就首帧取）；
  `DocTabModel.scheduleFocus` + `takeScheduleFocus()` + 已开着时手动 `objectWillChange.send()` 让窗格刷新来取（`Sources/App/DocTabModel.swift:85-87, 522-526, 567-570`，取用方 `Sources/Reader/Pane/ReaderPaneController.swift:285-287`）。
- 更好的做法：一个通用的 `PendingEvent<T>`：发事件时视图在就直接送达（发布者），不在就存着，视图建好时取一次。两处共用。

### D12. 画板同步把视图几何塞回 App 模型，还绕过工作区直接写库 — 把握：中
- 位置：`AppModel.boardAnchorLine = 108`（`Sources/App/AppModel.swift:88-90`，由 `Sources/Reader/Scratch/ScratchPadNSView.swift:567` 写回）；
  `boardSyncAnchor` 读库、`scheduleDetachedBoardSave` 写库都直接用 `s.store`（`Sources/App/AppModel+Board.swift:43-50, 76-84`），而 `WorkspaceManager.saveBoardViewport` 已经存在（`Sources/App/WorkspaceManager+Board.swift:78`）。
- 更好的做法：库里直接存同步位置（页 + 页内比例），或者把换算放进 `BoardLayout`、锚线用一个共享常量（B17）；写库统一经 `WorkspaceManager`。

### D13. 手动作废的临时缓存 — 把握：中
- `DocSession.strokeBuckets`（按 `inkRev`，`Sources/App/DocSession.swift:340-371`）、`padStrokesCache / padBoundsCache`（按 `scratchStrokesRevision`，`:389-392, 442-457`）、
  OCR 三个缓存（`invalidateOCRDerived`，`:758-760`）：做法对，但各写一套「版本号 + 单槽记忆」。可以抽一个 `Memo<Key, Value>`。
- `WorkspaceManager.imageInfoCache`（`Sources/App/WorkspaceManager.swift:73`）：连「没有」也缓存，在 4 处手动清（`:1021, 1058, 1085` 和 `reconcileAndPurgeImages`）。
  服务器同步在工作区开着时补下载图片（`Sources/ServerSync/ServerSyncIO.swift:155-166`）不清它，图会一直显示成缺失，直到下一次 `reconcileAndPurgeImages`（把握：低，需实测）。
  更好的做法：像 `attemptStatsCache` 那样按 `StoreChangeKey`（库的写计数）作键。
- `AppModel.padMarkdownShaCache`（`Sources/App/AppModel.swift:67`）只增不减。

### D14. `AppModel` 不是 `@MainActor`，于是会话要捎带一份工作区快照 — 把握：中高
- 位置：`DocSession.workspaceName / workspaceFolder / libraryDocs / libraryRefIndex / workspaceBoards`（`Sources/App/DocSession.swift:168-178, 427-429`），
  由 `DocTabModel.syncWorkspaceSnapshot` 拷进去（`Sources/App/DocTabModel.swift:438-449`），切扫描页对齐时还要手动刷一次参考索引（`:943-946`）；
  `padWorkspace` 每次按路径去注册表里找（`Sources/App/AppModel+Exercise.swift:69-72`）；`AppModel+Exercise` / `+MarkdownPad` 里 11 处 `MainActor.assumeIsolated` / `Thread.isMainThread` 跳转。
- 原因（注释原话）：「那个类是 `@MainActor`，而 `AppModel` 不是，直接引用会在每个 broadcast 里撞上 actor 隔离」。
- 更好的做法：`AppModel` 标 `@MainActor`（服务回调本来就全部 `.receive(on: RunLoop.main)`）；只有服务队列上调的页图 / 图片提供者拆进 C 节说的 `PadRenderService`（`nonisolated` + 锁）。
  然后 `DocSession` 直接持 `weak var workspace`，快照和手动刷新都删掉。

---

## E. 注释 / 文档与代码对不上

### E1. 指向已删除的 SwiftUI 视图（`ContentView`）的注释 — 把握：高
本范围内约 40 处，说的都是「`ContentView` 的 `onChange` 对账落库」「`ContentView.loadSelected`」等，现在这些事在 `DocTabModel` 里：
- `Sources/App/DocSession.swift:168, 180, 183, 186, 317, 459, 475-477, 482, 811, 992-997, 1005`
- `Sources/App/AppModel.swift:42, 638, 646, 766, 895, 1197, 1241, 1536`
- `Sources/App/AppModel+Scratch.swift:200, 295, 308, 320, 333`
- `Sources/App/DocTabModel.swift:7, 12, 35, 174, 213, 365, 457`（这几处是「原 `ContentView.xxx`」的来历说明，可以保留一句来历，但别再当现状写）
- `Sources/App/TabsModel.swift:501`（`ContentView.decideInitialContent` → 现在是 `ReaderWindowController.decideInitialContent`，`Sources/Window/ReaderWindowController.swift:812`）
- `Sources/App/WorkspaceRegistry.swift:44, 137, 207, 296-297, 340, 363, 389, 414`
- `Sources/UniReaderApp.swift:11, 371, 383, 680-681`
- 核对命令：`grep -rnE "(struct|class) ContentView\b" Sources` → 0 条。

### E2. 指向已删除的 `PageStreamView` / `ReaderSurface` / `SidebarView` / `AIInlineLayer` — 把握：高
- `Sources/App/DocSession.swift:134-136, 188-205, 231, 262, 464, 470, 516-518, 528, 567`
- `Sources/App/AppModel.swift:11, 707, 765, 769, 884`（`ReaderSurface+Lasso` / `ReaderSurface+Snip` → 现在是 `ReaderView+Lasso` / `ReaderView+Snip`）
- `Sources/App/DocTabModel.swift:698`、`Sources/App/WorkspaceManager.swift:430, 434`
- 核对命令：`grep -rnE "(struct|class) (PageStreamView|ReaderSurface|SidebarView|AIInlineLayer)\b" Sources` → 0 条。
- 其中 `DocSession.swift:180-205`（`readZoom`、`ReaderSnapshot` 的整段理由）、`:510-528`（`scrollAnchor` 红线里的 `SidebarView.row` / `List`）讲的成本模型是 SwiftUI 视图树的，
  做完 D1 后这些长注释可以整段换成一句规矩。

### E3. 指向 `RootView` / `WindowAccessor` / `WindowLifecycle` / `ReaderPane` / `NSHostingController` / `restoreSession` — 把握：高
- `Sources/App/TabsModel.swift:11, 40-48`（`window` 为什么必须是 `weak` 那段讲的是三个 `NSHostingController` 持有 `ReaderPane(tabs:)`）
- `Sources/App/WorkspaceRegistry.swift:42, 238, 250, 385, 395, 401, 414`
- `Sources/App/WorkspaceManager.swift:60, 216`（`restoreSession`）、`:254`（`RootView` 的 `@State`）
- `Sources/UniReaderApp.swift:251, 257, 273-274, 330`
- `Sources/App/AIPanelDock.swift:29`（`AIPanelView`）、`:78`（`WindowLevelAccessor`）
- 核对命令：`grep -rnE "(struct|class|func|var) (RootView|ReaderPane|WindowAccessor|WindowLifecycle|AIPanelView|WindowLevelAccessor|restoreSession)\b" Sources` → 0 条。

### E4. 挂错位置 / 叠在一起 / 说法不成立的注释 — 把握：高
- `Sources/UniReaderApp.swift:326-327`：旧的「统一投递：冷启动缓冲 + 发通知」那段文档还叠在新文档上面（新的在 `:328-332`）。
- `Sources/App/DeepLinkRouter.swift:176-178`：`target(for:in:)` 的文档注释开头两行落在了 `open(_ target: LinkTarget, in:)` 上面，`target(for:)`（`:212`）自己没有文档。
- `Sources/App/AppModel.swift:764-770`：`lassoHits` 上面叠了两段文档，第一段说的是 `lassoApply`。
- `Sources/App/WorkspaceRegistry.swift:383-394`：孤立文档（A6）。
- `Sources/App/WorkspaceManager.swift:306-309`：「打开集」给平板书库 open 标记用——不成立（A10）。
- `Sources/App/AppModel+Scratch.swift:341`：「与 Inspector 里的删除是同一条路径」——不成立（B15）。
- `Sources/App/DocTabModel.swift:1172`（「必须在 `loadInk` 之后调用」）、`:1187`（`applyLoadedInk`）、`:1233`（「与 `loadInk` 同序」）、`Sources/App/WorkspaceManager.swift:851`（`DocTabModel.loadInk`）：
  这两个函数已经不存在（现在是 `resetInk` + `ensureInkWindow` + `applyInkBatch`），而且 `loadInkLayers` 现在是在笔迹为空时调的，那条「必须之后」的理由已经不成立。
- `Sources/App/DocSession.swift:128-138`：`windowID` 存在的理由是 SwiftUI WebKit 宿主崩溃；现在它只给 `AgentPanelModel` 按窗口找对话用。
- `Sources/Reader/ReaderView.swift:431`（范围外，随 A7）：「切标签回来用会话当前倍率」已不会发生。

### E5. `docs/` 里与本层不符或缺失的地方 — 把握：高
- `docs/agents/STRUCTURE.md:5`：「双击/拖 Dock 由 `AppDelegate.openFile` → 通知路由到 key 窗口」。现在是 `application(_:open:)` → `deliverWorkspace` → `routeWorkspace` 直接开窗
  （`Sources/UniReaderApp.swift:287-347`），不经通知。
- `docs/agents/STRUCTURE.md:72`：习题标签是「第四种，与 `docID` / `noteRef` / `boardID` 互斥」；现在一共 7 种（还有日程、网页、图片），文档里没有一处列全。B2 做完后在这里写一句「标签内容 = `TabContent`」即可。
- `docs/agents/STRUCTURE.md` 没有 `WorkspaceRegistry` 的条目——而它守着「同一路径只许一个实例 / 一个库连接」这条数据安全红线（`Sources/App/WorkspaceRegistry.swift:24-35`），只在 `REQUIREMENTS.md:31` 有一句。
  也没有 `SnapshotDiff`、`ExerciseScratchHost`、`DocSession+BoardPages`、`AppDelegate+Schedule`。
- `@Quiet` 的规矩只写在 `docs/agents/PITFALLS.md:406-408`，`STRUCTURE.md` 和 `AGENTS.md` 都没提；按 D1 定下规矩后应写进 `AGENTS.md` 的「其余不变量」。
- `docs/TODO.md:69`（A7）、`:290`（CLEANUP 五.1）已知。

---

## F. 可测性

`spike/` 里与本层相关的只有：`deep-link-test.swift`（只测 `DeepLink` 解析）、`nav-history-test.swift`、`jump-history-test.swift`、`ink-window-test.swift`、
`ink-undo-test.swift`（只测栈本身，不含 `DocSession+InkUndo`）、`board-store-test.swift`（只测 `BoardLayout` 构造）、`page-buckets-cost.swift`（性能探针，不是断言）、
`follower-step-test.swift`（用 `sed` 从 `DocSession.swift` 截 `ScrollAnchor`）。核对命令：
`grep -rlE "AppModel|DocSession|DocTabModel|TabsModel|WorkspaceManager|WorkspaceRegistry|DeepLink|SnapshotDiff" spike/`。

下面每条写「该测什么」。带 ★ 的是要先从界面 / 状态代码里抽出来才能测的。

| 编号 | 对象 | 位置 | 单元测试该断言什么 |
|---|---|---|---|
| F1 | `SnapshotDiff` | `Sources/App/SnapshotDiff.swift` | 新增 / 改了一个点 / 删掉 各自进 `changed` / `gone`；`changed` 保持当前顺序；`isEmpty` / `count`；重复 id 时 `snapshot` 崩（文档写了要崩） |
| F2 ★ | `PersistedList`（B1） | 新文件 | `load` 后 `diff()` 为空；`clear` 后不会把上一篇的行当成「删掉」；部分写失败时失败的那几条下次还在 `diff` 里（G1）；`reloadIfClean` 在本机有未落库改动时不覆盖 |
| F3 ★ | `TabContent` 键（B2） | `Sources/App/TabsModel.swift:397-437` | 7 种各自 `key` ↔ `init?(key:)` 往返；旧前缀 `exs:`、v1 裸 id 能读；空 id / 坏 UUID 返回 nil；`rowID` 与存档键规则一致 |
| F4 ★ | 长按 / 环形盘判定 | `Sources/App/AppModel.swift:923-1110` | 抽成 `PadHoldDetector`（时钟注入）：位移超 14 平板像素取消；0.15 秒窗口内平均速度超 30px/s 取消；`dt < 0.04` 不判速度；没报页宽时退回归一化阈值；角度 → 扇区（0 号在正上方、顺时针）；中心取消区返回 -1；书写锁定时只剩「当前笔 + 橡皮」。这组常量与安卓 `PadConst.LP` 是同一套，适合做成向量文件两端共测 |
| F5 ★ | 擦除（B6） | `Sources/App/AppModel.swift:1403-1446`、`Sources/App/AppModel+Scratch.swift:243-289` | 整笔 / 局部两种模式；隐藏图层不被擦；没擦到返回「没变」；外框预筛与不预筛结果相同；跨页不串 |
| F6 ★ | 草稿纸镜像的追加判定与分页窗口 | `Sources/App/AppModel+Scratch.swift:409-475` | `boardWindow` 在首页 / 末页夹边；只在末尾多了几条 → 追加；其余 → 全量；与镜像完全相同 → 不发；中心页差 2 页才换窗口 |
| F7 | 分页画板页操作 | `Sources/App/DocSession+BoardPages.swift:36-131` | 插页 / 删页 / 改尺寸后，每条笔迹的「页内坐标」不变；对账快照同样平移，`SnapshotDiff` 为空（不重写任何行）；删页时那页上的条目从数组消失、快照里还在（落库时删行）；至少留一页 |
| F8 ★ | 画板视口 ↔ 同步位置（B17） | `Sources/App/AppModel+Board.swift:46-48, 81-82` | 往返误差为 0；页号夹在 `[0, count-1]` |
| F9 ★ | `visibleStrokesByPage` | `Sources/App/DocSession.swift:355-371` | 按图层 `sortOrder` 排、同层保持原顺序、隐藏图层不出现、范围外的页不出现。抽成纯函数后 `spike/page-buckets-cost.swift:31` 那份「改那边要同步改这里」的复刻可以删 |
| F10 | `ScrollAnchor` 等值类型 | `Sources/App/DocSession.swift:25-122` | 挪到单独文件后，`spike/follower-step-test.swift:6-8` 不再 `sed` 截源码；`RadialLayout.items` 的顺序与线上 kind 一一对应 |
| F11 | 搜索命中挑选 | `Sources/App/DocSession.swift:669-711` | `nearestMatchIndex` 前后不分方向取最近；`advanceMatch` 首尾回绕、`currentMatchIndex == nil` 时的起点 |
| F12 ★ | 链接定位 | `Sources/App/DeepLinkRouter.swift:137-172, 212-226` | `target(for:)`：笔记优先、页码越界夹到末页、`frac` 夹到 0…1、什么都没给返回 nil；`resolveFolder` 的四步先后（开着的路径 → `wsid` → 存在的路径 → 最近列表副本）；`resolveDocument` 给了 id 找不到要报错、不落到别的文档 |
| F13 ★ | 最近列表的合并规则 | `Sources/App/WorkspaceRegistry.swift:448-530` | 把 `peekIdentity` 换成注入：副本并入源那一条、不单独成行；只有提示路径的副本能撑起一条记录；最多 10 条；改名后路径替换去重 |
| F14 | 包名与相对路径 | `Sources/App/WorkspaceManager.swift:146-170, 366-372, 562-571` | `sanitizedPackageName` 去斜杠 / 空名用回退；`availablePackageURL` 冲突时加 `-2`；`relativePath(from:to:)` 含 `..`、不同根返回 nil |
| F15 ★ | 远端行分类 | `Sources/App/DocTabModel.swift:1488-1525` | 抽成纯函数（输入：拉下来的行 + 各类已落库 id 集合，输出：哪几类要重读、哪些页的笔迹要重读、哪些笔迹被删）。断言：别的文档的行不算；删除行按 id 归到正确的一类；默认图层行 id = 文档 id 的映射 |
| F16 ★ | 平板习题列表的线格式 | `Sources/App/AppModel+Exercise.swift:161-200` | 抽成 `ExerciseWire.entry(...)`：`flags` 各位、`shown` 1/2/3、`correct` 0/1/2、填空题不发答案。这是跨端契约（`PROTOCOL.md §4.9`），应有向量 |
| F17 | 旧手写转草稿纸 | `Sources/App/ExerciseScratch.swift:159-170` | 少于 2 个分量的点丢掉、没有压感补 0.5、空笔画丢掉 |
| F18 ★ | 标签恢复计划 | `Sources/App/TabsModel.swift:505-577` | 抽出「按存档算出：本窗口装哪一个、左边几个、右边几个、哪些标成共用」的纯函数：活动项不在列表时取第一项；超过 8 个截断；老存档没有 `shared` 时每个目录第一个算共用 |
| F19 ★ | 笔的状态 | `Sources/App/AppModel.swift:1112-1197` | 删笔后下标修正（删在前 / 删的就是当前 / 删在后）；书写锁定时换笔 / 加笔 / 切翻页被拒；`penset` 数目不符整包丢 |

缠在界面 / 状态代码里、应该先抽出来的逻辑（与上表的 ★ 对应）：`AppModel.handleInk` 的分派、长按判定、擦除、
`pushExerciseDeck` 的字典拼装、`DocTabModel.load` 的装载步骤、`applyRemote` 的分类、`restoreTabs` 的计划。

---

## G. 顺带发现的正确性问题

### G1. 写库失败被吞掉，快照照样更新 → 改动静默丢失、不会重试 — 把握：高（代码行为确定；实际触发要写失败，如盘满 / 盘被拔）
- `persist*` 一律「调写库 → 无条件把快照换成当前列表」：`Sources/App/DocTabModel.swift:1144`、`:1221`、`:1253`、`:1280`、`:1333`、`:1362`、`:1396`、`:1458`、`:1468`；写库函数内部全是 `try?`（`Sources/App/WorkspaceManager.swift:936-944` 等，
  本文件共 85 处 `try? store…`），最底层 `LibraryStore.writeNotesBatch` 逐条 `try?`（`Sources/Store/LibraryStore.swift:1056-1061`）。
- 后果：一次没写进去，快照却记成「已写」，之后再也比不出差异。
- 改法：写库返回每条成功与否；快照只更新成功的那几条（F2）；失败要打日志并给界面一个提示。

### G2. `@MainActor` 的 `WorkspaceManager` 方法在后台线程上被调用 — 把握：高
- `mirrorApplyFromSource / autoPushToMirror / mirrorApply`（`Sources/App/WorkspaceManager+Mirror.swift:235, 274, 295`，注释写明「在后台线程调用」），还有 `makeMirror :105`、`mirrorDryRun :185`。
  调用方 `Sources/Window/Sidebar/SidebarViewController.swift:2075-2076`、`Sources/Window/Sheets/MirrorSheetControllers.swift:527-537` 都在 `DispatchQueue.global` 里。
- 这些方法读 `store` / `folder` / `isMirror`，并调 `WorkspaceRegistry.shared.openManager`（读主线程上的 `byPath` 字典）——Swift 5 模式不报错，但这是真正的跨线程读写。
- 改法：拆成 `nonisolated static` 函数，参数显式传入（store、folder、已打开的那个实例的 store）；注册表查询在主线程上先做好再派到后台。

### G3. 换成空标签时会话里还留着上一篇的内容哈希，OCR 状态会按上一篇重新打开 — 把握：中高
- 位置：`DocTabModel.load` 的两条失败分支 `Sources/App/DocTabModel.swift:647-651`、`:656-671` 都不清 `session.contentHash`；只有 `DocSession.teardown` 会清（`Sources/App/DocSession.swift:1016`）。
- 后果：`select(nil)`（比如在一个开着 PDF 的标签里改开 Markdown 笔记）会调 `reloadOCRState()`（`:651`），它的守卫是 `!contentHash.isEmpty`（`DocSession.swift:852`），
  于是按**上一篇**的哈希查 OCR 页数、把 `ocrEnabled` 置真、在后台重建上一篇的水印指纹——挂在一个没有 PDF 的标签上。
  第二条分支（文件找不到）则干脆不调 `reloadOCRState`，上一篇的 `ocrRuns` 留在内存里。
- 改法：两条分支合成一个 `resetContent()`，先清 `contentHash` 再重置 OCR / 搜索。

### G4. 全文搜索的结果在后台线程上写会话 — 把握：中高（建议加一行 `dispatchPrecondition` 实测确认）
- 位置：`DocSession.scheduleSearch` 里 `Task { … await self?.performSearch(q) }`（`Sources/App/DocSession.swift:624-633`）。`DocSession` 不是 actor 隔离的，
  这个 `Task` 不继承任何 actor，`performSearch`（`:635`）在 `await corpus.search(...)` 之后就在并发线程池上继续跑：
  写 `searchMatches / isSearching / currentMatchIndex`（`@Published`），再经 `jumpToMatch → jump → emitAnchor` 同步调 `onAnchorChanged`，
  进到 `@MainActor` 的 `DocTabModel` 去存进度、给平板广播。
- 改法：`DocSession` 整体标 `@MainActor`（注释里本来就到处写「仅主线程访问」），或至少 `performSearch` 标 `@MainActor`。

### G5. 坏数据时用随机 UUID 兜底 — 把握：中
- `Sources/App/WorkspaceManager.swift:891`：图层行 id 解析不出来就 `UUID()`——每次打开得到一个新 id，对账会把它当新图层写一行，旧的坏行永远删不掉。
- `Sources/App/ExerciseScratch.swift:26`：`padID` 在没有画板时返回随机 UUID（`ExerciseScratchPane.swift:50` 拿它建视图）。
- 改法：前者跳过并打日志；后者让 `padID` 不可能为空（`init` 里就有 `board`），改成 `let`。

### G6. 平板 `layout` 的页尺寸不含页面旋转 — 把握：中（需要用一份带 `/Rotate 90` 的 PDF 实测）
- `push()` `Sources/App/AppModel.swift:1664`、`pushLayout` `:1716-1717`、长按判定用的 `currentPageAspect` `:1105` 用 `bounds(for: effectiveBox)`，不交换宽高；
  而平板页图 `PageRenderer.image(...)` 与 `refDocMeta` 用的 `PageBitmap.displaySize` 会按旋转交换（`Sources/App/PageBitmap.swift:34-39`）。旋转页在平板上可能宽高对调、长按距离判定失真。
- 改法：B9。

### G7. 平板标签栏的「未命名」写死了中文 — 把握：高
- `Sources/App/AppModel.swift:1638`：`?? "未命名"`；同文件 `:1564` 用的是 `L("Untitled")`。改成 `L("Untitled")`。

### G8. 主线程上解析整份 PDF — 把握：中低
- `DocTabModel.relocate` 里的 `Task`（继承主 actor）在主线程上 `PDFDocument(url:)?.pageCount`（`Sources/App/DocTabModel.swift:845`）；`linkAsNewVersion` 同样（`:804`）。
  大文件会卡一下。放进已有的 `Task.detached` 里和算哈希一起做。

### G9. `ExerciseScratchHost` 靠手动引用计数 — 把握：低
- `acquire` / `release`（`Sources/App/ExerciseScratch.swift:35-53`）：漏调一次 `release` 就一直挂在静态字典 `live` 里（连带会话和画板内容）。
  可以考虑由持有者的生命周期自动放（持有者析构时 `release`），或至少在 debug 版里对 `uses` 做检查。

---

## 附：本次用到的核对命令（可复跑）

```
cd /Users/xvan/agents-home/uni-reader
grep -rn "ZoomProbe\." Sources --include=*.swift | grep -v "^Sources/UniReaderApp.swift"
grep -rn "openWorkspaceRequested\|appDidFinishLaunching\|readerFind" Sources
grep -rn "window(for" Sources --include=*.swift
grep -rn "noteWorkspacePath" Sources --include=*.swift
grep -rn "readerSnapshot\s*=" Sources; grep -rn "readerSeedPending\s*=\s*true" Sources
grep -rn "restoreDocIds\|openDocuments\|setOpenDocuments" Sources --include=*.swift
grep -rnE "(struct|class) (ContentView|PageStreamView|ReaderSurface|SidebarView|RootView|ReaderPane|AIInlineLayer)\b" Sources
grep -rn 'inWorkspace && !' Sources --include=*.swift
grep -c "try? store" Sources/App/WorkspaceManager.swift
grep -rlE "AppModel|DocSession|DocTabModel|TabsModel|WorkspaceManager|WorkspaceRegistry|DeepLink|SnapshotDiff" spike/
```
