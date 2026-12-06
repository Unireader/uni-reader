import Foundation
import PDFKit
import AppKit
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
    /// 每次变都发一条 `.exercisesDidChange`（object = 本工作区）：平板同步（`AppModel+Exercise`）够不着
    /// `@MainActor` 的工作区实例，靠它知道「平板开着的那组题 / 抽屉分组」该重发了。
    /// 每组题做过几道（侧栏行尾「已做 / 共」，`EXERCISE-PLAN.md §16`）。和 `exerciseSummary` 分开放：
    /// 每答一道新题它就变，但不该让开着的习题标签重读（不碰 `exerciseRevision`）。🔴 只许 `refreshExerciseDone()` 写。
    /// 变了发 `.exerciseDoneDidChange`（object = 本工作区）：平板抽屉的「已做 / 共」跟着重发（`exGroups` 尾部），
    /// 侧栏就地改那几行（`SidebarViewController.refreshExerciseDoneRows`）。
    /// 🔴 **不是 `@Published`**（2026-12-05）：每答对一道新题它就变，挂在 `objectWillChange` 上 = 每个窗口的侧栏整棵重建、
    /// Inspector 跟着刷新一遍。要知道它变了就听那条通知。
    var exerciseDone = ExerciseDoneSummary() {
        didSet { NotificationCenter.default.post(name: .exerciseDoneDidChange, object: self) }
    }
    @Published var exerciseRevision = 0 {
        didSet { NotificationCenter.default.post(name: .exercisesDidChange, object: self) }
    }
    /// 笔记源的外部改动监听与它的记账（`WorkspaceManager+Markdown` 的「盯外部改动」一节用；
    /// 扩展里放不了存储属性，故放这里）。🔴 同 `noteTrees`：只许那一节和 `refreshNotes()` 写。
    var noteWatcher: NoteFileWatcher?
    /// 上次扫描时全部源的「有哪些文件和目录」，外部事件来了拿它比结构变没变。
    var noteSignature: Set<String> = []
    /// 登记别名之前的那份名字索引：只是正文变了时，在它上面重登别名即可，不用重扫目录。
    var noteBaseIndex = NoteIndex()
    /// 自己最近写下去的正文（路径 = `NoteFileWatcher.canonicalPath`）：事件来了内容一样 = 自己写的，不算外部改动。
    var selfWrittenNotes: [String: String] = [:]
    private(set) var restoreDocIds: [String] = []   // 「上次打开集」快照，供本工作区的多窗口恢复（restoreSession 读一次进本地）
    private var windowDocs: [UUID: String] = [:]     // 本工作区各窗口当前文档（sessionId → docId）——「打开集」的真相源
    private var openDocs: [String] = []              // 当前打开的文档集（= 本工作区所有窗口当前文档，去重保序）；持久化供下次恢复

    private(set) var store: LibraryStore?
    /// 笔记引擎的 `[[…]]` 解析与 `![[…]]` 图片服务（`MARKDOWN-NOTES-PLAN.md §3`）。
    /// **一个工作区一个**——名字只在自己工作区里有意义。快照在 `refresh()` 里更新。
    let wiki = WorkspaceWikiIndex()
    /// Agent 对话按工作区记的键（`AgentPanelModel`，`NATIVE-TABS-PLAN.md §3`）：同一工作区的标签（= 阅读窗口）共用一组对话。
    let agentChatKey = UUID()
    /// 这个工作区的全部阅读窗口（= 标签）：眼下在用的那扇、组里的顺序、返回历史、工作区一级的变化分给各扇（`NATIVE-TABS-PLAN.md §10`）。
    private(set) lazy var readers = WorkspaceWindows(workspace: self)
    /// `imageInfo(sha256:)` 的缓存（sha → 路径+尺寸；值为 nil = 查过、没有）。见那个方法的注释。
    private var imageInfoCache: [String: (url: URL, size: CGSize)?] = [:]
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

    /// 首次无工作区时的默认：应用支持目录下的 DefaultWorkspace.unrd（包）。
    static func defaultFolder() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("UniReader", isDirectory: true)
            .appendingPathComponent("DefaultWorkspace.\(packageExtension)", isDirectory: true)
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
    private func open(folder: URL) throws {
        let folder = migrateToPackageIfNeeded(folder)
        let store = try LibraryStore(workspaceFolder: folder)
        store.expectMainThreadTransactions()     // 界面这条连接：要跑一阵的后台活各开自己的连接（PITFALLS「工作区库」）
        if store.workspaceName.isEmpty { try? store.setWorkspaceName(Self.defaultWorkspaceName(for: folder)) }
        self.store = store
        self.folder = folder
        self.name = store.workspaceName
        openDocs = store.openDocuments()         // 上次「打开集」（本工作区所有窗口的文档）
        restoreDocIds = openDocs                 // 启动快照：restoreSession 只读它一次进本地，之后随窗口重同步无碍
        windowDocs = [:]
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
    /// ⚠️ **不能只依赖 `deinit`**：实例的强引用在 `RootView` 的 `@State` 里，SwiftUI 关窗后何时释放
    /// 它没有保证；只要 `library.sqlite` 的 fd 还开着，工作区所在的**可移动硬盘就弹不出去**
    /// （用户 2026-08-05 报：必须退出整个 app 才能弹）。所以关闭必须是一个显式动作，而不是 ARC 的副产品。
    func teardown() {
        guard store != nil else { return }
        inkCompaction?.cancel()   // 后台整理在下一批之前停下、关掉自己的连接
        inkCompaction = nil
        mirrorMonitorStorage?.stop()
        mirrorMonitorStorage = nil
        flushBookkeeping()   // 排队里的进度/打开集先落地，再关连接（否则那几条写就丢了）
        store?.close()
        store = nil
        DiagLog.ws("teardown：已关闭库连接 \(folder?.lastPathComponent ?? "?")")
    }

    // MARK: - 元数据小写走后台（进度 / 打开集 / 最近打开 / 路径有效性）

    /// 🔴 这四类写各自是一次事务 = 一次 WAL fsync；库在外置硬盘、缓存冷的时候一次几十到一百多毫秒
    /// （2026-09-10 账本：冷开「王道计组」`装载完成 +92 → select 返回 +242`，中间只有 `setOpenDocuments`
    /// 那一次写）。它们的语义都是「最后一次为准」，不必卡着主线程等盘：排进这条**串行**队列，
    /// FIFO 保证同一个键的先后不乱。读进度前若同一文档还有写在排队，`progress()` 先 `sync` 排空。
    /// `teardown()`（关窗/退出）先排空再关连接。**别把笔迹/注解落库也塞进来**：那些是对账写、
    /// 与内存快照有先后契约，走自己的路。
    private let bookkeeping = DispatchQueue(label: "tech.xvanturing.unireader.bookkeeping", qos: .utility)
    /// 排队中的进度写涉及哪些文档（主线程维护；`progress(documentId:)` 据此决定要不要先排空）。
    private var pendingProgressDocs: [String: Int] = [:]

    /// `DispatchQueue.async` 的闭包是 `@Sendable`，`LibraryStore` 没标 Sendable（跨线程靠的是 `SQLiteDB` 自带的锁）——
    /// 装个盒子过编译器，语义不变。
    private struct StoreBox: @unchecked Sendable { let store: LibraryStore }
    private func bookkeep(_ work: @escaping (LibraryStore) -> Void) {
        guard let store else { return }
        let box = StoreBox(store: store)
        bookkeeping.async { work(box.store) }
    }

    /// 排空后台元数据写（同步等它们落盘）。
    func flushBookkeeping() {
        bookkeeping.sync {}
    }

    /// 某窗口当前文档变化（nil = 该窗口清空选择）。把「打开集」重同步为「所有窗口当前文档」并持久化。
    /// 在一个窗口里切换文档 → 旧文档若不再被任何窗口显示，会随之退出「打开集」（不累积 → 不再「启动开一堆」）。
    func setWindowDoc(_ sessionId: UUID, _ docId: String?) {
        if let docId { windowDocs[sessionId] = docId } else { windowDocs.removeValue(forKey: sessionId) }
        syncOpenDocs(front: docId)
    }

    /// 窗口关闭。三种情形：
    ///  · **cmd+q 退出中**（`AppDelegate.isTerminating`）→ 不动「打开集」，下次启动原样恢复所有窗口；
    ///  · **关的是最后一个窗口** → 不动「打开集」，保留（平板书库的 open 标记用；2026-10-29 起**再打开这个工作区不再按它恢复文档**——
    ///    关最后一扇窗会写一条空的标签记录，`TabsModel.restoreTabs` 以那条为准，只做窗口恢复）；
    ///  · 否则（**cmd+w 关掉多窗口之一**）→ 该文档若已无其它窗口在显示，就从「打开集」移除（逐个关 = 逐个移除）。
    func closeWindow(_ sessionId: UUID) {
        let closed = windowDocs[sessionId]
        windowDocs.removeValue(forKey: sessionId)
        if AppDelegate.isTerminating { return }
        if windowDocs.isEmpty { return }
        if let closed, !windowDocs.values.contains(closed) {
            openDocs.removeAll { $0 == closed }
            persistOpenDocs()
        }
    }

    /// 「打开集」= 所有窗口当前文档（去重、保序；`front` 置最前）。持久化供下次启动恢复。
    /// 启动恢复时也靠它把历史遗留的膨胀列表自动收敛到「真正开出来的窗口」（未恢复成窗口的旧条目在此被剔除）。
    private func syncOpenDocs(front: String?) {
        let live = Set(windowDocs.values)
        openDocs.removeAll { !live.contains($0) }                                       // 去掉已不在任何窗口显示的
        for d in windowDocs.values where !openDocs.contains(d) { openDocs.append(d) }   // 补新开的
        if let front, let i = openDocs.firstIndex(of: front) {                          // 刚打开/切到的置最前
            openDocs.remove(at: i); openDocs.insert(front, at: 0)
        }
        persistOpenDocs()
    }

    /// 从「打开集」剔除（删除/合并文档时——该文档已不该被恢复）。
    private func forgetOpen(_ docId: String) {
        guard openDocs.contains(docId) else { return }
        openDocs.removeAll { $0 == docId }
        persistOpenDocs()
    }

    private func persistOpenDocs() {
        restoreDocIds = openDocs
        let ids = openDocs
        bookkeep { try? $0.setOpenDocuments(ids) }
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
    /// 🔴 算它要**查一次库 + 对每个候选路径 stat 一次**，所以绝不能在 view body 里现算
    /// （2026-09-05 采样：`SidebarView.row` 每帧各跑一遍，连带 SQLite 89ms/8s）。
    /// 这里存结果，视图只读字典。
    @Published private(set) var localFileFlags: [String: Bool] = [:]

    /// 重算全部标志。命中时机：库变了（[refresh]）、卷挂载/卸载（`SidebarView` 的三条 `onReceive`）。
    /// 这两类事件都是低频的，与「每帧」不在一个量级。
    func refreshLocalFileFlags() {
        var out: [String: Bool] = [:]
        for d in documents { out[d.id] = currentFilePath(documentId: d.id) != nil }
        if out != localFileFlags { localFileFlags = out }
    }

    /// 缓存版（**视图一律用这个**）。还没算过的按「有」处理：宁可乐观一下，也别为了一个图标
    /// 在 body 里查库；真实值下一次 [refreshLocalFileFlags] 就补上。
    func hasLocalFileCached(_ documentId: String) -> Bool { localFileFlags[documentId] ?? true }

    // MARK: - 文档

    /// 导入一个 PDF（已算好 hash）。按 hash 找到或新建逻辑文档；返回它。
    func ingest(path: String, hash: String, title: String, pageCount: Int) throws -> LibDocument {
        let store = try openStore()
        let stored = externalStorage(for: path)
        let res = try store.findOrCreate(hash: hash, title: title, pageCount: pageCount, path: stored.path, isRelative: stored.isRelative)
        reloadDocumentList()
        return res.document
    }

    /// 导入一个 PDF 文件：后台算 hash → `ingest`。**同一文件已在库里就是同一篇**（按 hash 去重，不重复插行）。
    /// 打开面板 / 拖拽 / MCP `import_pdf` 三处共用；返回 `(文档, 是否新建)`。大文件算 hash 要几秒，调用方等着。
    func importPDF(at url: URL) async throws -> (document: LibDocument, isNew: Bool) {
        // 算 hash 与数页数（要解析整份 PDF）都在后台做
        let (hash, pageCount) = await Task.detached(priority: .userInitiated) {
            ((try? FileHashCache.shared.sha256(of: url)) ?? "", PDFDocument(url: url)?.pageCount ?? 0)
        }.value
        guard !hash.isEmpty, pageCount > 0 else {
            throw WorkspaceError.invalid(String(format: L("Could not read “%@” as a PDF."), url.lastPathComponent))
        }
        let existed = try openStore().variant(hash: hash) != nil
        let doc = try ingest(path: url.path, hash: hash, title: url.deletingPathExtension().lastPathComponent, pageCount: pageCount)
        // 服务器工作区加书一律拷进工作区（同离线副本 §7 的规则）：外部路径是本机事实，PDF 得在工作区里才传得上服务器
        if isServerWorkspace { try copyToWorkspace(documentId: doc.id) }
        return (doc, !existed)
    }

    /// 🔴 **硬删，不经回收站。** 界面上的删除一律走 `trashDocument(id:)`（`BACKUP-PLAN.md §2.4`：
    /// 先归档、成功了才删）——这里只是那条路的最后一步。别从别处直接调它，
    /// 调了就等于把「那一下手滑还有救」这件事在那条路上取消掉。
    func delete(documentId: String) { try? store?.deleteDocument(id: documentId); forgetOpen(documentId); refresh() }
    func rename(documentId: String, title: String) { try? store?.rename(documentId: documentId, title: title); reloadDocumentList() }
    func document(id: String) -> LibDocument? { documents.first { $0.id == id } }

    // MARK: - 分组（v11：工作区内一级分组）

    /// 当前存在的分组名（按名字排序；未分组不在内）。从 documents 派生，不单独存。
    var groups: [String] {
        Array(Set(documents.map(\.group).filter { !$0.isEmpty })).sorted()
    }
    /// 移动文档到分组（空串 = 未分组）。
    func setGroup(documentId: String, group: String) {
        setGroup(ids: [documentId], group: group)
    }
    /// 批量移动（侧栏多选/拖拽）；一次 refresh。
    func setGroup(ids: some Collection<String>, group: String) {
        let g = group.trimmingCharacters(in: .whitespacesAndNewlines)
        for id in ids { try? store?.setGroup(documentId: id, group: g) }
        reloadDocumentList()
    }
    // MARK: - 手动排序（侧栏拖拽，2026-09-03）

    /// 把整份书库按给定顺序落位（`orderedIds` = 侧栏当前**全部**文档的目标顺序）。
    /// 一次写全表而不是只写挪动的那几行：`sort_order` 是全局位次，只改一行会与别人撞号；
    /// 顺带把没排过（0）的也钉住，免得它以后再被 `last_opened_at` 那半条排序规则甩到别处。
    func reorderDocuments(_ orderedIds: [String]) throws {
        let store = try openStore()
        defer { reloadDocumentList() }   // 中途失败也按库里实际的顺序重排（侧栏不停在拖出来的样子）
        for (i, id) in orderedIds.enumerated() { try store.setSortOrder(documentId: id, order: i + 1) }
    }

    /// 整组改名；空串 = 解散该组（文档回未分组）。
    func renameGroup(from: String, to: String) {
        let t = to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !from.isEmpty, t != from else { return }
        try? store?.renameGroup(from: from, to: t)
        reloadDocumentList()
    }

    /// location 的实际绝对路径：工作区内副本 / 与工作区同盘的外部文件都存相对路径（随文件夹或整块
    /// 移动硬盘一起移动仍有效）；其余外部文件存绝对路径。
    func resolvedPath(_ loc: LibLocation) -> String { Self.resolvedPath(loc, folder: folder) }

    /// 同上，工作区文件夹由调用方给（任意线程可调）。
    nonisolated static func resolvedPath(_ loc: LibLocation, folder: URL?) -> String {
        guard (loc.inWorkspace || loc.isRelative), let folder else { return loc.path }
        return folder.appendingPathComponent(loc.path).standardizedFileURL.path
    }

    /// 文档的文件下落（**只探测、不写库**——`openTarget` 会刷 lastOpened，这里不用它）：
    /// 工作区里的副本优先，第一个在盘上的位置；都不在 → 第一个位置（`exists` 为假）。
    func fileInfo(documentId: String) -> DocumentFileInfo {
        Self.fileInfo(store: store, folder: folder, documentId: documentId)
    }

    /// 同上，不碰工作区实例（任意线程可调）：搜索索引在自己的线程上用（`SearchPDFFileLookup`）。
    nonisolated static func fileInfo(store: LibraryStore?, folder: URL?, documentId: String) -> DocumentFileInfo {
        var locs = (try? store?.locations(documentId: documentId)) ?? []
        locs.sort { $0.inWorkspace && !$1.inWorkspace }
        let hit = locs.first { FileManager.default.fileExists(atPath: resolvedPath($0, folder: folder)) }
        guard let l = hit ?? locs.first else { return DocumentFileInfo(path: nil, exists: false, inWorkspace: false, hash: "") }
        let hash = (try? store?.variant(id: l.variantId))??.contentHash ?? ""
        return DocumentFileInfo(path: resolvedPath(l, folder: folder), exists: hit != nil, inWorkspace: l.inWorkspace, hash: hash)
    }

    /// 外部（非拷入工作区）文件入库前的路径归一化：与工作区文件夹同属一块**可移动卷**（移动硬盘等）
    /// 时改存相对路径——换电脑/换挂载点（如 `/Volumes/MyDrive` 变 `/Volumes/MyDrive 1`）仍能解析；
    /// 系统内置盘挂载点稳定，绝对路径已够可靠，故不处理（避免「只挪工作区文件夹不挪源文件」时反而失效）。
    private func externalStorage(for absolutePath: String) -> (path: String, isRelative: Bool) {
        guard let folder else { return (absolutePath, false) }
        let fileURL = URL(fileURLWithPath: absolutePath)
        guard Self.sharedRemovableVolume(folder, fileURL),
              let rel = Self.relativePath(from: folder, to: fileURL) else { return (absolutePath, false) }
        return (rel, true)
    }

    /// 两个路径是否同属一块可移动/外置卷（非系统内置盘）。
    private static func sharedRemovableVolume(_ a: URL, _ b: URL) -> Bool {
        guard let ra = try? a.resourceValues(forKeys: [.volumeURLKey, .volumeIsInternalKey]),
              let rb = try? b.resourceValues(forKeys: [.volumeURLKey]),
              let volA = ra.allValues[.volumeURLKey] as? URL,
              let volB = rb.allValues[.volumeURLKey] as? URL, volA == volB else { return false }
        return (ra.allValues[.volumeIsInternalKey] as? Bool) == false
    }

    /// 从 base（工作区文件夹）指向 target（外部文件）的相对路径，可含 `..`。两者须为绝对路径。
    private static func relativePath(from base: URL, to target: URL) -> String? {
        let baseComps = base.standardizedFileURL.pathComponents
        let targetComps = target.standardizedFileURL.pathComponents
        guard baseComps.first == "/", targetComps.first == "/" else { return nil }
        var shared = 0
        let n = min(baseComps.count, targetComps.count)
        while shared < n && baseComps[shared] == targetComps[shared] { shared += 1 }
        let combined = Array(repeating: "..", count: baseComps.count - shared) + targetComps[shared...]
        return combined.isEmpty ? nil : combined.joined(separator: "/")
    }

    /// 打开某逻辑文档：跨其所有版本探测第一个仍存在的物理文件（**优先工作区内副本**），
    /// 返回 (绝对路径, 该版本 hash)。全部失效 → nil（上层提示重定位）。
    func openTarget(documentId: String) -> (path: String, hash: String)? {
        guard let store else { return nil }
        var locs = (try? store.locations(documentId: documentId)) ?? []
        locs.sort { $0.inWorkspace && !$1.inWorkspace }   // 工作区副本优先
        for l in locs {
            let abs = resolvedPath(l)
            if FileManager.default.fileExists(atPath: abs) {
                let lid = l.id
                bookkeep { try? $0.setLocationValidity(id: lid, isValid: true); try? $0.updateLastOpened(documentId: documentId) }
                let hash = (try? store.variant(id: l.variantId))?.contentHash ?? ""
                return (abs, hash)
            }
            let lid = l.id
            bookkeep { try? $0.setLocationValidity(id: lid, isValid: false) }
        }
        return nil
    }

    /// 参考窗（`/page.png?d=` 与 `/docmeta?d=`）要的**纯查询**索引：库文档 id → 路径/哈希/标题/进度。
    ///
    /// 🔴 **不能用 `openTarget`**：那个会写库（`updateLastOpened` / `setLocationValidity`），
    /// 对整个书库批量调用等于每次同步都把「最近打开」全刷一遍。这里只读，文件在不在留给
    /// 渲染时 `PDFDocument(url:)` 失败去报 404。
    ///
    /// 调用方是主线程（`WorkspaceManager` 是 `@MainActor`，而服务 queue 够不着它）——
    /// 结果由 `DocSession` 捎带成快照，同 `libraryDocs` 的既有办法。
    func refDocIndex() -> [String: RefDocInfo] {
        guard let store else { return [:] }
        // 开着扫描页对齐的那几份一次取齐（参考窗出图 / 页尺寸都要按对齐后的页面来，见 `RefDocInfo.align`）
        var aligns: [String: PageAlignRow] = [:]
        for r in (try? store.enabledPageAligns()) ?? [] { aligns[r.contentHash] = r }
        var out: [String: RefDocInfo] = [:]
        for d in documents {
            var locs = (try? store.locations(documentId: d.id)) ?? []
            locs.sort { $0.inWorkspace && !$1.inWorkspace }   // 工作区副本优先（同 openTarget）
            guard let loc = locs.first else { continue }
            let variant = try? store.variant(id: loc.variantId)
            let hash = variant?.contentHash ?? ""
            let align = aligns[hash].flatMap { Self.activeTable($0) }
            out[d.id] = RefDocInfo(path: resolvedPath(loc), hash: hash, title: d.title,
                                   pageCount: d.pageCount, readPage: d.readPage, readFrac: d.readFrac,
                                   align: align)
        }
        return out
    }

    // MARK: - 扫描页对齐（page_align，v14，`SCAN-ALIGN-PLAN.md`）

    /// 某份内容**正在生效**的对齐参数：开着、格式认得、页数与这份 PDF 对得上才返回，否则 nil（按没开处理）。
    func scanAlign(contentHash: String, pageCount: Int) -> ScanAlignTable? {
        guard !contentHash.isEmpty, let row = try? store?.pageAlign(contentHash: contentHash),
              row.pageCount == pageCount else { return nil }
        return Self.activeTable(row)
    }

    /// 这份内容有没有测过（开关关着也算）、测过的页数对不对得上。
    func hasScanAlignParams(contentHash: String, pageCount: Int) -> Bool {
        guard let row = try? store?.pageAlign(contentHash: contentHash) else { return false }
        return row.pageCount == pageCount && ScanAlignTable.decode(row.payload, pageCount: pageCount) != nil
    }

    /// 测完落库并打开。
    func saveScanAlign(contentHash: String, table: ScanAlignTable) {
        let now = Date()
        try? store?.upsertPageAlign(PageAlignRow(contentHash: contentHash, enabled: true, pageCount: table.pageCount,
                                                 payload: table.payload, createdAt: now, updatedAt: now))
    }

    /// 只切开关（参数不动）。
    func setScanAlignEnabled(contentHash: String, on: Bool) {
        try? store?.setPageAlignEnabled(contentHash: contentHash, on: on)
    }

    /// 切对齐时清掉这份内容的 OCR 结果：行框是按切换前的页面坐标存的，留着就和新页面错位。
    func deleteOCR(contentHash: String) {
        try? store?.deleteOCRPages(contentHash: contentHash)
    }

    /// 切换前弹窗要的两个数：挂在页面坐标上的批注条数、已识别的 OCR 页数。
    func scanAlignImpact(documentId: String, contentHash: String) -> (notes: Int, ocrPages: Int) {
        let notes = (try? store?.pageAnchoredNoteCount(documentId: documentId)) ?? 0
        let ocr = (try? store?.ocrPageCount(contentHash: contentHash, provider: OCRBackend.current.providerID)) ?? 0
        return (notes, ocr)
    }

    static func activeTable(_ row: PageAlignRow) -> ScanAlignTable? {
        guard row.enabled else { return nil }
        return ScanAlignTable.decode(row.payload, pageCount: row.pageCount)
    }

    // MARK: - 阅读进度

    /// 保存进度（不 refresh，避免列表抖动；下次打开从 store 读最新）。含缩放倍率 + 横向比例。
    /// 后台写（见 `bookkeeping`）；同一文档的写 FIFO，后写的赢。
    func saveProgress(documentId: String, page: Int, frac: Double, zoom: Double, hfrac: Double) {
        guard store != nil else { return }
        pendingProgressDocs[documentId, default: 0] += 1
        let queuedAt = CFAbsoluteTimeGetCurrent()
        bookkeep {
            do {
                try $0.updateProgress(documentId: documentId, page: page, frac: frac, zoom: zoom, hfrac: hfrac)
                ProgressLog.log("落库 \(ProgressLog.pos(page, frac)) "
                    + String(format: "zoom=%.3f hfrac=%.3f 排队 %.0fms ", zoom, hfrac,
                             (CFAbsoluteTimeGetCurrent() - queuedAt) * 1000)
                    + String(documentId.prefix(8)))
            } catch {
                ProgressLog.log("落库失败 \(ProgressLog.pos(page, frac)) \(String(documentId.prefix(8))) — \(error)")
            }
        }
        bookkeeping.async { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let n = self.pendingProgressDocs[documentId], n > 1 { self.pendingProgressDocs[documentId] = n - 1 }
                else { self.pendingProgressDocs.removeValue(forKey: documentId) }
            }
        }
    }
    /// 读取最新进度（直接查库，绕过可能过时的 documents 缓存）。含缩放倍率 + 横向比例 + 画板模式。
    /// 这篇还有进度写在后台排队（关标签又立刻重开）就先排空，别读到旧值。
    func progress(documentId: String) -> (page: Int, frac: Double, zoom: Double, hfrac: Double, canvas: Bool) {
        let waited = pendingProgressDocs[documentId] != nil
        if waited { flushBookkeeping() }
        if let d = try? store?.document(id: documentId) {
            ProgressLog.log("读库 \(ProgressLog.pos(d.readPage, d.readFrac)) "
                + String(format: "zoom=%.3f hfrac=%.3f ", d.readZoom, d.readHFrac)
                + "\(waited ? "（先排空了后台写）" : "")\(ProgressLog.doc(documentId, d.title))")
            return (d.readPage, d.readFrac, d.readZoom, d.readHFrac, d.canvasMode)
        }
        ProgressLog.log("读库 查不到这篇 \(String(documentId.prefix(8))) → 退回 p1 顶端")
        return (0, 0, 1, 0, false)
    }

    /// 画板模式开关（v12，逐文档）。切换即时落库——它不像滚动位置那样每帧都变，没有节流的必要。
    func setCanvasMode(documentId: String, on: Bool) {
        try? store?.setCanvasMode(documentId: documentId, on: on)
    }

    // MARK: - 复制进/移出工作区

    func isInWorkspace(_ documentId: String) -> Bool {
        guard let store else { return false }
        return !((try? store.inWorkspaceLocations(documentId: documentId)) ?? []).isEmpty
    }

    /// 把该文档当前可用的文件复制进工作区 `PDFs/`，加一条工作区内 location（相对路径）。已经在工作区里就什么都不做。
    func copyToWorkspace(documentId: String) throws {
        let store = try openStore()
        guard let folder else { throw SQLiteError.closed }
        if isInWorkspace(documentId) { return }
        guard let target = openTarget(documentId: documentId), let v = try store.variant(hash: target.hash) else {
            throw WorkspaceError.invalid(L("This PDF can’t be found on this Mac."))
        }
        let pdfDir = folder.appendingPathComponent("PDFs", isDirectory: true)
        try FileManager.default.createDirectory(at: pdfDir, withIntermediateDirectories: true)
        let rel = "PDFs/\(UUID().uuidString).pdf"
        try FileManager.default.copyItem(at: URL(fileURLWithPath: target.path), to: folder.appendingPathComponent(rel))
        try store.addLocation(variantId: v.id, path: rel, inWorkspace: true)
        reloadDocumentList()
    }

    /// 删除单个 location 记录（Inspector「文件」列表的 × 用）。若是工作区内副本，一并删物理文件。
    /// **调用方须保证该文档至少保留一个 location**（不在此强制，便于 UI 决定）。
    func deleteLocation(_ loc: LibLocation) {
        guard let store else { return }
        if loc.inWorkspace, let folder {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(loc.path))
        }
        try? store.removeLocation(id: loc.id)
        reloadDocumentList()
    }

    /// 从工作区移出：删掉工作区内副本文件与对应 location（保留外部路径）。
    func removeFromWorkspace(documentId: String) {
        guard let store, let folder else { return }
        for l in (try? store.inWorkspaceLocations(documentId: documentId)) ?? [] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(l.path))
            try? store.removeLocation(id: l.id)
        }
        reloadDocumentList()
    }

    // MARK: - 重定位 / 合并

    /// 重新关联失效文档到用户新选的文件（已算好 hash）。hash 命中已有版本 → 加路径；否则 → 作为该文档新版本。
    func relocate(documentId: String, path: String, hash: String, pageCount: Int) {
        guard let store, !hash.isEmpty else { return }
        let stored = externalStorage(for: path)
        if let v = try? store.variant(hash: hash) {
            _ = try? store.addLocation(variantId: v.id, path: stored.path, inWorkspace: false, isRelative: stored.isRelative)
        } else {
            _ = try? store.addVariant(documentId: documentId, hash: hash, pageCount: pageCount, path: stored.path, isRelative: stored.isRelative)
        }
        reloadDocumentList()
    }

    /// 「关联为同一文档」：把 source 并入 target（多 hash 合并）。
    func mergeDocuments(sourceId: String, intoTargetId targetId: String) {
        _ = try? store?.mergeDocument(sourceId: sourceId, intoTargetId: targetId)
        forgetOpen(sourceId)   // 源文档并入 target 后离开「打开集」
        refresh()
    }

    /// 打开工作区时那次一次性补救（`LibraryStore.dropSupersededVariants`）做过没有。本机私有，不同步。
    static let variantRepairKey = "variant_repair_20261102"

    /// 同路径内容变化（原地覆盖了 PDF）后的关联修正：把指向 absolutePath 的 location 记录从旧版本
    /// 摘除（**只删记录、不删物理文件**），再把该路径挂到实际内容 hash 对应的版本（已有版本加路径，
    /// 否则新建版本）。保留原 location 的 inWorkspace/相对路径标志——不修正的话，旧记录仍指旧 hash，
    /// 每次打开都会重复触发「内容已变化」提示。
    ///
    /// 2026-11-02 起顺带收尾旧版本（用户报：服务器工作区里给 PDF 加了目录、关联为新版本后，别的设备与网页还是旧文件）：
    /// 页数没变 → OCR / 扫描页对齐 / 页高抄到新哈希下；旧版本本机再没有路径指向它 → 删掉那一行
    /// （`LibraryStore.deleteVariantIfUnused` 有为什么）。新版本照常随下一次推送把文件传上服务器。
    func rekeyLocation(documentId: String, absolutePath: String, newHash: String, pageCount: Int) {
        guard let store, !newHash.isEmpty else { return }
        let matches = ((try? store.locations(documentId: documentId)) ?? []).filter { resolvedPath($0) == absolutePath }
        guard let first = matches.first else { return }
        let oldVariants = Set(matches.map(\.variantId)).compactMap { try? store.variant(id: $0) }
        for l in matches { try? store.removeLocation(id: l.id) }
        let newVariant: LibVariant?
        if let v = try? store.variant(hash: newHash) {
            _ = try? store.addLocation(variantId: v.id, path: first.path,
                                       inWorkspace: first.inWorkspace, isRelative: first.isRelative)
            newVariant = v
        } else {
            newVariant = try? store.addVariant(documentId: documentId, hash: newHash, pageCount: pageCount,
                                               path: first.path, inWorkspace: first.inWorkspace, isRelative: first.isRelative)
        }
        // 新内容恰好是另一篇文档的某个版本：路径挂过去了，这篇的旧版本不动（别把这篇删成没有版本）
        if let nv = newVariant, nv.documentId == documentId {
            for old in oldVariants where old.id != nv.id {
                if pageCount > 0, old.pageCount == pageCount {
                    try? store.copyContentCaches(from: old.contentHash, to: newHash)
                }
                if (try? store.deleteVariantIfUnused(id: old.id)) == true {
                    DiagLog.ws("[VARIANT] 关联为新版本：删掉被取代的旧版本 \(old.contentHash.prefix(8)) → \(newHash.prefix(8))")
                }
            }
            if pageCount > 0 { try? store.setPageCount(documentId: documentId, pageCount: pageCount) }
        }
        reloadDocumentList()
    }

    // MARK: - 访达 / inspector 数据

    /// 当前可用文件的绝对路径（**只探测、不更新 lastOpened**，供 reveal / inspector 用）。
    func currentFilePath(documentId: String) -> String? {
        guard let store else { return nil }
        var locs = (try? store.locations(documentId: documentId)) ?? []
        locs.sort { $0.inWorkspace && !$1.inWorkspace }
        for l in locs {
            let abs = resolvedPath(l)
            if FileManager.default.fileExists(atPath: abs) { return abs }
        }
        return nil
    }

    /// 在访达中打开该文档正在使用的文件所在文件夹并选中它。
    func revealInFinder(documentId: String) {
        guard let p = currentFilePath(documentId: documentId) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
    }

    /// 在访达中打开当前工作区所在目录（选中 .unrd 包本身）。
    func revealWorkspaceInFinder() {
        guard let folder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    func variants(documentId: String) -> [LibVariant] { (try? store?.variants(documentId: documentId)) ?? [] }
    func locations(documentId: String) -> [LibLocation] { (try? store?.locations(documentId: documentId)) ?? [] }
    func notes(documentId: String) -> [LibNote] { (try? store?.notes(documentId: documentId)) ?? [] }

    // MARK: - 手写笔迹持久化（note kind=2；挂逻辑文档，全版本共用）

    // 开文档读笔迹**不经这里**：`DocTabModel.loadInk` 直接拿 `store` 到后台线程调
    // `LibraryStore.inkRows` + `InkStroke.decodeAll`（本类是 @MainActor，读几千行不该占主线程）。

    /// 笔迹（页内 / 草稿纸）的增删一个事务写：收一笔、擦掉一笔是一条，框选移动 / 擦除 / 粘贴一次几十上百条（`LibraryStore.writeNotesBatch`）。
    /// 空笔画跳过（不落库）。返回没写成的笔画 id → 原因（单条被拒）；整批没写成就抛出（调用方都留着下次再写，清理方案 P0-3）。
    func saveInkBatch(documentId: String, upserts: [InkStroke], deletes: [UUID]) throws -> [UUID: Error] {
        let failed = try openStore().writeNotesBatch(upserts: upserts.compactMap { $0.toStoreNote(documentId: documentId) },
                                                     deleteIds: deletes.map(\.uuidString))
        return Self.byUUID(failed)
    }

    /// 库里的 id 串 → 模型的 UUID（解不出的丢掉：模型里的条目 id 都是 UUID）。
    static func byUUID(_ failed: [String: Error]) -> [UUID: Error] {
        Dictionary(failed.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
    }


    // MARK: - 草稿纸持久化（scratch_pad 表 + note kind=4，v8；挂逻辑文档，全版本共用）

    /// 读取某文档的全部草稿纸（按创建序）。
    func scratchPads(documentId: String) -> [ScratchPad] {
        ((try? store?.scratchPads(documentId: documentId)) ?? []).compactMap { row in
            guard let p = ScratchPad(row: row) else { DiagLog.ws("[DATA] ⚠️ 草稿纸行的 id 不是 UUID，跳过：\(row.id)"); return nil }
            return p
        }
    }

    /// 落库/更新一张草稿纸（新建/改名/改底色）。
    func saveScratchPad(documentId: String, _ pad: ScratchPad) throws {
        try openStore().upsertScratchPad(pad.toRow(documentId: documentId))
    }

    /// 删除一张草稿纸（纸上的笔迹由调用方同时从 `scratchStrokes` 移除，走对账删除）。
    func deleteScratchPad(id: UUID) throws {
        try openStore().deleteScratchPad(id: id.uuidString)
    }

    /// 读取某文档全部草稿纸上的笔迹（含所有纸；点集是画布坐标）。用 `saveInkBatch` 写。
    func scratchStrokes(documentId: String) -> [InkStroke] {
        ((try? store?.inkRows(documentId: documentId, kind: InkStroke.scratchNoteKind)) ?? [])
            .compactMap(InkStroke.init(row:))
    }

    // MARK: - 笔迹图层持久化（ink_layer 表，v7；挂逻辑文档，全版本共用）

    /// 读取某文档已落库的全部图层（按 sortOrder），用于重开恢复。
    func inkLayers(documentId: String) -> [InkLayer] {
        // id 坏了的跳过并记日志：别拿新 UUID 顶上——每次打开换一个新 id，对账把它当新图层写一行，坏行永远删不掉（清理方案 P0-18）
        ((try? store?.inkLayers(documentId: documentId)) ?? []).compactMap { row in
            guard let id = UUID(uuidString: row.id) else { DiagLog.ws("[DATA] ⚠️ 图层行的 id 不是 UUID，跳过：\(row.id)"); return nil }
            return InkLayer(id: id, name: row.name, colorKey: row.colorKey, sortOrder: row.sortOrder, visible: row.visible)
        }
    }

    /// 落库/更新一个图层（新建/改名/改色/改可见性/重排序时调用）。
    func saveInkLayer(documentId: String, _ layer: InkLayer) throws {
        try openStore().upsertInkLayer(LibInkLayer(id: layer.id.uuidString, documentId: documentId,
                                                   name: layer.name, colorKey: layer.colorKey,
                                                   sortOrder: layer.sortOrder, visible: layer.visible,
                                                   createdAt: .now))
    }

    /// 删除一个图层（连同其笔迹一起清除时，调用方需先自行删掉引用它的 strokes）。
    func deleteInkLayer(id: UUID, documentId: String) throws {
        try openStore().deleteInkLayer(id: id.uuidString, documentId: documentId)
    }

    // MARK: - 笔记类型持久化（工作区级，meta key=note_types，JSON 数组；通用不落库）

    /// 读取工作区自定义笔记类型（损坏/缺失 → 空数组；「通用」内置兜底不在其中）。
    func noteTypes() -> [NoteType] {
        guard let s = store?.meta("note_types"), let data = s.data(using: .utf8),
              let arr = try? JSONDecoder().decode([NoteType].self, from: data) else { return [] }
        return arr.filter { $0.id != NoteType.generalID }
    }

    /// 整体重写工作区自定义笔记类型（管理面板增删改后调用；自动剔除误混入的通用）。
    func saveNoteTypes(_ types: [NoteType]) {
        let filtered = types.filter { $0.id != NoteType.generalID }
        guard let data = try? JSONEncoder().encode(filtered),
              let s = String(data: data, encoding: .utf8) else { return }
        try? store?.setMeta("note_types", s)
    }

    // MARK: - 文字注解持久化（note kind=0；挂逻辑文档，全版本共用）

    /// 读取某文档已落库的全部文字注解（按页 / 页内位置序），用于重开恢复。
    func textNotes(documentId: String) -> [TextNote] {
        ((try? store?.notes(documentId: documentId, kind: TextNote.noteKind)) ?? [])
            .compactMap(TextNote.init(note:))
            .sorted { $0.page != $1.page ? $0.page < $1.page : $0.anchor.minY < $1.anchor.minY }
    }

    /// 落库/更新一条文字注解（新建或编辑时调用）。
    func saveTextNote(documentId: String, _ note: TextNote) throws {
        let store = try openStore()
        guard let n = note.toNote(documentId: documentId) else { return }
        try store.upsertNote(n)
    }

    /// 删除一条文字注解（note.id == TextNote.id）。
    func deleteTextNote(id: UUID) throws {
        try openStore().deleteNote(id: id.uuidString)
    }

    // MARK: - 文字高亮持久化（note kind=3；挂逻辑文档，全版本共用）

    /// 读取某文档已落库的全部高亮（按页 / 页内位置序），用于重开恢复。
    func highlights(documentId: String) -> [Highlight] {
        ((try? store?.notes(documentId: documentId, kind: Highlight.noteKind)) ?? [])
            .compactMap(Highlight.init(note:))
            .sorted { $0.page != $1.page ? $0.page < $1.page : $0.anchor.minY < $1.anchor.minY }
    }

    /// 落库/更新一条高亮（新建或改色时调用）。
    func saveHighlight(documentId: String, _ h: Highlight) throws {
        let store = try openStore()
        guard let n = h.toNote(documentId: documentId) else { return }
        try store.upsertNote(n)
    }

    /// 删除一条高亮（note.id == Highlight.id）。
    func deleteHighlight(id: UUID) throws {
        try openStore().deleteNote(id: id.uuidString)
    }

    // MARK: - 书签持久化（note kind=5；挂逻辑文档，全版本共用。`REQUIREMENTS.md §1.9`）

    /// 读取某文档已落库的全部书签，**按 `Bookmark.before` 排好**（页 → 页内位置 → 建立时刻）。
    /// 目录合并算法与三端显示都指望这个有序不变量，排序口径只在这里和 `sortBookmarks` 两处。
    func bookmarks(documentId: String) -> [Bookmark] {
        ((try? store?.notes(documentId: documentId, kind: Bookmark.noteKind)) ?? [])
            .compactMap(Bookmark.init(note:))
            .sorted(by: Bookmark.before)
    }

    /// 落库/更新一条书签（新建或改名时调用）。
    func saveBookmark(documentId: String, _ b: Bookmark) throws {
        let store = try openStore()
        guard let n = b.toNote(documentId: documentId) else { return }
        try store.upsertNote(n)
    }

    /// 删除一条书签（note.id == Bookmark.id）。
    func deleteBookmark(id: UUID) throws {
        try openStore().deleteNote(id: id.uuidString)
    }

    // MARK: - 图片笔记（note kind=6）+ 图片本体（image 表 / Images/，`IMAGE-NOTE-PLAN.md`）

    /// 读取某文档已落库的全部图片笔记（按页 / 页内位置序），用于重开恢复。
    func imageNotes(documentId: String) -> [ImageNote] {
        ((try? store?.notes(documentId: documentId, kind: ImageNote.noteKind)) ?? [])
            .compactMap(ImageNote.init(note:))
            .sorted { $0.page != $1.page ? $0.page < $1.page : $0.anchor.minY < $1.anchor.minY }
    }

    /// 落库/更新一条图片笔记。写完对账它指向的那张图：撤销删除把笔记加回来 = 引用回来，
    /// 那张图得当场脱离待删除（方案 §3 触发时机 ③）。
    /// 图片引用对账失败不算这条没写成：打开工作区时会整体再对一遍（`reconcileAndPurgeImages`）。
    func saveImageNote(documentId: String, _ n: ImageNote) throws {
        let store = try openStore()
        guard let row = n.toNote(documentId: documentId) else { return }
        try store.upsertNote(row)
        try? store.reconcileImageOrphans(only: [n.image])
    }

    /// 删除一条图片笔记，并对账它指向的那张图（最后一条引用没了 → 进待删除；对账失败同上）。
    func deleteImageNote(id: UUID, image sha: String) throws {
        let store = try openStore()
        try store.deleteNote(id: id.uuidString)
        try? store.reconcileImageOrphans(only: [sha])
    }

    /// 把一张整理好的图存进工作区（文件 + 行；同图幂等）。
    /// 调用方拿到后再建笔记引用它；此刻它还没有引用，但**不标待删除**——下一次对账（笔记落库时）
    /// 会看到引用。要是调用方建笔记失败了，它就会在下次打开工作区时被标上，30 天后清掉。
    @discardableResult
    func storeImage(_ p: ImageAssets.Prepared) throws -> LibImage {
        let store = try openStore()
        guard let folder else { throw SQLiteError.closed }
        try ImageAssets.write(p, in: folder)
        let im = LibImage(sha256: p.sha256, ext: p.ext, width: p.width, height: p.height,
                          bytes: p.data.count, createdAt: .now, orphanedAt: nil)
        try store.insertImageIfAbsent(im)
        imageInfoCache.removeValue(forKey: p.sha256)   // 之前可能缓存过「没有」
        return try store.image(sha256: p.sha256) ?? im
    }

    func image(sha256: String) -> LibImage? {
        (try? store?.image(sha256: sha256)) ?? nil
    }

    /// 一张图在页面上要用的两样东西：文件路径 + 像素尺寸（气泡按尺寸先占好位，不等解码）。
    /// 行不在或文件不在 → nil（镜像上没带这张图 / 已被清理）。
    /// **带缓存**：页元胞每帧都会问，一帧一次 SQL + 一次 stat 不行。存图/清理/对账时整个清掉。
    func imageInfo(sha256: String) -> (url: URL, size: CGSize)? {
        if let hit = imageInfoCache[sha256] { return hit }
        guard let folder else { return nil }
        var out: (url: URL, size: CGSize)?
        if let im = image(sha256: sha256) {
            let u = ImageAssets.url(in: folder, sha256: im.sha256, ext: im.ext)
            if FileManager.default.fileExists(atPath: u.path) {
                out = (u, CGSize(width: im.width, height: im.height))
            }
        }
        imageInfoCache[sha256] = out
        return out
    }

    /// 图片文件刚到（服务器同步开着时补下载的）：清掉这几张缓存的「没有」，开着的标签里用到它们的图片笔记 / 画板图片重新取（清理方案 P0-34）。
    func imageFilesArrived(_ shas: [String]) {
        guard !shas.isEmpty else { return }
        for s in shas { imageInfoCache.removeValue(forKey: s) }
        let set = Set(shas)
        for tab in openTabs { tab.session.imageFilesArrived(set) }
    }

    func imageStats() -> (total: Int, orphaned: Int, bytes: Int64) {
        store?.imageStats() ?? (0, 0, 0)
    }

    /// 对账全部图片的待删除状态，再清掉到期的（打开工作区时跑一次；镜像合并后也跑）。
    func reconcileAndPurgeImages() {
        guard let store else { return }
        imageInfoCache = [:]
        try? store.reconcileImageOrphans()
        purgeImages(before: Date().addingTimeInterval(-LibraryStore.imagePurgeAfter))
        purgeWebFiles()   // 网页文件：没有网页、也没有回收站条目用着的删掉（`WEB-DOC-PLAN.md §6`）
    }

    /// 设置页「立即清理」：待删除的全部现在就删，不等 30 天。返回删了几张。
    @discardableResult
    func purgeImagesNow() -> Int {
        guard store != nil else { return 0 }
        try? store?.reconcileImageOrphans()
        return purgeImages(before: .distantFuture)
    }

    /// 删 `orphaned_at < before` 的图：先删文件再删行（反过来若中途失败会留一个没有行的文件，永远没人管）。
    ///
    /// 🔴 **回收站护着的图一张都不删**（`BACKUP-PLAN.md §2.6`）：文档一进回收站，它引用的图立刻
    /// 变成孤儿并开始那 30 天的计时；保留期若设成 90 天 / 永不，图片会先一步被清掉，
    /// 再恢复就只剩一个空框。护身符 = 各条目 manifest 里的 `images`，条目一消失护身符也跟着消失。
    @discardableResult
    private func purgeImages(before: Date) -> Int {
        guard let store, let folder else { return 0 }
        var n = 0
        let held = trashHeldImages
        for im in (try? store.purgeableImages(before: before)) ?? [] where !held.contains(im.sha256) {
            ImageAssets.remove(in: folder, sha256: im.sha256, ext: im.ext)
            try? store.deleteImage(sha256: im.sha256)
            imageInfoCache.removeValue(forKey: im.sha256)
            n += 1
        }
        if n > 0 { DiagLog.ws("[IMAGE] 清理待删除图片 \(n) 张") }
        return n
    }

    // MARK: - AI 会话绑定持久化（note kind=1；挂逻辑文档，全版本共用）

    /// 读取某文档已落库的全部 AI 会话绑定（按页 / 页内位置序），用于重开恢复。
    func aiThreads(documentId: String) -> [AIThread] {
        ((try? store?.notes(documentId: documentId, kind: AIThread.noteKind)) ?? [])
            .compactMap(AIThread.init(note:))
            .sorted { $0.page != $1.page ? $0.page < $1.page : $0.createdAt < $1.createdAt }
    }

    /// 落库/更新一条 AI 会话绑定。
    func saveAIThread(documentId: String, _ t: AIThread) throws {
        let store = try openStore()
        guard let n = t.toNote(documentId: documentId) else { return }
        try store.upsertNote(n)
    }

    /// 删除一条 AI 会话绑定（note.id == AIThread.id）。**只解绑，不动平台上那个对话。**
    func deleteAIThread(id: UUID) throws {
        try openStore().deleteNote(id: id.uuidString)
    }
}

/// 一篇文档的文件下落（`WorkspaceManager.fileInfo`）：路径、在不在盘上、是不是工作区里的副本、内容指纹。
struct DocumentFileInfo: Sendable {
    var path: String?
    var exists: Bool
    var inWorkspace: Bool
    var hash: String
}
