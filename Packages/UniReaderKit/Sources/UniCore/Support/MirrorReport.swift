import Foundation
import UniStore

/// 把 `MirrorDiff.Plan` 翻成人话 —— **干跑预览就是这个功能唯一的安全闸**，
/// 用户要在这里看懂「按下去会发生什么」，所以一行 id 都不许出现在报告里。
///
/// 反面教材是「note 3f2a… → upsert」这种：用户既判断不了该不该同意，出了事也复盘不了。
/// 报告只说三件事：**动了谁的什么、往哪个方向、多少条**。
///
/// 2026-12-06 起放在 UniCore、文字走 `L()`（清理方案 P0-23）：原来在 UniStore（服务器也编那个模块，用不了 `L()`）里写死中文。
/// Store 层只出结构化结果（`MirrorDiff.Plan` / `Conflict`），文字都在这里拼。
public enum MirrorReport {

    /// 一行摘要。`detail` 为空表示这条不用展开。
    public struct Line {
        public var text: String
        public var detail: [String] = []
    }

    /// `note.kind` → 人话。取值见 `InkStroke.noteKind` / `TextNote` / `Highlight`。
    public static func noteKindName(_ kind: Int?) -> String {
        switch kind {
        case 0: return L("Text Note")
        case 1: return L("AI Conversation")
        case 2: return L("Ink")
        case 3: return L("Highlight")
        case 4: return L("Scratch Paper Ink")
        case 5: return L("Bookmark")
        case 6: return L("Image Note")
        default: return L("Note")
        }
    }

    /// 同步的表 → 人话。离线副本报告、服务器同步的冲突提示与「删得太多」的确认都用这一份
    /// （清理方案 63.7：原来另有一份在 `ServerSyncCoordinator`，两份说法不一、都缺表，缺的就把原始表名显示给用户）。
    /// 🔴 加了同步的表（`MirrorFp.specs` / 通道表）就在这里加一行：`MirrorReportTests` 核对每张都有人话。
    public static func tableName(_ table: String) -> String {
        switch table {
        // 「文档信息」是表名漏到界面上（2026-09-01 用户问「这是什么意思」）。这张表存的就是
        // 书名、分组、排序这些——说「书的信息」谁都懂。
        case "document": return L("Book Info")
        case "variant": return L("Document Version")
        case "note": return L("Annotation or ink stroke")   // 知道 kind 时用 `noteKindName` 细分
        case "ink_layer": return L("Ink Layer")
        case "scratch_pad": return L("Scratch Paper")
        case "md_doc": return L("Markdown Note")
        case "board_note": return L("Board Note")
        case "board_item": return L("Board Note Content")
        case "board_page": return L("Board Note Page")
        case "exercise": return L("Exercise")
        case "exercise_attempt": return L("Practice Record")
        case "agent_context": return L("Agent Context")
        case "agent_memory": return L("Agent Memory")
        case "agent_turn": return L("Agent Conversation")
        case "schedule_plan": return L("Schedule Plan")
        case "schedule_item": return L("Schedule Item")
        case "web_doc": return L("Web Page")
        case "web_kv": return L("Web Page Data")
        case "meta": return L("Workspace Settings")
        // 通道表（只补不删，`SyncRows.channelTables`）
        case "ocr_page": return L("Recognized Text")
        case "image": return L("Image")
        case "page_align": return L("Scan Alignment")
        default: return table
        }
    }

    /// 一条改动的类别名（`note` 按 kind 细分，其余按表）。
    static func categoryName(_ c: MirrorDiff.Change) -> String {
        c.table == "note" ? noteKindName(c.kind) : tableName(c.table)
    }

    /// 增 / 删 / 改。
    private enum Verb: Int, Comparable {
        case add, delete, change
        init(_ r: MirrorDiff.Reason) {
            switch r {
            case .mirrorAdded, .sourceAdded: self = .add
            case .mirrorDeleted, .sourceDeleted: self = .delete
            default: self = .change
            }
        }
        static func < (a: Verb, b: Verb) -> Bool { a.rawValue < b.rawValue }
        /// 「新增笔迹 3」。
        func count(_ category: String, _ n: Int) -> String {
            switch self {
            case .add: return String(format: L("Added %@ %d"), category, n)
            case .delete: return String(format: L("Deleted %@ %d"), category, n)
            case .change: return String(format: L("Changed %@ %d"), category, n)
            }
        }
    }

    /// 「标题：内容」。
    private static func labeled(_ label: String, _ text: String) -> String { String(format: L("%@: %@"), label, text) }
    /// 并列的几项（「写入硬盘 2 页、拉回本机 1 页」）。
    private static func list(_ items: [String]) -> String { items.joined(separator: L(", ")) }
    /// 一本书名下的几类（「笔迹 +3，高亮 改 1」）。
    private static func parts(_ items: [String]) -> String { items.joined(separator: L("; ")) }
    private static func book(_ title: String) -> String { String(format: L("“%@”"), title) }

    /// 干跑摘要。
    /// - Parameters:
    ///   - titles: `documentId → 书名`（两侧合并后的，源盘新增的书也要能查到名字）
    ///   - hashTitles: `content_hash → 书名`，只给 OCR 那条明细用 —— `ocr_page` 按内容 hash
    ///     缓存，它压根不知道自己属于哪篇「文档」（见 `MirrorStore.ocrTitles`）
    public static func summary(_ plan: MirrorDiff.Plan, titles: [String: String],
                               hashTitles: [String: String] = [:]) -> [Line] {
        var out: [Line] = []
        for (side, heading) in [(MirrorDiff.Side.source, L("Write to the drive")), (.mirror, L("Bring back to this Mac"))] {
            // 只差阅读进度的那些**不进明细**：底下「阅读进度取最近读的那次」已经把它说完整了，
            // 再以「修改书的信息 1」的面目出现一次，用户只会问「这是什么意思」（2026-09-01 实测）。
            // ⚠️ 只是不"报"，`plan.changes` 一条不少 —— M5 照常要把它们写下去。
            let changes = plan.changes(to: side).filter { !isProgressOnly($0, plan) }
            if changes.isEmpty { continue }
            // 按「类别 + 增/删/改」聚合。逐条列出来的话，一次正常同步就是几百行，等于没给用户看。
            var buckets: [String: [Verb: Int]] = [:]
            for c in changes { buckets[categoryName(c), default: [:]][Verb(c.reason), default: 0] += 1 }
            let counts = buckets.sorted { $0.key < $1.key }.flatMap { cat, verbs in
                verbs.sorted { $0.key < $1.key }.map { $0.key.count(cat, $0.value) }
            }
            out.append(Line(text: labeled(heading, list(counts)), detail: bookBreakdown(changes, titles: titles)))
        }
        // 「另有」只在**真的还有别的**时候才说得通
        func also(_ s: String) -> String { out.isEmpty ? s : String(format: L("Also: %@"), s) }
        if !plan.progressMerges.isEmpty {
            out.append(Line(text: also(String(format: L("%d documents were read on both sides; reading progress keeps the most recent"),
                                              plan.progressMerges.count))))
        }
        // 「上次打开」是纯记账（进度那条已经涵盖了用户真正关心的），只在没有进度合并时单独说一句
        if !plan.lastOpenedMerges.isEmpty, plan.progressMerges.isEmpty {
            out.append(Line(text: also(String(format: L("%d documents: “Last Opened” keeps the later of the two"),
                                              plan.lastOpenedMerges.count))))
        }
        // OCR 缓存：只补不删，两个方向分开说 —— 用户关心的是"这次同步之后哪边不用再花钱重跑"
        if !plan.ocrToSource.isEmpty || !plan.ocrToMirror.isEmpty {
            out.append(Line(text: also(labeled(L("Fill in text recognition results"),
                                               list(directions(plan.ocrToSource.count, plan.ocrToMirror.count, unit: .pages)))),
                            detail: ocrBreakdown(plan, hashTitles: hashTitles)))
        }
        // 图片本体：同 OCR，只补不删（笔记本身的增删在上面「图片笔记」那一类里）
        if !plan.imagesToSource.isEmpty || !plan.imagesToMirror.isEmpty {
            out.append(Line(text: also(labeled(L("Fill in image files"),
                                               list(directions(plan.imagesToSource.count, plan.imagesToMirror.count, unit: .images))))))
        }
        // 扫描页对齐：开关 / 参数整行按较新的那边覆盖（`SCAN-ALIGN-PLAN.md §5`）
        if !plan.alignToSource.isEmpty || !plan.alignToMirror.isEmpty {
            let names = (plan.alignToSource + plan.alignToMirror).map { hashTitles[$0] ?? L("(unknown document)") }
            out.append(Line(text: also(labeled(L("Scan alignment settings"),
                                               list(directions(plan.alignToSource.count, plan.alignToMirror.count, unit: .books)))),
                            detail: names))
        }
        if !plan.conflicts.isEmpty {
            out.append(Line(text: String(format: L("%d conflicts"), plan.conflicts.count), detail: conflictLines(plan, titles: titles)))
        }
        if out.isEmpty { out.append(Line(text: L("Both sides match; nothing to sync"))) }
        return out
    }

    private enum Unit { case pages, images, books }

    /// 「写入硬盘 2 页」「拉回本机 1 页」（数为 0 的那个方向不说）。
    private static func directions(_ toSource: Int, _ toMirror: Int, unit: Unit) -> [String] {
        var bits: [String] = []
        if toSource > 0 {
            switch unit {
            case .pages: bits.append(String(format: L("write to the drive: %d pages"), toSource))
            case .images: bits.append(String(format: L("write to the drive: %d images"), toSource))
            case .books: bits.append(String(format: L("write to the drive: %d books"), toSource))
            }
        }
        if toMirror > 0 {
            switch unit {
            case .pages: bits.append(String(format: L("bring back: %d pages"), toMirror))
            case .images: bits.append(String(format: L("bring back: %d images"), toMirror))
            case .books: bits.append(String(format: L("bring back: %d books"), toMirror))
            }
        }
        return bits
    }

    /// 这条改动属于哪本书。
    ///
    /// 🔴 `document` 表自己那一行**没有 `document_id` 列**，`Change.docId` 因此是 nil ——
    /// 直接拿它归组会把「改了某本书的信息」算成「工作区级设置」（2026-09-01 用户实测截图里
    /// 就是这么显示的）。那一行的主键本身就是文档 id。
    static func bookId(_ c: MirrorDiff.Change) -> String? {
        c.docId ?? (c.table == "document" ? c.rowId : nil)
    }

    /// 按书分组的明细：「《高等数学》：笔迹 +132 −8」。用户是按书来记事的，不是按表。
    static func bookBreakdown(_ changes: [MirrorDiff.Change], titles: [String: String]) -> [String] {
        var byBook: [String: [String: (add: Int, del: Int, mod: Int)]] = [:]
        var loose: [String: Int] = [:]
        for c in changes {
            guard let doc = bookId(c) else { loose[tableName(c.table), default: 0] += 1; continue }
            var cat = byBook[doc] ?? [:]
            var t = cat[categoryName(c)] ?? (0, 0, 0)
            switch Verb(c.reason) {
            case .add: t.add += 1
            case .delete: t.del += 1
            case .change: t.mod += 1
            }
            cat[categoryName(c)] = t
            byBook[doc] = cat
        }
        var out = byBook.map { doc, cats -> String in
            let name = titles[doc].map(book) ?? L("(deleted document)")
            let items = cats.sorted { $0.key < $1.key }.map { cat, t -> String in
                var bits: [String] = []
                if t.add > 0 { bits.append("+\(t.add)") }
                if t.del > 0 { bits.append("−\(t.del)") }
                if t.mod > 0 { bits.append(String(format: L("changed %d"), t.mod)) }
                return "\(cat) \(bits.joined(separator: " "))"
            }
            return labeled(name, parts(items))
        }.sorted()
        // 不属于任何一本书的（`meta` 这类）按表名说，别一律扣上「工作区级设置」的帽子
        out += loose.sorted { $0.key < $1.key }.map { String(format: L("%@ %d items"), $0.key, $0.value) }
        return out
    }

    /// OCR 补齐的按书明细：「《高等数学》：写入硬盘 132 页」。
    ///
    /// 查不到书名的照样要出现（只是显示成内容指纹的前 8 位）：这批页多半是"两边各自加过、
    /// 但那本书还没同步过来"的情况，静默不提等于让用户对着一个总数猜。
    static func ocrBreakdown(_ plan: MirrorDiff.Plan, hashTitles: [String: String]) -> [String] {
        var byHash: [String: (toSource: Int, toMirror: Int)] = [:]
        for k in plan.ocrToSource { byHash[k.contentHash, default: (0, 0)].toSource += 1 }
        for k in plan.ocrToMirror { byHash[k.contentHash, default: (0, 0)].toMirror += 1 }
        return byHash.map { hash, n -> String in
            let name = hashTitles[hash].map(book) ?? String(format: L("(%@…)"), String(hash.prefix(8)))
            return labeled(name, parts(directions(n.toSource, n.toMirror, unit: .pages)))
        }.sorted()
    }

    /// 一处冲突怎么处理的（离线副本：「硬盘」是源盘那份、「本机」是副本）。Store 层只给结构化的 `Conflict`，话在这里说。
    static func conflictNote(_ k: MirrorDiff.Conflict) -> String {
        switch k.kind {
        case .deleteVsEdit:
            return k.kept == .source ? L("Deleted on this Mac and changed on the drive; kept the drive’s copy")
                                     : L("Deleted on the drive and changed on this Mac; kept this Mac’s copy")
        case .bothModified, .bothAdded:
            if let stamp = k.keptStamp { return String(format: L("Changed on both sides; kept the newer copy (%@)"), stamp) }
            return L("Changed on both sides and this table has no timestamp to compare; kept the drive’s copy")
        }
    }

    /// 冲突明细。**每条都要说清「保留了哪份」**——用户同意的是一个具体结果，不是一个数字。
    static func conflictLines(_ plan: MirrorDiff.Plan, titles: [String: String]) -> [String] {
        // 冲突里没有 docId（Conflict 只带表与 id），从 changes 里回查同一行拿标签
        var label: [String: MirrorDiff.Change] = [:]
        for c in plan.changes { label["\(c.table)/\(c.rowId)"] = c }
        return plan.conflicts.map { k in
            let c = label["\(k.table)/\(k.rowId)"]
            let what = c.map { categoryName($0) } ?? tableName(k.table)
            // `document` 行的书名要用它自己的主键去查（同 `bookId`）；查不到书名就别硬拼
            // ——原先在这里会拼出「的一条文档信息：…」这种断头句（2026-09-01 用户截图）。
            let docId = c.flatMap(bookId) ?? (k.table == "document" ? k.rowId : nil)
            let bookName = docId.flatMap { titles[$0] }.map(book)
            let place: String
            switch (bookName, c?.page) {
            case let (b?, p?): place = String(format: L("%@ page %d"), b, p + 1)   // 「《高等数学》第 3 页」
            case let (b?, nil): place = b
            case let (nil, p?): place = String(format: L("page %d"), p + 1)
            case (nil, nil): place = ""
            }
            return place.isEmpty ? labeled(what, conflictNote(k))
                                 : String(format: L("%1$@: a %2$@ — %3$@"), place, what, conflictNote(k))
        }.sorted()
    }

    /// 这条改动是不是「只差读到哪儿」。**只影响报告，不影响要不要写**（见 `summary`）。
    static func isProgressOnly(_ c: MirrorDiff.Change, _ plan: MirrorDiff.Plan) -> Bool {
        c.table == "document" && plan.progressMerges.contains(c.rowId)
    }

    /// 一行式结论（顶栏/按钮旁用）。数的口径与明细一致 —— 明细里不显示的，这里也不该计数，
    /// 否则就是「顶上写着 1 条，底下找不到是哪条」。
    public static func headline(_ plan: MirrorDiff.Plan) -> String {
        if plan.isEmpty { return L("Both sides match") }
        let toSource = plan.changes(to: .source).filter { !isProgressOnly($0, plan) }.count
        let toMirror = plan.changes(to: .mirror).filter { !isProgressOnly($0, plan) }.count
        var bits: [String] = []
        if toSource > 0 { bits.append(String(format: L("write to the drive %d"), toSource)) }
        if toMirror > 0 { bits.append(String(format: L("bring back %d"), toMirror)) }
        if plan.conflicts.count > 0 { bits.append(String(format: L("conflicts %d"), plan.conflicts.count)) }
        let ocr = plan.ocrToSource.count + plan.ocrToMirror.count
        if ocr > 0 { bits.append(String(format: L("recognition results %d pages"), ocr)) }
        let images = plan.imagesToSource.count + plan.imagesToMirror.count
        if images > 0 { bits.append(String(format: L("images %d"), images)) }
        let aligns = plan.alignToSource.count + plan.alignToMirror.count
        if aligns > 0 { bits.append(String(format: L("scan alignment %d books"), aligns)) }
        if !bits.isEmpty { return bits.joined(separator: " · ") }
        return plan.progressMerges.isEmpty ? L("Only “Last Opened” is updated") : L("Only reading progress is updated")
    }
}
