import Foundation

/// 建离线镜像：把一个工作区整份复制到本机（方案 `OFFLINE-MIRROR-PLAN.md` §8.1）。
///
/// **库全量、PDF 选择性**（§7）：平板/本机装不下一块几十 GB 的硬盘，但 `library.sqlite` 只有几十 MB。
/// 于是镜像里**所有书都看得见、所有笔记都在**，只是部分书没带 PDF，打开时提示「插回硬盘再看」。
/// 这条取舍还让 diff 完全不受「带没带文件」影响 —— 基线永远是整库的。
///
/// 本类只做文件与库的事，不碰 UI；源库经调用方传进来的 `LibraryStore` 实例（App 里由 `MirrorSync.create` 给它开自己的连接）。
/// **在后台线程调用**：拷 PDF 是 GB 级、慢卷上建库是秒级。
public enum MirrorBuilder {

    // MARK: - 计划与结果

    public struct Plan {
        /// 要**带 PDF** 的文档 id。不在其中的书仍然进镜像（元数据、笔记齐全），只是打不开正文。
        public var documentsWithPDF: Set<String>
        /// 建镜像时顺手记下的源盘位置，只为将来给一句「把那块盘插上」的人话提示（§5.3）。
        public var sourceHint: String = ""

        public init(documentsWithPDF: Set<String>, sourceHint: String = "") {
            self.documentsWithPDF = documentsWithPDF
            self.sourceHint = sourceHint
        }
    }

    public struct Estimate {
        public var files: Int
        public var bytes: Int64
        /// 勾了但当下解析不到文件的文档（源盘没插全、外部文件被挪走…）。**必须报出来**：
        /// 静默跳过的话用户会以为带上了，等硬盘不在手上时才发现打不开。
        public var unresolved: [String]
    }

    public struct Result {
        public var url: URL
        public var mirrorId: String
        public var copiedFiles: Int
        var copiedBytes: Int64
        var internalized: Int      // 外部文件被拷进镜像 PDFs/ 的条数
        public var baseRows: Int          // sync_base 记下的行数
        public var unresolved: [String]
        var copiedImages: Int = 0  // 带过去的图片本体张数（`Images/`）
    }

    /// 建不成的原因。只给结构化结果，说给人听的话在 App 那一侧拼（`UniCore` 里的 `LocalizedError` 扩展，清理方案 P0-46：
    /// Store 层与服务器共用，不写死某一种语言）。
    public enum Failure: Error, Equatable {
        case destinationExists(String)
        case sourceIsMirror
        case notEnoughSpace(need: Int64, free: Int64)
    }

    /// 建副本走到了哪一步（进度条上方那一行由 App 按它拼，`UniCore` 的 `MirrorBuilder.Step.text`）。
    public enum Step: Equatable, Sendable {
        case preparing, copyingLibrary, copyingFiles, copyingImages, writingBaseline, done
    }

    // MARK: - 估算

    /// 算这份计划要拷多少文件、多少字节。**拷之前必须先算**——内部存储写满会连累整个系统。
    public static func estimate(source: URL, store: LibraryStore, plan: Plan,
                         resolve: (LibLocation) -> String?) -> Estimate {
        var files = 0, bytes: Int64 = 0
        var unresolved: [String] = []
        // 库本身（VACUUM INTO 后通常更小，按原大小算即多留一点余量）
        bytes += WorkspaceCopy.fileSize(store.fileURL.path)
        // 图片本体全部带上（`IMAGE-NOTE-PLAN.md §7`：小文件、不做选择性）
        for im in WorkspaceCopy.imagesToCopy(store: store, folder: source) {
            files += 1
            bytes += Int64(im.bytes)
        }
        // 网页文件同图片：全部带上（`WEB-DOC-PLAN.md §4`）
        for sha in WorkspaceCopy.webFilesToCopy(store: store, folder: source) {
            files += 1
            bytes += WorkspaceCopy.fileSize(WebAssets.url(in: source, sha256: sha).path)
        }
        for docId in plan.documentsWithPDF.sorted() {
            guard let (path, _) = pickSource(store: store, documentId: docId, resolve: resolve) else {
                unresolved.append(docId)
                continue
            }
            files += 1
            bytes += WorkspaceCopy.fileSize(path)
        }
        return Estimate(files: files, bytes: bytes, unresolved: unresolved)
    }

    // MARK: - 建镜像

    /// 在 [destination]（一个尚不存在的 `.unrd` 路径）建出镜像。
    ///
    /// 失败会**连整个新建的文件夹一起清掉**：留半个骨架在那儿，下次扫描会把它列出来、
    /// 点开又说「这里没有 library.sqlite」，比没建成难查得多（同 `Workspace.create` 的口径）。
    @discardableResult
    public static func create(source: URL,
                       store: LibraryStore,
                       destination: URL,
                       plan: Plan,
                       resolve: (LibLocation) -> String?,
                       progress: ((Step, Double) -> Void)? = nil) throws -> Result {
        let fm = FileManager.default
        guard store.meta(MirrorStore.metaMirrorOf) == nil else { throw Failure.sourceIsMirror }
        guard !fm.fileExists(atPath: destination.path) else {
            throw Failure.destinationExists(destination.lastPathComponent)
        }

        // 空间：拿目标卷的可用容量比，留 5% 余量
        let est = estimate(source: source, store: store, plan: plan, resolve: resolve)
        let need = Int64(Double(est.bytes) * 1.05)
        if let free = WorkspaceCopy.availableCapacity(destination.deletingLastPathComponent()), free < need {
            throw Failure.notEnoughSpace(need: need, free: free)
        }

        // 源库的 id 要在拷贝**之前**就位：镜像靠它认源盘，而它是从源库拷过去的
        let sourceId = try store.ensureWorkspaceId()
        let noteCount = store.noteCount()

        var created = false
        do {
            progress?(.preparing, 0)
            try fm.createDirectory(at: destination.appendingPathComponent("UniReader", isDirectory: true),
                                   withIntermediateDirectories: true)
            created = true
            try fm.createDirectory(at: destination.appendingPathComponent("PDFs", isDirectory: true),
                                   withIntermediateDirectories: true)

            // ① 一致快照 + ② 镜像库自己的连接（`WorkspaceCopy.snapshotLibrary`）
            progress?(.copyingLibrary, 0.05)
            let mdb = try WorkspaceCopy.snapshotLibrary(store, to: destination.appendingPathComponent("UniReader/library.sqlite"))
            defer { mdb.close() }

            // ③ 拷 PDF + 内化外部文件
            let pdfs = try copyPDFs(store: store, plan: plan, into: destination, mirrorDB: mdb, resolve: resolve, progress: progress)
            var copiedBytes = pdfs.bytes

            // ③.5 图片本体与网页文件：表已随 VACUUM 整份过去，文件按表里的行拷（`WorkspaceCopy.copyAssets`）
            progress?(.copyingImages, 0.9)
            let assets = try WorkspaceCopy.copyAssets(of: store, from: source, to: destination)
            let copiedImages = assets.images
            copiedBytes += assets.bytes

            // ④ 血缘 meta
            progress?(.writingBaseline, 0.92)
            let mirrorId = try writeLineage(mdb, sourceId: sourceId, sourceHint: plan.sourceHint)

            // ⑤ 基线。必须在上面所有写入**之后**——虽然 mirror_* 都不在同步白名单里，
            // 但顺序写反了就得靠"它恰好不影响"来解释，不如一律最后算。
            let baseRows = try MirrorStore.rebuildSyncBase(mdb)

            // ⑥ 源库记一笔借出（信息不是锁，§5.2）
            try recordCheckout(store, mirrorId: mirrorId, noteCount: noteCount)

            progress?(.done, 1)
            return Result(url: destination, mirrorId: mirrorId, copiedFiles: pdfs.copied,
                          copiedBytes: copiedBytes, internalized: pdfs.internalized,
                          baseRows: baseRows, unresolved: est.unresolved, copiedImages: copiedImages)
        } catch {
            if created { try? fm.removeItem(at: destination) }
            throw error
        }
    }

    /// 拷计划里的 PDF：工作区内的副本**保持同一条相对路径**拷过去（镜像库里那行 location 原样有效）；
    /// 外部文件内化到 `PDFs/<uuid>.pdf`，并在镜像库里补一条工作区内 location。返回拷了几个、多少字节、内化了几个。
    private static func copyPDFs(store: LibraryStore, plan: Plan, into destination: URL, mirrorDB mdb: SQLiteDB,
                                 resolve: (LibLocation) -> String?, progress: ((Step, Double) -> Void)?) throws
        -> (copied: Int, bytes: Int64, internalized: Int) {
        let fm = FileManager.default
        var copied = 0, copiedBytes: Int64 = 0, internalized = 0
        let targets = plan.documentsWithPDF.sorted()
        for (i, docId) in targets.enumerated() {
            progress?(.copyingFiles, 0.1 + 0.8 * Double(i) / Double(max(targets.count, 1)))
            guard let (path, loc) = pickSource(store: store, documentId: docId, resolve: resolve) else { continue }
            // 工作区内的副本：**保持同一条相对路径**拷过去，镜像库里那行 location 原样就有效，
            // 一个字都不用改。外部文件才需要内化。
            let rel = loc.inWorkspace ? loc.path : "PDFs/\(UUID().uuidString).pdf"
            let dst = destination.appendingPathComponent(rel)
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try copyAtomically(from: path, to: dst)
            copied += 1
            copiedBytes += WorkspaceCopy.fileSize(dst.path)
            if !loc.inWorkspace {
                // 内化：在**镜像库**里补一条工作区内 location。原来那条外部路径的行留着不动——
                // 它在镜像上解析不到只是灰一档，而 location 本就不参与同步（方案 §4），
                // 删它既没收益又是破坏性操作。
                try LibraryStore.insertLocation(mdb, variantId: loc.variantId, path: rel, inWorkspace: true, isRelative: false,
                                                validatedAt: .now)
                internalized += 1
            }
        }
        return (copied, copiedBytes, internalized)
    }

    /// 血缘 meta。**镜像必须换一个自己的 workspace_id**：VACUUM 出来的副本原样带着源库的 id，
    /// 不换的话「扫一圈盘按 workspace_id 找源」会把镜像自己也认成源。返回镜像 id。
    private static func writeLineage(_ mdb: SQLiteDB, sourceId: String, sourceHint: String) throws -> String {
        let mirrorId = UUID().uuidString
        for (k, v) in [
            ("workspace_id", UUID().uuidString),
            (MirrorStore.metaMirrorOf, sourceId),
            (MirrorStore.metaMirrorId, mirrorId),
            (MirrorStore.metaMirrorCreatedAt, ISO.string(.now)),
            (MirrorStore.metaMirrorSourceHint, sourceHint),
        ] {
            try mdb.setMetaValue(k, v)
        }
        // 「本机开着哪几篇」（`open_documents`，v0.3.44 及之前写的，老库里可能还有）是源设备的状态，别带进副本
        try mdb.run("DELETE FROM meta WHERE key IN ('open_documents','offline_checkouts')")
        return mirrorId
    }

    /// 源库记一笔借出（信息不是锁，§5.2）。
    private static func recordCheckout(_ store: LibraryStore, mirrorId: String, noteCount: Int) throws {
        let list = MirrorStore.decodeCheckouts(store.meta(MirrorStore.metaCheckouts))
        let c = MirrorStore.Checkout(mirrorId: mirrorId,
                                     deviceId: MirrorStore.deviceId,
                                     deviceName: MirrorStore.deviceName,
                                     takenAt: ISO.string(.now),
                                     lastSyncedAt: nil,
                                     noteCount: noteCount)
        try store.setMeta(MirrorStore.metaCheckouts,
                          MirrorStore.encodeCheckouts(MirrorStore.upsertCheckout(list, c)))
    }

    // MARK: - 内部

    /// 挑一条能打开的 location：**工作区内的优先**（那条随文件夹走、最稳），其次外部。
    static func pickSource(store: LibraryStore, documentId: String,
                           resolve: (LibLocation) -> String?) -> (path: String, loc: LibLocation)? {
        let locs = (try? store.locations(documentId: documentId)) ?? []
        for loc in locs.sorted(by: { $0.inWorkspace && !$1.inWorkspace }) {
            if let p = resolve(loc), FileManager.default.fileExists(atPath: p) { return (p, loc) }
        }
        return nil
    }

    /// 先写临时名再原子 rename。中途拔盘/断电只会留一个 `.part`，不会留一个**看着是好的、
    /// 其实只拷了一半**的 PDF —— 后者要等用户翻到那一页才发现。
    private static func copyAtomically(from: String, to: URL) throws {
        let fm = FileManager.default
        let tmp = to.deletingLastPathComponent()
            .appendingPathComponent(".\(to.lastPathComponent).part")
        try? fm.removeItem(at: tmp)
        try fm.copyItem(at: URL(fileURLWithPath: from), to: tmp)
        try? fm.removeItem(at: to)
        try fm.moveItem(at: tmp, to: to)
    }


}
