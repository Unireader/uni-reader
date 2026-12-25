import Combine
import Foundation
import PDFKit
import UniCore
import UniStore
import UniSyncClient

/// **一个实例 = 一个工作区**，持有它的 `LibraryStore`（跨平台 SQLite 单库）。
/// 工作区 = 一个可移动的 `.unrd` 包（UTI 声明见 `Sources/Info.plist`）；配置与笔记都存包内 `UniReader/library.sqlite`。
/// 旧无扩展名工作区首次打开时原地改名迁移为 `<工作区名>.unrd`（`migrateToPackageIfNeeded`）。
/// 主线程使用。
///
/// ⚠️ **实例一旦建好就绑定那个工作区，不再切换**（2026-07-29 改）：以前这是个 App 级单例、
/// 靠换 `folder` 来切工作区，于是双击另一个 `.unrd` 会把**所有**窗口一起换掉。现在多工作区
/// 并存靠「多个实例各绑一个窗口」，实例由 [`WorkspaceRegistry`] 按路径分配并保证同路径同实例
/// （同一个库开两个连接会丢笔记，理由见那里的注释）。「最近工作区/上次工作区」是本机全局状态，
/// 也搬去了 registry。
@MainActor
final class WorkspaceManager: ObservableObject {
    /// 本工作区的领域变化（`WorkspaceEvent`，发用 `emit`）。
    let events = PassthroughSubject<WorkspaceEvent, Never>()

    /// 状态变了、但它不在 `@Published` 字段里（库里的 meta、本机偏好，如离线标记、服务器关联、侧栏顺序）：
    /// 让订整个工作区变化的（侧栏、Inspector）重画。🔴 别处别直接 `ws.objectWillChange.send()`（lint `owc-send`）。
    func stateChanged() { objectWillChange.send() }

    /// 书行的标记变了（保持离线 / 移除本机文件 / 服务器关联）：订整个工作区的（Inspector）与侧栏的书行都重画。
    func documentMarksChanged() {
        stateChanged()
        emit(.documentMarksChanged)
    }

    /// 参考窗 / 平板出图要的索引（`refDocIndex()`）的缓存：那次遍历要逐篇查 location + variant 两张表，
    /// 书库（`documents`，含进度）没变就用上次的；扫描页对齐开关不算书库变化，切完调 `invalidateRefDocIndex()`。
    private var refIndexCache: (docs: [LibDocument], index: [String: RefDocInfo])?
    var cachedRefDocIndex: [String: RefDocInfo] {
        if let c = refIndexCache, c.docs == documents { return c.index }
        let index = refDocIndex()
        refIndexCache = (documents, index)
        return index
    }
    func invalidateRefDocIndex() { refIndexCache = nil }
    @Published private(set) var folder: URL?
    @Published private(set) var name: String = ""
    @Published private(set) var documents: [LibDocument] = []
    /// 内建源（`Notes/`）在库里的那些行。**它只是目录扫描的缓存**（v15；2026-09-20 第三批改的口径）：
    /// 真源是文件，这张表存的是 UUID 与「上次打开」。引用源（外部目录）一行都不进来。
    /// 🔴 **只许 `refreshNotes()` 写**（`private(set)` 会挡住同模块另一个文件里的扩展，故放开）。
    @Published var markdownDocs: [LibMarkdownDoc] = []
    /// 侧栏要画的东西：每个笔记源一段，段里是**多级目录树**（2026-09-20 用户要求）。
    /// 由 `refreshNotes()` 重扫目录得到。
    /// 🔴 同上：**只许 `refreshNotes()` 写**。
    @Published var noteTrees: [NoteTreeSection] = []
    /// 画板笔记列表（v16，按最近打开排序）。🔴 只许 `refreshBoards()` 写（放开是为了同模块扩展能写）。
    @Published var boards: [BoardNote] = []
    /// 网页（静态 HTML 课件，`WEB-DOC-PLAN.md`），按最近打开排。
    @Published var webDocs: [LibWebDoc] = []
    /// 习题的几个数（v20，`EXERCISE-PLAN.md §4.1`，侧栏用）。🔴 只许 `refreshExercises()` 写。
    @Published var exerciseSummary = ExerciseSummary()
    /// 习题**内容**变了就加一（导入 / 改 / 删 / 收藏 / 进出错题本；记作答不算）：开着的习题标签据此重读。
    /// 🔴 只许 `WorkspaceManager+Exercise` 写。
    /// 每次变都发 `.exercisesChanged`（平板同步订 `WorkspaceEvents.all`，靠它知道「平板开着的那组题 / 抽屉分组」该重发了）。
    /// 每组题做过几道（侧栏行尾「已做 / 共」，`EXERCISE-PLAN.md §16`）。和 `exerciseSummary` 分开放：
    /// 每答一道新题它就变，但不该让开着的习题标签重读（不碰 `exerciseRevision`）。🔴 只许 `refreshExerciseDone()` 写。
    /// 变了发 `.exerciseDoneChanged`：平板抽屉的「已做 / 共」跟着重发（`exGroups` 尾部），
    /// 侧栏就地改那几行（`SidebarViewController.refreshExerciseDoneRows`）。
    /// 🔴 **不是 `@Published`**（2026-12-05）：每答对一道新题它就变，挂在 `objectWillChange` 上 = 每个窗口的侧栏整棵重建、
    /// Inspector 跟着刷新一遍。要知道它变了就订 `events`。
    var exerciseDone = ExerciseDoneSummary() {
        didSet { emit(.exerciseDoneChanged) }
    }
    @Published var exerciseRevision = 0 {
        didSet { emit(.exercisesChanged) }
    }
    /// 笔记源的外部改动监听与它的记账（`WorkspaceManager+Markdown` 的「盯外部改动」一节用；
    /// 扩展里放不了存储属性，故放这里）。🔴 同 `noteTrees`：只许那一节和 `refreshNotes()` 写。
    var noteWatcher: NoteFileWatcher?
    /// 上次扫描时全部源的「有哪些文件和目录」，外部事件来了拿它比结构变没变。
    var noteSignature: Set<String> = []
    /// 登记 frontmatter 别名之前的那份名字索引：只是正文变了时（别名可能跟着变），在它上面重登别名即可，不用重扫目录。
    var noteBaseIndex = NoteIndex()
    /// 自己最近写下去的正文（路径 = `NoteFileWatcher.canonicalPath`）：事件来了内容一样 = 自己写的，不算外部改动。
    var selfWrittenNotes: [String: String] = [:]

    private(set) var store: LibraryStore?
    /// 笔记引擎的 `[[…]]` 解析与 `![[…]]` 图片服务（`MARKDOWN-NOTES-PLAN.md §3`）。
    /// **一个工作区一个**——名字只在自己工作区里有意义。快照在 `refresh()` 里更新。
    let wiki = WorkspaceWikiIndex()
    /// Agent 对话按工作区记的键（`AgentPanelModel`，`NATIVE-TABS-PLAN.md §3`）：同一工作区的标签（= 阅读窗口）共用一组对话。
    let agentChatKey = UUID()
    /// 这个工作区的全部阅读窗口（= 标签）：眼下在用的那扇、组里的顺序、返回历史、工作区一级的变化分给各扇（`NATIVE-TABS-PLAN.md §10`）。
    private(set) lazy var readers = WorkspaceWindows(workspace: self)
    /// 后台 OCR（标签关了照跑，`OCRJobs`）。用到才建；`teardown` 关库前停掉。
    var ocrJobs: OCRJobs {
        if let j = ocrJobsStorage { return j }
        let j = OCRJobs(workspace: self)
        ocrJobsStorage = j
        return j
    }
    private var ocrJobsStorage: OCRJobs?
    /// `imageInfo(sha256:)` 的缓存（sha → 路径+尺寸；值为 nil = 查过、没有）。见那个方法的注释。
    var imageInfoCache: [String: (url: URL, size: CGSize)?] = [:]
    /// `exerciseAttemptStats()` 与 `exercises(in:)`（一本书的题）的缓存：库没被写过就复用（扩展里放不了存储属性，故放这里）。
    /// 🔴 只许 `WorkspaceManager+Exercise` 的这两个方法读写；键见 `StoreChangeKey`。
    var attemptStatsCache: (key: StoreChangeKey, stats: [String: ExerciseAttemptStats])?
    var documentExercisesCache: (key: StoreChangeKey, byDocument: [String: [Exercise]])?

    /// 打开一个工作区；文件夹是空的就在里面建库（首次启动引导、`createWorkspace` 都依赖这点）。
    /// ⚠️ 因此**不要拿用户随手选的路径直接调它**——那会把一个无关空文件夹静默变成新工作区，
    /// 用户以为「打开」了旧工作区、看到的却是空白库。用户侧入口先过 `validate(_:)`。
    /// 一律经 `WorkspaceRegistry.acquire` 创建，别自己 new（同路径必须同实例，见 registry 注释）。
    init(folder: URL) throws {
        try open(folder: folder)
    }

    /// 新建工作区：在 `url` 处创建全新 `.unrd` 包（建目录 + 建库，建完即是「真实工作区」）。
    /// 与「打开」严格分离的专用入口。
    ///
    /// ⚠️ **目标若已经是一个真实工作区就拒绝**，哪怕保存面板已弹过系统「替换」确认：那句确认在用户
    /// 眼里是「替换一个文件」，实际却会连同笔记整库删掉；多窗口之后它还可能正被另一个窗口开着
    /// （SQLite 连接活着、目录被抽走 → 僵尸窗口）。已存在但不是工作区（同名普通文件/文件夹）才按
    /// 面板确认过的语义覆盖。
    ///
    /// 这里**不建 manager**：实例一律由 `WorkspaceRegistry.acquire` 在新窗口里分配（同路径同实例）。
    /// 临时 `LibraryStore` 只为把库建出来，出了作用域即关闭连接。
    static func createWorkspace(at url: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            guard !hasLibrary(url) else { throw OpenError.alreadyAWorkspace }
            try fm.removeItem(at: url)
        }
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        _ = try LibraryStore(workspaceFolder: url)
    }

    /// App 自己存东西的地方：应用支持目录下的 `UniReader/`。
    static func supportFolder() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("UniReader", isDirectory: true)
    }

    /// 没有「上次使用的工作区」时的默认：`supportFolder()` 里的 DefaultWorkspace.unrd（包）。
    static func defaultFolder() -> URL {
        let base = supportFolder().appendingPathComponent("DefaultWorkspace.\(packageExtension)", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    // MARK: - .unrd 包（工作区 = package，双击不展开、交给 App 打开）

    /// 包扩展名（UTI 声明见 Sources/Info.plist：tech.xvanturing.unireader.workspace）。
    static let packageExtension = "unrd"

    /// 打开前把旧式（无 .unrd 扩展名）工作区**原地改名**为 `<工作区名>.unrd`，返回实际要打开的 URL。
    /// 只动文件夹名、不动内容，旧数据零风险；工作区内的相对路径 location 不受影响。
    /// 迁移对象：含 `UniReader/library.sqlite` 的旧工作区、或用户新选的空文件夹；
    /// 其余非空文件夹（用户随手指的）不擅自改名，照常在其中建库（显示为普通文件夹）。
    private func migrateToPackageIfNeeded(_ folder: URL) -> URL {
        guard folder.pathExtension != Self.packageExtension else { return folder }
        let fm = FileManager.default
        let isWorkspace = fm.fileExists(atPath: folder.appendingPathComponent("UniReader/library.sqlite").path)
        let isEmpty = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? ["."]).isEmpty
        guard isWorkspace || isEmpty else { return folder }
        let name = Self.sanitizedPackageName(
            LibraryStore.peekIdentity(folder: folder)?.name ?? folder.lastPathComponent,
            fallback: folder.lastPathComponent)
        guard let target = Self.availablePackageURL(beside: folder, name: name) else { return folder }
        do {
            try fm.moveItem(at: folder, to: target)
            WorkspaceRegistry.shared.replaceRecent(old: folder, new: target)
            return target
        } catch {
            // 改不成包名不影响打开：照旧用原来的文件夹（显示为普通文件夹），下次打开再试
            DiagLog.ws("把 \(folder.lastPathComponent) 改成工作区包没做成，照旧打开：\(error)")
            return folder
        }
    }

    /// 包名净化：路径分隔符（`/`、`:`）换 `-`，去首尾空白；空了用兜底。
    static func sanitizedPackageName(_ name: String, fallback: String) -> String {
        let s = name.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? fallback : s
    }

    /// 同级目录下不冲突的 `<name>.unrd` URL：冲突时依次回退「文件夹原名.unrd」、`<name>-2.unrd`…
    private static func availablePackageURL(beside folder: URL, name: String) -> URL? {
        let dir = folder.deletingLastPathComponent()
        let primary = "\(name).\(packageExtension)"
        let folderBased = "\(folder.lastPathComponent).\(packageExtension)"
        for c in folderBased == primary ? [primary] : [primary, folderBased] {
            let url = dir.appendingPathComponent(c)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
        }
        for i in 2...99 {
            let url = dir.appendingPathComponent("\(name)-\(i).\(packageExtension)")
            if !FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    /// 工作区默认显示名（建库后 workspace_name 为空时用）：包则去 .unrd 后缀。
    static func defaultWorkspaceName(for folder: URL) -> String {
        folder.pathExtension == packageExtension
            ? folder.deletingPathExtension().lastPathComponent
            : folder.lastPathComponent
    }

    /// 「打开工作区」严格校验失败原因（供 UI 提示；不静默建空库）。
    enum OpenError: LocalizedError {
        case notFound            // 路径不存在，或存在但不是文件夹
        case notAWorkspace       // 是文件夹，但不含 UniReader/library.sqlite——不是真实工作区
        case alreadyAWorkspace   // 「新建」的目标已经是一个真实工作区——不覆盖（会连笔记一起删）

        var errorDescription: String? {
            switch self {
            case .notFound: return L("The selected item does not exist.")
            case .notAWorkspace: return L("This folder is not a UniReader workspace (no UniReader/library.sqlite inside).")
            case .alreadyAWorkspace: return L("A workspace with this name already exists here. Open it instead, or choose another name.")
            }
        }
    }

    /// 该文件夹（原始路径，改名迁移前）是否已是真实工作区：含 `UniReader/library.sqlite`。
    static func hasLibrary(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("UniReader/library.sqlite").path)
    }

    /// 严格校验一个「打开工作区」目标：必须是**已存在的真实工作区**。
    /// 只查文件系统、**不建实例** —— 「打开」入口要在开窗口之前先验一遍，免得开出一个只会报错的空窗口；
    /// 用 `acquire` 来验则会白建一次 `LibraryStore`，且遇上旧式工作区原地改名后路径对不上还会漏释放。
    static func validate(_ folder: URL) throws {
        var d: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &d), d.boolValue else {
            throw OpenError.notFound
        }
        guard hasLibrary(folder) else { throw OpenError.notAWorkspace }
    }

    /// 真正打开（只在 `init` 里调用一次——实例与工作区一一绑定，见类型注释）。
    func open(folder: URL) throws {
        let folder = migrateToPackageIfNeeded(folder)
        let store = try LibraryStore(workspaceFolder: folder)
        store.expectMainThreadTransactions()     // 界面这条连接：要跑一阵的后台活各开自己的连接（PITFALLS「工作区库」）
        if store.workspaceName.isEmpty { try? store.setWorkspaceName(Self.defaultWorkspaceName(for: folder)) }
        self.store = store
        self.folder = folder
        self.name = store.workspaceName
        // 2026-11-02 之前「关联为新版本」留下的旧版本行（`dropSupersededVariants` 有认法与为什么只跑一次）：
        // 删掉，同步带给别的设备。标记是本机私有的 meta 键（不在 `MirrorFp.syncedMetaKeys` 里，不同步）。
        if store.meta(Self.variantRepairKey) == nil, let n = try? store.dropSupersededVariants() {
            try? store.setMeta(Self.variantRepairKey, "1")
            if n > 0 { DiagLog.ws("[VARIANT] \(folder.lastPathComponent)：删掉 \(n) 个被原地改过内容取代的旧版本") }
        }
        // 老的默认图层行（v29 前全库共用一个 id，见 `LibraryStore.inkLayerRowID`）改成所属文档的 id，同步带给别的设备
        if let n = try? store.normalizeDefaultInkLayers(), n > 0 {
            DiagLog.ws("[LAYER] \(folder.lastPathComponent)：老的默认图层行改成按文档区分")
        }
        refresh()
        purgeExpiredTrash()                      // 回收站：清掉过了保留期的条目（`BACKUP-PLAN.md §2.6`）
        reconcileAndPurgeImages()                // 图片本体：对账待删除 + 清掉到期的（方案 §3 触发时机 ①）
        BackupService.shared.scheduleOpenBackup(for: self)   // 资料库快照（`BACKUP-PLAN.md §3.2`）
        startInkPointsCompaction()               // 笔迹点集转二进制并摘掉 JSON 点（`BINARY-INK-PLAN.md §5`）
    }

    /// 后台整理笔迹行：点集转二进制、payload 里的 JSON 点摘掉（用户定：默认就做，不留兼容副本、不备份）。
    /// 在自己的连接上跑（`InkCompaction`），不占界面那条；`teardown()` 让它在下一批之前停下、关掉连接，下次打开接着整理。
    /// 打开工作区时调；自测 `inkCompaction` 也直接调它、等 `inkCompaction` 做完再核对。
    func startInkPointsCompaction() {
        guard let store else { return }
        inkCompaction?.cancel()
        let db: SQLiteDB
        do { db = try store.openBackgroundConnection() } catch {
            DiagLog.ws("笔迹转二进制：开不了后台连接，这次不整理：\(error)")
            return
        }
        let name = folder?.lastPathComponent ?? "?"
        inkCompaction = Task.detached(priority: .utility) {
            defer { db.close() }
            let t0 = CFAbsoluteTimeGetCurrent()
            let n = InkCompaction.run(db, jsonPoints: InkStroke.jsonPoints(payload:), isCancelled: { Task.isCancelled })
            if n > 0 {
                DiagLog.ws("笔迹转二进制：\(name) 整理了 \(n) 行，\(Int((CFAbsoluteTimeGetCurrent() - t0) * 1000))ms")
            }
        }
    }
    private(set) var inkCompaction: Task<Void, Never>?

    /// 离线副本的提示与自动推送：一个工作区一个（不论开着几个标签），第一次用到时建（侧栏露面时），关工作区时停（清理方案 P0-2）。
    var mirrorMonitor: MirrorMonitor {
        if let m = mirrorMonitorStorage { return m }
        let m = MirrorMonitor(workspace: self)
        mirrorMonitorStorage = m
        return m
    }
    private var mirrorMonitorStorage: MirrorMonitor?

    /// 开着的库；工作区已经关了就抛 `.closed`（写的一方据此不把这次当成写成了，清理方案 P0-3）。
    func openStore() throws -> LibraryStore {
        guard let store else { throw SQLiteError.closed }
        return store
    }

    /// **彻底放手这个工作区**：关掉 SQLite 连接并置空 `store`，之后所有读写自动退化成 no-op。
    /// 由 `WorkspaceRegistry.maybeTeardown` 在「本工作区已无窗口 + 关窗时的最后一次写库已落地」时调用。
    ///
    /// ⚠️ **不能只依赖 `deinit`**：实例的强引用在各阅读窗口（`ReaderWindowController.workspace`）上，关窗后何时释放
    /// 它没有保证；只要 `library.sqlite` 的 fd 还开着，工作区所在的**可移动硬盘就弹不出去**
    /// （用户 2026-08-05 报：必须退出整个 app 才能弹）。所以关闭必须是一个显式动作，而不是 ARC 的副产品。
    func teardown() {
        guard store != nil else { return }
        inkCompaction?.cancel()   // 后台整理在下一批之前停下、关掉自己的连接
        inkCompaction = nil
        mirrorMonitorStorage?.stop()
        mirrorMonitorStorage = nil
        ocrJobsStorage?.cancelAll()   // 后台 OCR 落不了库了：停掉，放掉各自那份 PDF
        flushBookkeeping()   // 排队里的进度等先落地，再关连接（否则那几条写就丢了）
        store?.close()
        store = nil
        DiagLog.ws("teardown：已关闭库连接 \(folder?.lastPathComponent ?? "?")")
    }

    // MARK: - 元数据小写走后台（进度 / 最近打开 / 路径有效性）

    /// 🔴 这几类写各自是一次事务 = 一次 WAL fsync；库在外置硬盘、缓存冷的时候一次几十到一百多毫秒
    /// （2026-09-10 账本：冷开「王道计组」`装载完成 +92 → select 返回 +242`，中间只有一次元数据写——当时是「打开集」，
    /// 2026-12-06 随旧版升级兼容删了，清理方案第 58 项）。它们的语义都是「最后一次为准」，不必卡着主线程等盘：排进这条**串行**队列，
    /// FIFO 保证同一个键的先后不乱。读进度前若同一文档还有写在排队，`progress()` 先 `sync` 排空。
    /// `teardown()`（关窗/退出）先排空再关连接。**别把笔迹/注解落库也塞进来**：那些是对账写、
    /// 与内存快照有先后契约，走自己的路。
    let bookkeeping = DispatchQueue(label: "tech.xvanturing.unireader.bookkeeping", qos: .utility)
    /// 排队中的进度写涉及哪些文档（主线程维护；`progress(documentId:)` 据此决定要不要先排空）。
    var pendingProgressDocs: [String: Int] = [:]

    /// `DispatchQueue.async` 的闭包是 `@Sendable`，`LibraryStore` 没标 Sendable（跨线程靠的是 `SQLiteDB` 自带的锁）——
    /// 装个盒子过编译器，语义不变。
    private struct StoreBox: @unchecked Sendable { let store: LibraryStore }
    func bookkeep(_ work: @escaping (LibraryStore) -> Void) {
        guard let store else { return }
        let box = StoreBox(store: store)
        bookkeeping.async { work(box.store) }
    }

    /// 排空后台元数据写（同步等它们落盘）。
    func flushBookkeeping() {
        bookkeeping.sync {}
    }

    /// 改名（工具栏工作区菜单、启动页右键）。名字去掉首尾空白，空的或没变就什么都不做。
    /// 服务器工作区的名字是同步的 meta 键：改完马上推一次，启动页与别的设备的列表才跟着变。
    func rename(_ newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != name else { return }
        try? store?.setWorkspaceName(trimmed)
        name = store?.workspaceName ?? trimmed
        syncPackageName()
        WorkspaceRegistry.shared.renameRecent(id: workspaceId, folder: folder, name: name)
        if isServerWorkspace { Task { await ServerSyncCoordinator.shared.push(self) } }
    }

    /// 保持「文件夹名 == 工作区名.unrd」不变式：工作区改名后联动原地改包名。
    /// SQLite 连接基于 fd，同目录 rename 不影响已打开的连接；改名失败不阻断（工作区名已改好，文件夹名下次改名时再对齐，记日志）。
    /// App 自己管的副本（离线副本、服务器工作区的本机缓存）不改包名：用户看不到那个文件夹名，
    /// 改了反倒要连带改最近列表里记的副本路径。
    private func syncPackageName() {
        guard let folder, let url = Self.renamedPackageURL(folder, name: name) else { return }
        do {
            try FileManager.default.moveItem(at: folder, to: url)
            WorkspaceRegistry.shared.replaceRecent(old: folder, new: url)   // 连带更新池的键与「上次工作区」
            ServerSyncCoordinator.shared.folderMoved(from: folder, to: url)  // 服务器工作区的同步按路径记账
            self.folder = url
        } catch {
            DiagLog.ws("工作区改名后文件夹没跟着改成 \(url.lastPathComponent)：\(error)")
        }
    }

    /// 改名后包该挪到哪；不用挪 = nil。
    private static func renamedPackageURL(_ folder: URL, name: String) -> URL? {
        guard folder.pathExtension == packageExtension, !isAppManagedCopy(folder) else { return nil }
        let current = folder.deletingPathExtension().lastPathComponent
        let target = sanitizedPackageName(name, fallback: current)
        guard target != current else { return nil }
        return availablePackageURL(beside: folder, name: target)
    }

    /// App 自己管的副本：离线副本（`mirrorsRoot`）、服务器工作区的本机缓存（`ServerSyncIO.cachesRoot`）。
    static func isAppManagedCopy(_ folder: URL) -> Bool {
        let p = folder.standardizedFileURL.path
        return [mirrorsRoot, ServerSyncIO.cachesRoot].contains { p.hasPrefix($0.standardizedFileURL.path + "/") }
    }

    /// 改一个**没开着**的工作区的名字（启动页右键）：临时连接写库里的名字，包名跟着改（同 `rename`）。返回改完的文件夹。
    /// 服务器工作区先等关掉后那一轮同步跑完（两条连接别同时写），改完再同步一轮把新名字推上去。
    /// 等的时候它被打开了，就交给开着的那个实例改。
    static func renameClosed(_ folder: URL, to newName: String) async throws -> URL {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return folder }
        let isServer = ServerSyncIO.serverURL(of: folder) != nil
        if isServer { await ServerSyncCoordinator.shared.waitForIdle(folder) }
        if let m = WorkspaceRegistry.shared.openManager(at: folder) {
            m.rename(name)
            return m.folder ?? folder
        }
        do {
            let store = try LibraryStore(workspaceFolder: folder)
            defer { store.close() }
            try store.setWorkspaceName(name)
        }
        var result = folder
        if let url = renamedPackageURL(folder, name: name) {
            try FileManager.default.moveItem(at: folder, to: url)
            WorkspaceRegistry.shared.replaceRecent(old: folder, new: url)
            ServerSyncCoordinator.shared.folderMoved(from: folder, to: url)
            result = url
        }
        WorkspaceRegistry.shared.renameRecent(id: LibraryStore.peekIdentity(folder: result)?.id, folder: result, name: name)
        if isServer { ServerSyncCoordinator.shared.syncClosed(result) }
        return result
    }

    /// 只重读书目：书单、`[[书名]]`、本机有没有文件。**只动了书 / 版本 / 文件位置的写操作都用它**（加书、改名、分组、排序、
    /// 拷进 / 移出工作区、重新关联文件，以及同步拉来别的设备的书）。`refresh()` 还会重扫笔记目录、重读画板 / 网页 / 习题，
    /// 那些和书单无关、又贵（2026-12-05 起：原来批量导入时每本书都整库刷新一遍）。
    /// 删书 / 合并文档会连带笔迹、习题，仍走 `refresh()`。
    func reloadDocumentList() {
        documents = (try? store?.allDocuments()) ?? []
        wiki.updateDocuments(documents.map { ($0.id, $0.title) })   // `[[书名]]` 跟着书库（`KNOWLEDGE-LINKS-PLAN.md`）
        refreshLocalFileFlags()
    }

    func refresh() {
        reloadDocumentList()
        refreshNotes()          // 笔记：重扫目录 + 与库对账 + 重建 `[[…]]` 索引
        refreshBoards()
        refreshWebDocs()
        refreshExercises()
    }

    /// 「这篇文档在本机有没有可打开的文件」的**缓存**（见 [hasLocalFile]）。
    ///
    /// 🔴 算它要**查一次库 + 对每个候选路径 stat 一次**，所以绝不能在每行显示时现算
    /// （2026-09-05 采样：当时 SwiftUI 侧栏每帧给每行各跑一遍，连带 SQLite 89ms/8s）。
    /// 这里存结果，视图只读字典。
    @Published private(set) var localFileFlags: [String: Bool] = [:]

    /// 重算全部标志。命中时机：库变了（[refresh]）、卷挂载/卸载（`WorkspaceWindows.observeWorkspace`，一个工作区一次）。
    /// 这两类事件都是低频的，与「每帧」不在一个量级。
    func refreshLocalFileFlags() {
        Probe.hit(.wsLocalFileFlags)
        var out: [String: Bool] = [:]
        for d in documents { out[d.id] = currentFilePath(documentId: d.id) != nil }
        if out != localFileFlags { localFileFlags = out }
    }

    /// 缓存版（**视图一律用这个**）。还没算过的按「有」处理：宁可乐观一下，也别为了一个图标
    /// 在 body 里查库；真实值下一次 [refreshLocalFileFlags] 就补上。
    func hasLocalFileCached(_ documentId: String) -> Bool { localFileFlags[documentId] ?? true }

}

/// 一篇文档的文件下落（`WorkspaceManager.fileInfo`）：路径、在不在盘上、是不是工作区里的副本、内容指纹。
struct DocumentFileInfo: Sendable {
    var path: String?
    var exists: Bool
    var inWorkspace: Bool
    var hash: String
}
