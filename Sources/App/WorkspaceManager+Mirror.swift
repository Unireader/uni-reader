import Foundation
import UniCore
import UniStore
import UniSync

/// 离线镜像在**窗口层**的入口（方案 `OFFLINE-MIRROR-PLAN.md`）。
///
/// 真正干活的是存储层的 `MirrorSync`（按两个文件夹做事、各开自己的连接，在后台线程跑）；这一层只在主线程
/// 备好参数（哪边是副本、注册表里的最近列表）、把活交到后台、回来后让界面跟上（清理方案 P0-2）。
/// 提示条与自动推送在 `MirrorMonitor`（一个工作区一个）。
extension WorkspaceManager {

    // MARK: - 我是不是一份镜像

    /// 本工作区是不是离线镜像。
    var isMirror: Bool { store?.meta(MirrorStore.metaMirrorOf) != nil }

    /// 源工作区的 `workspace_id`（**认源盘的唯一判据**）。
    var mirrorSourceId: String? { store?.meta(MirrorStore.metaMirrorOf) }

    /// 「上次见到源盘时它在哪」。只用来说一句人话，**不作判据**。
    var mirrorSourceHint: String { store?.meta(MirrorStore.metaMirrorSourceHint) ?? "" }

    var mirrorLastSyncedAt: String? { store?.meta(MirrorStore.metaMirrorLastSyncedAt) }

    /// 本工作区被借出了几份（源盘侧看）。**是信息不是锁**：只用来显示一行提示。
    var checkouts: [MirrorStore.Checkout] {
        MirrorStore.decodeCheckouts(store?.meta(MirrorStore.metaCheckouts))
    }

    /// 这篇文档在**本机**有没有可打开的文件。
    /// 镜像里没带 PDF 的书就是这一条为假 —— 元数据与笔记都在，只是打不开正文。
    func hasLocalFile(_ documentId: String) -> Bool { currentFilePath(documentId: documentId) != nil }

    // MARK: - 镜像放哪（不让用户挑）

    /// 镜像的固定存放位置：`~/Library/Application Support/UniReader/Mirrors/`。
    ///
    /// **不弹保存面板让用户选位置**——「放哪」这件事没有一个「用户比我们更懂」的答案，反倒全是坑：
    /// 挑回源盘上就等于没离线；挑到 `~/Documents` 或桌面，一旦开着 iCloud「桌面与文稿」，
    /// 几 GB 的镜像会被整份上传，而且系统随时可能把它清成 dataless 占位文件——SQLite 和 PDF
    /// 当场打不开，而这份镜像正是「硬盘不在手上时唯一能读的那份」。应用支持目录不参与任何同步，
    /// 也与 `WorkspaceManager.defaultFolder()`（默认工作区）同一处根。
    ///
    /// 代价是它在 `~/Library` 下、Finder 里默认藏着。补偿两条：建完自动进「最近工作区」
    /// （侧栏一键切过去，用户根本不需要知道路径），面板上再给一个「在 Finder 中显示」。
    /// 这与安卓端 `MirrorBuilder.defaultParent()` 是同一条思路：位置由 App 定，用户只管内容。
    static var mirrorsRoot: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("UniReader/Mirrors", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// 这个工作区的镜像该叫什么、落在哪。重名加序号——本机可能同时镜像着两块盘上的同名工作区。
    static func plannedMirrorURL(name: String) -> URL {
        let base = sanitizedPackageName(name, fallback: "Workspace")
        let root = mirrorsRoot
        let fm = FileManager.default
        for i in 1...99 {
            let leaf = i == 1 ? "\(base).\(packageExtension)" : "\(base) \(i).\(packageExtension)"
            let candidate = root.appendingPathComponent(leaf, isDirectory: true)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return root.appendingPathComponent("\(base) \(UUID().uuidString.prefix(8)).\(packageExtension)",
                                          isDirectory: true)
    }

    /// 本工作区的 id（没有就是还没参与过镜像）。**只读不生成**：建镜像时 `MirrorBuilder` 会补上。
    var workspaceId: String? { store?.workspaceId }

    // MARK: - 建副本

    /// 建副本（拷 PDF 是 GB 级，在后台跑）。`destination` 由 [plannedMirrorURL] 算出、界面上先摆给用户看，不经保存面板挑选。
    /// 建成后挂到这个工作区那条最近记录上（之后源盘不在时由打开链路自动选用，副本不占最近列表的一行）。
    /// 关掉建副本的面板不会中断它：建成了照样挂上，免得留下一份没人认的副本。
    func makeMirror(to destination: URL, documentsWithPDF: Set<String>,
                    progress: (@Sendable (MirrorBuilder.Step, Double) -> Void)? = nil) async throws -> MirrorBuilder.Result {
        guard let folder, !isMirror else { throw MirrorBuilder.Failure.sourceIsMirror }
        let r = try await Task.detached(priority: .userInitiated) {
            try MirrorSync.create(source: folder, destination: destination, documentsWithPDF: documentsWithPDF, progress: progress)
        }.value
        WorkspaceRegistry.shared.setMirror(r.url.path, forSource: folder, id: workspaceId)
        mirrorMonitor.refresh()
        return r
    }

    /// 建副本前的估算（要拷多少、有没有解析不到的；逐本 stat 文件，源盘在 USB 上，放后台）。
    func mirrorEstimate(documentsWithPDF: Set<String>) async -> MirrorBuilder.Estimate? {
        guard let folder else { return nil }
        return await Task.detached(priority: .userInitiated) {
            try? MirrorSync.estimate(source: folder, documentsWithPDF: documentsWithPDF)
        }.value
    }

    /// 忘掉本机那份离线副本（「保留离线副本」开关关掉时走这里）：把源库上对应的那条借出记录抹掉。
    /// 借出记录**是信息不是锁**，但副本都没了还挂着「借出 1 份」，那句话就成了假话。
    /// 文件删除不在这里做（几 GB 的 `removeItem`），调用方扔到后台。
    func forgetMirror(at mirror: URL) {
        mirrorMonitor.mirrorDropped()
        guard let mirrorId = LibraryStore.peekIdentity(folder: mirror)?.mirrorId, let store else { return }
        let left = checkouts.filter { $0.mirrorId != mirrorId }
        try? store.setMeta(MirrorStore.metaCheckouts, MirrorStore.encodeCheckouts(left))
    }

    // MARK: - 找源盘

    /// 找本副本的源工作区。**判据是 `workspace_id`，不是路径也不是名字**：路径换台机器 / 换挂载点必变，名字会被改，
    /// 而且盘上可能同时躺着源和另一份同名副本。候选 = 最近工作区 + 已挂载卷根下一层的 `.unrd`（够用；深扫留给用户手指）。
    static func findMirrorSource(id: String) async -> URL? {
        let recents = WorkspaceRegistry.shared.recents.map { URL(fileURLWithPath: $0.sourcePath) }
        return await Task.detached(priority: .userInitiated) {
            MirrorSync.findSource(id: id, candidates: candidateWorkspaces(recents: recents))
        }.value
    }

    private nonisolated static func candidateWorkspaces(recents: [URL]) -> [URL] {
        var out = recents
        let fm = FileManager.default
        let vols = fm.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        for vol in vols {
            let kids = (try? fm.contentsOfDirectory(at: vol, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            out += kids.filter { $0.pathExtension == WorkspaceManager.packageExtension }
        }
        // 去重，保持最近列表在前（最可能是那一个）
        var seen = Set<String>()
        return out.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    // MARK: - 干跑 / 合并（哪边发起都一样：副本那一侧永远是 `mirror`）

    /// 本工作区和 [other] 谁是副本谁是源（`sync_base` 只在副本库里，干跑与合并都按这个角色算）。
    private func mirrorRoles(with other: URL) throws -> (mirror: URL, source: URL) {
        guard let folder else { throw MirrorSync.Failure.wrongRoles }
        return isMirror ? (folder, other) : (other, folder)
    }

    /// 干跑：算出「按下同步会发生什么」。**一个字都不写**（方案 §8.3 第 3 步）。
    func mirrorDryRun(with other: URL) async throws -> MirrorSync.DryRun {
        let (mirror, source) = try mirrorRoles(with: other)
        return try await Task.detached(priority: .userInitiated) {
            try MirrorSync.dryRun(mirror: mirror, source: source)
        }.value
    }

    /// 应用一次合并（M5）。[plan] 就是干跑给用户看的那一份（`MirrorSync.apply` 不重算）。
    func mirrorApply(with other: URL, plan: MirrorDiff.Plan,
                     progress: (@Sendable (MirrorApply.Step, Double) -> Void)? = nil) async throws -> MirrorApply.Result {
        let (mirror, source) = try mirrorRoles(with: other)
        let before = store.map(Self.progressSnapshot) ?? [:]   // 进度排查：合并会整行 upsert `document`，读到哪也在里面
        let r = try await Task.detached(priority: .userInitiated) {
            try MirrorSync.apply(plan: plan, mirror: mirror, source: source, progress: progress)
        }.value
        if let store { Self.logProgressChanges(before, store, side: isMirror ? "本工作区（副本）" : "本工作区（源）") }
        afterMirrorMerge(with: other, plan: plan)
        return r
    }

    /// 合并写过两边的库之后：本工作区和对面（若也在本进程开着）各按**写进自己库里的那些行**跟上——同服务器同步拉到行之后
    /// 那一套 `applyRemoteRows`：列表重读、开着的文档 / 画板按库重读（清理方案 P0-44：原来只刷新列表，开着的文档里
    /// 合并删掉的批注还显示着、一改又被对账写回库）。图片引用另外对账一遍。
    func afterMirrorMerge(with other: URL, plan: MirrorDiff.Plan) {
        let mine: MirrorDiff.Side = isMirror ? .mirror : .source
        let theirs: MirrorDiff.Side = mine == .mirror ? .source : .mirror
        let opened = WorkspaceRegistry.shared.openManager(at: other)
        for (w, side) in [(self, mine), (opened, theirs)] {
            guard let w, w.store != nil else { continue }
            w.applyRemoteRows(Self.changedRows(plan.changes(to: side)))
            w.reconcileAndPurgeImages()      // 合并后图片的引用可能变了：对账 + 清缓存（`imageInfo`）
        }
    }

    /// 合并写进一边库里的行，换成「库里这些行变了」的形态（`applyRemoteRows` 收的，服务器拉取也是它）。
    static func changedRows(_ changes: [MirrorDiff.Change]) -> [SyncWire.PulledRow] {
        changes.map { c in
            SyncWire.PulledRow(table: c.table, rowId: c.rowId, rev: 0, deleted: c.op == .delete,
                               row: c.row.map(SyncWire.row(fromSQLite:)))
        }
    }

    // MARK: - 进度排查（`DiagLog.progress`，默认关）

    /// 合并前后各拍一次「每篇读到哪」。离线镜像的 `document` 行是**整行 upsert**（见 `MirrorApply.write`），
    /// 所以另一侧（安卓 / 另一台机器）读到的位置会连同笔记一起合并回来——「进度跑到不知道什么地方」
    /// 如果是这么来的，就只会在这里留下痕迹，其余所有打点都看不见。
    static func progressSnapshot(_ store: LibraryStore) -> [String: (Int, Double, String)] {
        guard DiagLog.progressEnabled, let docs = try? store.allDocuments() else { return [:] }
        var m: [String: (Int, Double, String)] = [:]
        for d in docs { m[d.id] = (d.readPage, d.readFrac, d.title) }
        return m
    }

    static func logProgressChanges(_ before: [String: (Int, Double, String)],
                                   _ store: LibraryStore, side: String) {
        guard DiagLog.progressEnabled, !before.isEmpty else { return }
        let after = progressSnapshot(store)
        for (id, now) in after {
            guard let was = before[id] else { continue }
            guard was.0 != now.0 || abs(was.1 - now.1) > 0.0005 else { continue }
            DiagLog.progress("镜像合并改写进度 \(side) "
                + "\(DiagLog.pos(was.0, was.1)) → \(DiagLog.pos(now.0, now.1)) "
                + DiagLog.doc(id, now.2))
        }
    }
}
