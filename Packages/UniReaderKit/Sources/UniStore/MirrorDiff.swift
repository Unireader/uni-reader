import Foundation

/// 离线镜像的**三方合并**：算出「哪些行要写进源盘、哪些要拉回镜像、哪些冲突」。
/// 方案 `OFFLINE-MIRROR-PLAN.md` §3.1 的判定表 + §6 的冲突规则。
///
/// 🔴 **本文件只算不写。** 应用合并是 M5 的事（单事务 + 合并前备份源库）。
/// 分开的理由不是洁癖：干跑预览是这个功能唯一的安全闸，它必须能在**完全不碰任何库**的前提下
/// 跑出完整结论给用户看。算和写混在一起，预览就永远只是"大概会这样"。
///
/// 🔴 跨端契约：与安卓 `local/mirror/MirrorDiff.kt` 是同一套判定，改一边必须同步另一边。
/// 判错一格的后果不是"某个功能不好用"，是**静默丢笔迹**。
public enum MirrorDiff {

    // MARK: - 输入

    /// 一侧的全部行：`表名 → (row_id → 行)`。
    public typealias Snapshot = [String: [String: [String: Any]]]

    /// 基线：`表名 → (row_id → fp)`（镜像库的 `sync_base`）。
    public typealias Base = [String: [String: String]]

    // MARK: - 输出

    /// 这条改动要落到哪一边。
    public enum Side: String { case source, mirror }

    public enum Op: String { case upsert, delete }

    /// 为什么产生这条改动 —— 给报告用，也让「为什么它要删我的东西」永远答得上来。
    public enum Reason: String {
        case mirrorAdded, mirrorDeleted, mirrorModified   // 镜像侧的动作，落到源盘
        case sourceAdded, sourceDeleted, sourceModified   // 源盘侧的动作，落到镜像
        case conflictNewer      // 两端都改 → 按 lww 取新的
        case conflictKeptSource // 两端都改但表没有时间戳列 → 保留源盘
        case conflictKeptEdit   // 一端删一端改 → 保留"改"（不丢数据优先）
        case conflictMerged     // 两端都改、能逐项合并（目前只有 `meta.note_sources`）→ 两边都写成合并后的那份
    }

    public struct Change {
        public var table: String
        public var rowId: String
        public var op: Op
        public var side: Side
        public var reason: Reason
        /// upsert 时要写入的整行；delete 时为 nil。
        public var row: [String: Any]?
        /// 这行属于哪篇文档、`note` 的话是哪一类（kind）。**删除也带**——报告要说
        /// 「《高等数学》的一条笔迹」，而删除那条 `row` 是 nil，事后就查不出来了。
        public var docId: String?
        public var kind: Int?
        public var page: Int?
    }

    public enum ConflictKind: String {
        case bothModified   // 两端都改了同一行
        case deleteVsEdit   // 一端删了、另一端改了
        case bothAdded      // 两端各自新建了同一个 id 的行（UUID 表几乎不可能，`meta` 会）
    }

    public struct Conflict {
        public var table: String
        public var rowId: String
        public var kind: ConflictKind
        public var kept: Side
        /// 人话说明（报告直接用）。
        public var note: String
    }

    /// `ocr_page` 的一行的键。**这张表不走上面那套 `Change`**：它是三列复合主键
    /// （`content_hash,page,provider`）、没有 `document_id`，而 `Change`/`sync_base` 那套
    /// 从头到尾假设「单列 TEXT 主键」。方案 §4 给它定的是另一条通道：纯 additive、
    /// 双向 `INSERT OR IGNORE`、不进基线。
    ///
    /// 🔴 跨端契约：与安卓 `local/mirror/MirrorDiff.kt` 的 `OcrKey` 是同一个东西。
    public struct OCRKey: Hashable, Comparable {
        public var contentHash: String
        public var page: Int
        public var provider: String

        public static func < (a: OCRKey, b: OCRKey) -> Bool {
            (a.contentHash, a.page, a.provider) < (b.contentHash, b.page, b.provider)
        }

        public init(contentHash: String, page: Int, provider: String) {
            self.contentHash = contentHash
            self.page = page
            self.provider = provider
        }
    }

    public struct Plan {
        public var changes: [Change] = []
        public var conflicts: [Conflict] = []
        /// OCR 缓存里**对面缺的那些页**（方案 §4：纯 additive，只补不删、不覆盖）。
        ///
        /// 只带键不带 payload：干跑要在「一个字都不写」的前提下跑完，而整库的 OCR JSON 是几百 MB
        /// 级的——把它们读进内存只为数个数，预览本身就成了卡顿源。payload 到 `MirrorApply` 那一步
        /// 再按键逐页取。
        public var ocrToSource: [OCRKey] = []
        public var ocrToMirror: [OCRKey] = []
        /// 图片本体（`image` 表 + `Images/` 文件，`IMAGE-NOTE-PLAN.md §7`）里**对面缺的那些**（sha256）：
        /// 与 OCR 同一条纯 additive 通道——补行（`INSERT OR IGNORE`，`orphaned_at` 原样带过去）+ 拷文件，
        /// 不删不改、不进基线。「缺」= 对面没有这一行、**或**有行但文件不在（见 `MirrorStore.imageKeys`）。
        public var imagesToSource: [String] = []
        public var imagesToMirror: [String] = []
        /// 扫描页对齐参数（`page_align`，`SCAN-ALIGN-PLAN.md §5`）要整行覆盖到对面的那些（content_hash）：
        /// 按内容 hash 对，一侧缺 → 补；两侧 `updated_at` 不同 → 较新的覆盖较旧的。不进基线、删除不传播。
        /// ⚠️ 与 OCR / 图片不同，它**改的是用户设置**（开关）而且决定页面坐标，所以写入硬盘那个方向
        /// 与普通改动一样**要人工确认**（计入 `pendingToSource`、挡 `isCleanPushToMirror`）。
        public var alignToSource: [String] = []
        public var alignToMirror: [String] = []
        /// `document.last_opened_at` **不在指纹里**（方案 §4：进了指纹「翻开过」就把整行标记成改过），
        /// 所以 diff 看不见它 —— 这里单独算出「两边取较大的那个」，`docId → ISO`。
        ///
        /// 放在 Plan 里而不是留给 M5 自己记：一条不在主流程里的规则，交代在文档里迟早被漏掉。
        public var lastOpenedMerges: [String: String] = [:]

        /// 「两端都翻过、但**只差读到哪儿**」的文档 id。照常写（按 `last_opened_at` 取最近读过的
        /// 那次），但**不进 `conflicts`** —— 那不是要用户裁决的事，报出去只是噪音。
        public var progressMerges: Set<String> = []

        public var isEmpty: Bool {
            changes.isEmpty && lastOpenedMerges.isEmpty && ocrToSource.isEmpty && ocrToMirror.isEmpty
                && imagesToSource.isEmpty && imagesToMirror.isEmpty
                && alignToSource.isEmpty && alignToMirror.isEmpty
        }

        /// 这份 plan 能不能**自动静默地**从源盘推给副本（用户 2026-09-01 拍板的方向不对称：
        /// 源→副本自动，副本→源必须人工确认）。
        ///
        /// 🔴 门槛是「整份都是推给副本、且零冲突」，不是「把推给副本的那些挑出来应用」。
        /// 因为 `MirrorApply` 收尾会 `rebuildSyncBase()`，而基线是**按副本当前状态**重算的：
        /// 只应用一半就重算，等于把没应用的那半的证据抹掉 —— 副本上你自己加的那条
        /// （本来等着推给源盘）会在下一轮被判成「源盘删了它」，然后**静默从副本删掉**。
        /// 所以副本只要有任何自己的改动、或有任何冲突，就一律不自动动手。
        ///
        /// ⚠️ **OCR 缓存刻意不参与这道门槛**（既不挡自动推送，也算进"有东西可推"）：它是
        /// `INSERT OR IGNORE` 的派生缓存 —— 不覆盖、不删除任何东西，也不进 `sync_base`，
        /// 所以上面那条「只应用一半就重算基线会抹掉证据」对它根本不成立。挡住它的唯一效果
        /// 是让"算过一次的页还要再花一次 API 钱"，那正是这张表存在的理由。
        /// 图片本体与 OCR 同一口径（同样是只增不改不删的 additive 通道）。
        public var isCleanPushToMirror: Bool {
            !(changes.isEmpty && ocrToSource.isEmpty && ocrToMirror.isEmpty
              && imagesToSource.isEmpty && imagesToMirror.isEmpty && alignToMirror.isEmpty)
                && conflicts.isEmpty && changes.allSatisfy { $0.side == .mirror } && alignToSource.isEmpty
        }

        /// 待人工确认的条数（副本 → 源盘那个方向）。提示条报的就是它。
        public var pendingToSource: Int { changes.lazy.filter { $0.side == .source }.count + alignToSource.count }

        public func changes(to side: Side) -> [Change] { changes.filter { $0.side == side } }

        public func count(_ side: Side, _ op: Op) -> Int {
            changes.lazy.filter { $0.side == side && $0.op == op }.count
        }
    }

    // MARK: - 判定

    /// 一侧的某一行相对基线处于什么状态。
    public enum RowState { case added, deleted, unchanged, modified, absent }

    /// `page_align` 那条通道（`SCAN-ALIGN-PLAN.md §5`）：纯函数，两侧 `content_hash → updated_at`。
    /// 🔴 跨端契约：与安卓 `local/mirror/MirrorDiff.kt` 的同名规则一致。
    public static func alignPlan(mine: [String: String], theirs: [String: String]) -> (toSource: [String], toMirror: [String]) {
        var toSource: [String] = [], toMirror: [String] = []
        for (hash, m) in mine {
            if let t = theirs[hash] {
                if m > t { toSource.append(hash) } else if t > m { toMirror.append(hash) }
            } else {
                toSource.append(hash)
            }
        }
        for hash in theirs.keys where mine[hash] == nil { toMirror.append(hash) }
        return (toSource.sorted(), toMirror.sorted())
    }

    public static func state(base: String?, now: String?) -> RowState {
        switch (base, now) {
        case (nil, nil): return .absent
        case (nil, _): return .added
        case (_, nil): return .deleted
        case (let b?, let n?): return b == n ? .unchanged : .modified
        }
    }

    /// 三方合并主函数。**纯函数，不碰任何库**。
    ///
    /// - Parameters:
    ///   - base: 建镜像那一刻的指纹（镜像库的 `sync_base`）
    ///   - mine: 镜像库现在的全部行
    ///   - theirs: 源库现在的全部行
    ///   - mineOCR / theirsOCR: 两侧 `ocr_page` 的键集合（不含 payload，见 `Plan.ocrToSource`）
    ///   - mineAlign / theirsAlign: 两侧 `page_align` 的 `content_hash → updated_at`（见 `Plan.alignToSource`）
    public static func compute(base: Base, mine: Snapshot, theirs: Snapshot,
                        mineOCR: Set<OCRKey> = [], theirsOCR: Set<OCRKey> = [],
                        mineImages: Set<String> = [], theirsImages: Set<String> = [],
                        mineAlign: [String: String] = [:], theirsAlign: [String: String] = [:]) -> Plan {
        var plan = Plan()
        // 扫描页对齐：按 updated_at 取新（ISO-8601 同格式，字典序即时间序）；一侧没有就补过去
        let aligns = alignPlan(mine: mineAlign, theirs: theirsAlign)
        plan.alignToSource = aligns.toSource
        plan.alignToMirror = aligns.toMirror
        // OCR 缓存：**只补对面缺的、不判改删**（方案 §4）。
        // 「一边清了缓存」于是会被另一边补回来 —— 这是刻意的：这张表是派生数据，
        // 删它的语义是"腾空间/想重跑"，不是"这份内容作废了"，而重跑一次要真花 API 的钱。
        plan.ocrToSource = mineOCR.subtracting(theirsOCR).sorted()
        plan.ocrToMirror = theirsOCR.subtracting(mineOCR).sorted()
        // 图片本体同一条通道：一边清理掉（30 天到期）的图，只要另一边还没到期就会被补回来——
        // 也是刻意的：`orphaned_at` 原样带过去，两边到期时刻一致，下一轮各自删干净，不会来回补。
        plan.imagesToSource = mineImages.subtracting(theirsImages).sorted()
        plan.imagesToMirror = theirsImages.subtracting(mineImages).sorted()
        for spec in MirrorFp.specs {
            let t = spec.table
            let baseFps = base[t] ?? [:]
            let mineRows = mine[t] ?? [:]
            let theirsRows = theirs[t] ?? [:]
            let mineFps = mineRows.mapValues { MirrorFp.fingerprint(row: $0, spec: spec) }
            let theirsFps = theirsRows.mapValues { MirrorFp.fingerprint(row: $0, spec: spec) }

            for id in Set(baseFps.keys).union(mineFps.keys).union(theirsFps.keys).sorted() {
                let m = state(base: baseFps[id], now: mineFps[id])
                let s = state(base: baseFps[id], now: theirsFps[id])
                apply(spec: spec, id: id, m: m, s: s,
                      mineFp: mineFps[id], theirsFp: theirsFps[id],
                      mineRow: mineRows[id], theirsRow: theirsRows[id], into: &plan)
            }

            // `last_opened_at` 不进指纹，单独取 max（见 `Plan.lastOpenedMerges`）
            if t == "document" {
                for id in Set(mineRows.keys).intersection(theirsRows.keys) {
                    let a = mineRows[id]?["last_opened_at"] as? String ?? ""
                    let b = theirsRows[id]?["last_opened_at"] as? String ?? ""
                    if a != b, !max(a, b).isEmpty { plan.lastOpenedMerges[id] = max(a, b) }
                }
            }
        }
        return plan
    }

    // swiftlint:disable:next cyclomatic_complexity
    private static func apply(spec: MirrorFp.TableSpec, id: String,
                              m: RowState, s: RowState,
                              mineFp: String?, theirsFp: String?,
                              mineRow: [String: Any]?, theirsRow: [String: Any]?,
                              into plan: inout Plan) {
        let t = spec.table
        // 删除那条没有 row，所以标签信息要在这里、趁两侧的行还在手上时取下来
        let any = mineRow ?? theirsRow
        func mk(_ op: Op, _ side: Side, _ reason: Reason, _ row: [String: Any]?) -> Change {
            Change(table: t, rowId: id, op: op, side: side, reason: reason, row: row,
                   docId: any?["document_id"] as? String,
                   kind: (any?["kind"] as? Int64).map(Int.init),
                   page: (any?["page"] as? Int64).map(Int.init))
        }
        switch (m, s) {

        // —— 两边一致，什么都不用做 ——
        case (.unchanged, .unchanged), (.absent, .absent), (.deleted, .deleted):
            return

        // —— 只有一边动了 ——
        case (.added, .absent):      // 镜像新增 → 写进源盘
            plan.changes.append(mk(.upsert, .source, .mirrorAdded, mineRow))
        case (.absent, .added):      // 源盘新增 → 拉进镜像
            plan.changes.append(mk(.upsert, .mirror, .sourceAdded, theirsRow))
        case (.deleted, .unchanged): // 镜像删了、源盘没动 → 源盘也删
            plan.changes.append(mk(.delete, .source, .mirrorDeleted, nil))
        case (.unchanged, .deleted): // 源盘删了、镜像没动 → 镜像也删
            plan.changes.append(mk(.delete, .mirror, .sourceDeleted, nil))
        case (.modified, .unchanged):
            plan.changes.append(mk(.upsert, .source, .mirrorModified, mineRow))
        case (.unchanged, .modified):
            plan.changes.append(mk(.upsert, .mirror, .sourceModified, theirsRow))

        // —— 一端删、一端改：**保留"改"**（方案 §6，不丢用户数据优先）——
        case (.deleted, .modified):
            plan.changes.append(mk(.upsert, .mirror, .conflictKeptEdit, theirsRow))
            plan.conflicts.append(Conflict(table: t, rowId: id, kind: .deleteVsEdit, kept: .source,
                                           note: "本机删掉了它、硬盘上又改过它 —— 保留了硬盘上那份"))
        case (.modified, .deleted):
            plan.changes.append(mk(.upsert, .source, .conflictKeptEdit, mineRow))
            plan.conflicts.append(Conflict(table: t, rowId: id, kind: .deleteVsEdit, kept: .mirror,
                                           note: "硬盘上删掉了它、本机又改过它 —— 保留了本机那份"))

        // —— 两端都动了 ——
        case (.modified, .modified), (.added, .added):
            if mineFp == theirsFp { return }   // 两边改成一样了，无操作
            let kind: ConflictKind = (m == .added) ? .bothAdded : .bothModified
            resolveBoth(spec: spec, id: id, kind: kind,
                        mineRow: mineRow, theirsRow: theirsRow, mk: mk, into: &plan)

        // —— 剩下的组合在数学上到不了（一边 absent 意味着 base 里没有，另一边就不可能是
        //     unchanged/modified/deleted）。真到了说明判定表被改坏了，宁可留个痕迹也不要静默。——
        default:
            assertionFailure("MirrorDiff: 不该出现的状态组合 \(t)/\(id) mine=\(m) theirs=\(s)")
        }
    }

    public static let noteSourcesKey = "note_sources"

    /// `meta.note_sources`（引用的笔记目录，JSON 数组，元素见 App 的 `NoteRoot`）两端都改了：按目录 `id` 合并，
    /// 同一个目录的路径取并集（theirs 的在前），`path` 跟着改成第一条；名字等其余字段以 theirs（源盘 / 服务器）为准，
    /// 只在 mine 里有的目录追加在后面。解不开 → nil，退回通用规则（保留源盘）。
    /// 一边删了某个目录、另一边又给它加了路径，合并后它还在——宁可多留一个，不丢别的电脑上加的路径。
    public static func mergeNoteSources(mine: String, theirs: String) -> String? {
        guard let m = (try? JSONSerialization.jsonObject(with: Data(mine.utf8))) as? [[String: Any]],
              var out = (try? JSONSerialization.jsonObject(with: Data(theirs.utf8))) as? [[String: Any]] else { return nil }
        func paths(_ o: [String: Any]) -> [String] {
            let list = o["paths"] as? [String] ?? []
            return list.isEmpty ? [o["path"] as? String].compactMap { $0 } : list
        }
        for item in m {
            guard let id = item["id"] as? String else { continue }
            guard let i = out.firstIndex(where: { $0["id"] as? String == id }) else { out.append(item); continue }
            var merged = paths(out[i])
            for p in paths(item) where !merged.contains(p) { merged.append(p) }
            out[i]["paths"] = merged
            if let first = merged.first { out[i]["path"] = first }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// 两端都改了同一行：有时间戳列就取新的，没有就保留源盘（方案 §6）。
    private static func resolveBoth(spec: MirrorFp.TableSpec, id: String, kind: ConflictKind,
                                    mineRow: [String: Any]?, theirsRow: [String: Any]?,
                                    mk: (Op, Side, Reason, [String: Any]?) -> Change,
                                    into plan: inout Plan) {
        let t = spec.table
        // 引用的笔记目录列表：每台电脑在自己那份上加了自己的路径，这不是冲突，按目录合并路径。
        // 两边都写成合并后的那份；**`.mirror` 那条放在后面**——服务器推送按「一行一个结果」取最后一条，
        // 于是服务器先写入合并结果、再把它当「保留服务器那份」带回客户端（`HostedWorkspace.pushLocked`）
        if t == "meta", id == noteSourcesKey,
           let mv = mineRow?["value"] as? String, var row = theirsRow, let tv = row["value"] as? String,
           let merged = mergeNoteSources(mine: mv, theirs: tv) {
            row["value"] = merged
            plan.changes.append(mk(.upsert, .source, .conflictMerged, row))
            plan.changes.append(mk(.upsert, .mirror, .conflictMerged, row))
            return
        }
        // 🔴 **只差「读到哪儿」不算冲突**：两端各翻过同一本书就会走到这里，但那是正常使用。
        // 照常按 lww 选一边写，只是**不报成冲突** —— 报了用户既判断不了也不该判断
        // （2026-09-01 用户实测："几乎什么都没动"却收到一条看不懂的冲突）。
        if t == "document", let m = mineRow, let s = theirsRow,
           MirrorFp.fingerprint(row: m, spec: spec, ignoring: MirrorFp.progressColumns)
            == MirrorFp.fingerprint(row: s, spec: spec, ignoring: MirrorFp.progressColumns) {
            let a = mineRow?[spec.lww ?? ""] as? String ?? ""
            let b = theirsRow?[spec.lww ?? ""] as? String ?? ""
            let keepMine = a > b
            plan.changes.append(mk(.upsert, keepMine ? .source : .mirror, .conflictNewer,
                                   keepMine ? mineRow : theirsRow))
            plan.progressMerges.insert(id)
            return
        }
        if let col = spec.lww {
            // 时间戳是定宽 UTC（`yyyy-MM-ddTHH:mm:ss.SSSZ`，两端同一格式，见 `ISO`/`Iso`），
            // **直接比字符串**：不引入日期解析，也就没有「两端的解析器对同一个串给出不同结果」这条缝。
            let a = mineRow?[col] as? String ?? ""
            let b = theirsRow?[col] as? String ?? ""
            let keepMine = a > b
            plan.changes.append(mk(.upsert, keepMine ? .source : .mirror, .conflictNewer, keepMine ? mineRow : theirsRow))
            plan.conflicts.append(Conflict(table: t, rowId: id, kind: kind,
                                           kept: keepMine ? .mirror : .source,
                                           note: "两端都改过 —— 保留了较新的那份（\(max(a, b))）"))
        } else {
            // 无时间戳列的表（document/variant/ink_layer/meta）：可冲突的字段只有标题、分组、
            // 阅读进度这类低价值项，保守选一边即可，但**必须报出来**。
            plan.changes.append(mk(.upsert, .mirror, .conflictKeptSource, theirsRow))
            plan.conflicts.append(Conflict(table: t, rowId: id, kind: kind, kept: .source,
                                           note: "两端都改过，这张表没有时间戳可比 —— 保留了硬盘上那份"))
        }
    }
}
