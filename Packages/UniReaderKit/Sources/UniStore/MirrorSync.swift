import Foundation

/// 离线副本（`OFFLINE-MIRROR-PLAN.md`）的几件事，按**两个工作区文件夹**来做：建副本、估算、干跑、合并、自动推送、找源盘。
///
/// 每件事给要碰的库各开**自己的连接**、做完关掉（清理方案 P0-2）：不碰 App 的工作区实例、不碰界面，在后台线程调。
/// 开着的那个工作区界面那条连接不被占着——合并写库每边一个事务，界面只在提交那一下等写锁（`SQLiteDB` 的规矩）。
/// 干跑与合并里「副本」那一侧永远是 `mirror`（`sync_base` 只在副本库里），谁发起的都一样。
public enum MirrorSync {
    /// 干跑的产物：计划 + 报告要用的两张名字表。
    /// `titles` 是 `documentId → 书名`；`hashTitles` 是 `content_hash → 书名`，只有 OCR
    /// 那条明细用得上（`ocr_page` 按内容 hash 缓存，不知道自己属于哪篇文档）。
    public struct DryRun {
        public var plan: MirrorDiff.Plan
        public var titles: [String: String]
        public var hashTitles: [String: String]
    }

    public enum Failure: LocalizedError {
        /// 文件夹里没有工作区的库（盘拔了、路径不对）。不能顺手建一个空库：那会被当成「对面全删了」。
        case notAWorkspace(URL)
        /// 副本那一侧其实不是副本，或者源那一侧其实是副本。
        case wrongRoles

        public var errorDescription: String? {
            switch self {
            case .notAWorkspace(let url):
                return String(format: NSLocalizedString("“%@” isn’t a UniReader workspace.", comment: ""),
                              url.lastPathComponent)
            case .wrongRoles:
                return NSLocalizedString("These two workspaces aren’t a source and its offline copy.", comment: "")
            }
        }
    }

    /// 与 `WorkspaceManager.resolvedPath` 同口径：工作区内 / 同卷相对 → 拼工作区目录；否则是绝对路径。
    public static func resolver(folder: URL) -> (LibLocation) -> String? {
        { loc in (loc.inWorkspace || loc.isRelative) ? folder.appendingPathComponent(loc.path).path : loc.path }
    }

    /// 打开一个**已有**的工作区库（自己的连接，用完调用方 `close()`）。
    static func open(_ folder: URL) throws -> LibraryStore {
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("UniReader/library.sqlite").path) else {
            throw Failure.notAWorkspace(folder)
        }
        return try LibraryStore(workspaceFolder: folder)
    }

    /// 用两边的库做一件事，做完都关掉。
    static func withPair<T>(mirror: URL, source: URL, _ body: (_ mirror: LibraryStore, _ source: LibraryStore) throws -> T) throws -> T {
        let m = try open(mirror)
        defer { m.close() }
        let s = try open(source)
        defer { s.close() }
        guard m.meta(MirrorStore.metaMirrorOf) != nil, s.meta(MirrorStore.metaMirrorOf) == nil else { throw Failure.wrongRoles }
        return try body(m, s)
    }

    // MARK: - 建副本

    /// 建副本前的估算（要拷多少、有没有解析不到的）。
    public static func estimate(source: URL, documentsWithPDF: Set<String>) throws -> MirrorBuilder.Estimate {
        let store = try open(source)
        defer { store.close() }
        return MirrorBuilder.estimate(source: source, store: store, plan: .init(documentsWithPDF: documentsWithPDF),
                                      resolve: resolver(folder: source))
    }

    /// 在 [destination]（尚不存在的 `.unrd` 路径）建副本。拷 PDF 是 GB 级。
    public static func create(source: URL, destination: URL, documentsWithPDF: Set<String>,
                              progress: ((MirrorBuilder.Step, Double) -> Void)? = nil) throws -> MirrorBuilder.Result {
        let store = try open(source)
        defer { store.close() }
        return try MirrorBuilder.create(source: source, store: store, destination: destination,
                                        plan: .init(documentsWithPDF: documentsWithPDF, sourceHint: source.path),
                                        resolve: resolver(folder: source), progress: progress)
    }

    // MARK: - 干跑 / 合并

    /// 干跑：算出「按下同步会发生什么」。**一个字都不写**（方案 §8.3 第 3 步）。
    public static func dryRun(mirror: URL, source: URL) throws -> DryRun {
        try withPair(mirror: mirror, source: source) { m, s in
            let mine = try m.mirrorSnapshot(), theirs = try s.mirrorSnapshot()
            let plan = MirrorDiff.compute(base: try m.syncBase(), mine: mine, theirs: theirs,
                                          mineOCR: try m.mirrorOCRKeys(), theirsOCR: try s.mirrorOCRKeys(),
                                          mineImages: try m.mirrorImageKeys(), theirsImages: try s.mirrorImageKeys(),
                                          mineAlign: try m.mirrorAlignStamps(), theirsAlign: try s.mirrorAlignStamps())
            return DryRun(plan: plan, titles: MirrorStore.titles(mine: mine, theirs: theirs),
                          hashTitles: MirrorStore.ocrTitles(mine: mine, theirs: theirs))
        }
    }

    /// 应用一次合并。[plan] 就是**干跑给用户看的那一份**，不在这里重算——重算就意味着
    /// 「用户看到的」和「实际做的」可能不是同一件事，而这一步会大批量改用户数据。
    public static func apply(plan: MirrorDiff.Plan, mirror: URL, source: URL,
                             progress: ((MirrorApply.Step, Double) -> Void)? = nil) throws -> MirrorApply.Result {
        try withPair(mirror: mirror, source: source) { m, s in
            try MirrorApply.apply(plan: plan, mirrorFolder: mirror, mirrorStore: m, sourceFolder: source, sourceStore: s,
                                  resolveMirror: resolver(folder: mirror), resolveSource: resolver(folder: source),
                                  progress: progress)
        }
    }

    /// 源 → 副本自动、静默（用户 2026-09-01 拍板：**源→副本自动静默，副本→源必须人工确认**）。
    ///
    /// 只在整份 plan **全是「推给副本」且零冲突**时才动手，理由见 `MirrorDiff.Plan.isCleanPushToMirror`
    /// ——一句话：只应用一半会让收尾的基线重算抹掉另一半的证据，下一轮就变成静默删数据。
    /// 返回推了的话推的是哪份计划（开着的副本要按它让界面跟上）、还剩多少条要人工确认（副本 → 源那个方向）。
    /// 失败抛出：调用方记日志、下次再来（合并本身可重入）。
    public static func autoPush(source: URL, mirror: URL) throws -> (applied: MirrorDiff.Plan?, pendingToSource: Int) {
        let plan = try dryRun(mirror: mirror, source: source).plan
        guard plan.isCleanPushToMirror else { return (nil, plan.pendingToSource) }
        _ = try apply(plan: plan, mirror: mirror, source: source)
        return (plan, 0)
    }

    // MARK: - 找副本 / 找源盘（判据都是 `workspace_id`，不是路径也不是名字）

    /// [root] 下这个工作区的副本（拦住「已经有一份了还闷头再建一份」：两份各带自己的基线，谁也说不清哪份是全的）。
    public static func existingMirror(of workspaceId: String, in root: URL) -> URL? {
        let kids = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                                 options: [.skipsHiddenFiles])) ?? []
        return kids.first { url in
            url.pathExtension == "unrd" && LibraryStore.peekIdentity(folder: url).map { $0.mirrorOf == workspaceId } == true
        }
    }

    /// 在候选目录里找出本副本的源工作区：`workspace_id` 相同、自己不是副本（副本也带着源的 `workspace_id`）。
    public static func findSource(id: String, candidates: [URL]) -> URL? {
        candidates.first { url in
            guard let who = LibraryStore.peekIdentity(folder: url) else { return false }
            return who.id == id && who.mirrorOf == nil
        }
    }
}
