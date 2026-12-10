import Foundation
import UniStore

/// 章节节点、标签、章节树（原 `Exercise.swift`，清理方案 T13 拆）。

// MARK: - 章节（`EXERCISE-PLAN.md §2.3`）

/// 目录的一个节点（`TOCEntry` 的最小投影：只要名字、页、子节点）。纯数据，测试可以直接造。
public struct ExerciseChapterNode: Equatable {
    public var label: String
    /// 0 起；nil = 目录项没有落点（只是个分组标题）。
    public var page: Int?
    public var children: [ExerciseChapterNode] = []

    public init(label: String, page: Int? = nil, children: [ExerciseChapterNode] = []) {
        self.label = label
        self.page = page
        self.children = children
    }
}

/// 导入时新题的章节怎么定（`import_exercises` 的 `chapters`，`EXERCISE-PLAN.md §14`）。
/// Agent 第一次往一本书里导题时问过用户、按用户选的传；以后不传，按这本书现在的样子（`ExerciseChapter.usesTOC`）。
public enum ExerciseChapterMode: String, CaseIterable {
    /// 按页码从 PDF 自带目录里定（原来的做法）。
    case toc
    /// 不分章节：没明确给 `chapter` 的题一律不设（线上写 `"none"`；Swift 里别叫 `none`，会和 `Optional.none` 混）。
    case flat = "none"
}

/// 题目标签（v24）：自由文字，用户 / Agent 随便加（真题、模拟、2023 …）。
public enum ExerciseTag {
    static let maxCount = 20
    static let maxLength = 30

    /// 规整：去首尾空白、折叠内部空白、去掉空的、按不分大小写去重（留先写的）、截断过长的、最多 `maxCount` 个。
    public static func clean(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in tags {
            let t = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            let name = String(t.prefix(maxLength))
            guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { continue }
            out.append(name)
            if out.count == maxCount { break }
        }
        return out
    }

    /// 并集：先 `base` 后 `extra`，规整后返回。
    public static func merged(_ base: [String], _ extra: [String]) -> [String] { clean(base + extra) }

    /// 一组题里出现过的标签（按出现的题数多的在前，同数按字母序）。
    public static func all(in exercises: [Exercise]) -> [String] {
        var count: [String: Int] = [:]
        var spelling: [String: String] = [:]
        for e in exercises { for t in e.tags { let k = t.lowercased(); count[k, default: 0] += 1; spelling[k] = spelling[k] ?? t } }
        return count.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.compactMap { spelling[$0.key] }
    }

    public static func has(_ e: Exercise, _ tag: String) -> Bool {
        e.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
    }
}

public enum ExerciseChapter {
    /// 路径规整：每段去首尾空白、去掉空段。
    public static func clean(_ path: [String]) -> [String] {
        path.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// 侧栏 / 练习页上的写法：「第二章 导数 › 2.3 求导法则」。
    public static func display(_ path: [String]) -> String { path.joined(separator: " › ") }

    /// 第 `page` 页（0 起）在目录里属于哪一节：从顶层往下，每一层取「起始页 ≤ page 的最后一个」，一直到最深。
    /// 落在一章开头、第一个小节之前的那几页就停在章这一级。目录项没有页时按它第一个有页的子孙算。
    public static func path(page: Int, in toc: [ExerciseChapterNode]) -> [String] {
        var out: [String] = []
        var level = toc
        while let hit = level.last(where: { (startPage($0) ?? .max) <= page }) {
            let label = hit.label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !label.isEmpty { out.append(label) }
            level = hit.children
        }
        return out
    }

    private static func startPage(_ n: ExerciseChapterNode) -> Int? {
        if let p = n.page { return p }
        for c in n.children { if let p = startPage(c) { return p } }
        return nil
    }

    /// 这本书是不是「不分章节」的（`EXERCISE-PLAN.md §14`）：已经有题、一道都没设章节，而且其中至少有一道
    /// 按目录本来能分进某一章——也就是用户移除过分级 / 导入时选了不分，而不是题恰好都落在目录管不到的页上。
    /// 没目录的书恒为假（反正也分不出来）。不另存标记：看库里这本书的题现在是什么样就够了。
    static func bookIsFlat(_ existing: [(page: Int?, chapter: [String])], toc: [ExerciseChapterNode]) -> Bool {
        guard !toc.isEmpty, !existing.isEmpty, existing.allSatisfy({ $0.chapter.isEmpty }) else { return false }
        return existing.contains { e in e.page.map { !path(page: $0, in: toc).isEmpty } ?? false }
    }

    /// 导入的这一批里没明确给章节的题，要不要按目录自动定（`import_exercises` 的 `chapters`）：
    /// 说了就听说的；没说就看这本书现在的样子——不分章节的书（`bookIsFlat`）保持不分，其余照旧按目录。
    public static func usesTOC(_ mode: ExerciseChapterMode?, existing: [(page: Int?, chapter: [String])],
                        toc: [ExerciseChapterNode]) -> Bool {
        switch mode {
        case .toc?: return true
        case .flat?: return false
        case nil: return !bookIsFlat(existing, toc: toc)
        }
    }

    /// 目录摊平成一列（「设置章节…」的下拉框用）：每项是到它为止的完整路径。
    public static func flatten(_ toc: [ExerciseChapterNode], prefix: [String] = []) -> [[String]] {
        var out: [[String]] = []
        for n in toc {
            let label = n.label.trimmingCharacters(in: .whitespacesAndNewlines)
            let p = label.isEmpty ? prefix : prefix + [label]
            if !label.isEmpty { out.append(p) }
            out += flatten(n.children, prefix: p)
        }
        return out
    }
}

/// 侧栏里一本书底下的章节树：由「每个路径恰好几道」累加出每一级的总数。
public struct ExerciseChapterTree: Equatable {
    public var label: String
    public var path: [String]
    /// 这一级及以下的题数。
    public var count: Int
    public var children: [ExerciseChapterTree]

    /// 这一级及以下最早的一道题在第几页（排序用）。
    public var firstPage: Int

    /// 建树。同级按「下面最早那道题的页码」排（就是书里的先后，侧栏手上没有目录也排得对），同页按名字。
    /// 没设章节的那些题（空路径）不进树，由调用方另列一行「未分章节」。
    public static func build(_ stats: [[String]: ExerciseChapterStat]) -> [ExerciseChapterTree] {
        func level(_ prefix: [String]) -> [ExerciseChapterTree] {
            var labels: [String] = []
            for path in stats.keys where path.count > prefix.count && Array(path.prefix(prefix.count)) == prefix {
                let l = path[prefix.count]
                if !labels.contains(l) { labels.append(l) }
            }
            return labels.map { l -> ExerciseChapterTree in
                let p = prefix + [l]
                let under = stats.filter { ExerciseScope.chapterContains(p, $0.key) }.map(\.value)
                return ExerciseChapterTree(label: l, path: p, count: under.reduce(0) { $0 + $1.count },
                                           children: level(p), firstPage: under.map(\.firstPage).min() ?? .max)
            }.sorted { a, b in
                a.firstPage != b.firstPage ? a.firstPage < b.firstPage
                    : a.label.localizedStandardCompare(b.label) == .orderedAscending
            }
        }
        return level([])
    }
}
