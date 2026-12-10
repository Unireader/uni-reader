import Foundation
import UniStore

/// 侧栏 / 平板抽屉上的数：每组几道、做了几道（原 `Exercise.swift`，清理方案 T13 拆）。

// MARK: - 侧栏的数

/// 侧栏「习题」一段要的数（`WorkspaceManager.refreshExercises` 算，两条 GROUP BY）。
public struct ExerciseSummary: Equatable {
    public var total = 0
    public var wrong = 0
    public var starred = 0
    /// 每篇有题的文档几道（文档 id → 题数）。
    public var byDocument: [String: Int] = [:]
    /// 每篇文档每个章节**恰好**挂在这一级的题（文档 id → 章节路径 → 题数 + 最早页；空路径 = 没设章节的）。
    /// 上一级的数由侧栏把下面各级加起来（`ExerciseChapterTree`）。
    public var chapters: [String: [[String]: ExerciseChapterStat]] = [:]

    public func count(_ scope: ExerciseScope) -> Int {
        // 某本书 / 某一章：按章节分布加；整本书也走章节分布（「全部」那份另有现成的 `byDocument`）
        func sum(_ id: String, _ path: [String]?, _ n: KeyPath<ExerciseChapterStat, Int>) -> Int {
            (chapters[id] ?? [:]).reduce(0) { total, e in
                total + ((path.map { ExerciseScope.chapterContains($0, e.key) } ?? true) ? e.value[keyPath: n] : 0)
            }
        }
        let n: KeyPath<ExerciseChapterStat, Int>
        switch scope.list {
        case .all: n = \.count
        case .mistakes: n = \.wrong
        case .starred: n = \.starred
        }
        switch scope.place {
        case .anywhere:
            switch scope.list {
            case .all: return total
            case .mistakes: return wrong
            case .starred: return starred
            }
        case .document(let id): return scope.list == .all ? byDocument[id] ?? 0 : sum(id, nil, n)
        case .chapter(let id, let path): return sum(id, path, n)
        }
    }

    /// 错题本里一本书的章节分布：只留有错题的章节，`count` 换成错题数（`ExerciseChapterTree.build` 直接拿去建树）。
    /// `firstPage` 仍是这一节所有题里最早的那页——排序按书里的先后，和书底下那棵树一致。
    func mistakeChapters(_ documentId: String) -> [[String]: ExerciseChapterStat] { marked(documentId, \.wrong) }

    /// 收藏里一本书的章节分布（同错题本那棵，数的是收藏）。
    func starredChapters(_ documentId: String) -> [[String]: ExerciseChapterStat] { marked(documentId, \.starred) }

    private func marked(_ documentId: String, _ n: KeyPath<ExerciseChapterStat, Int>) -> [[String]: ExerciseChapterStat] {
        (chapters[documentId] ?? [:]).compactMapValues {
            $0[keyPath: n] > 0
                ? ExerciseChapterStat(count: $0[keyPath: n], firstPage: $0.firstPage, wrong: $0.wrong, starred: $0.starred)
                : nil
        }
    }

    public init(
        total: Int = 0,
        wrong: Int = 0,
        starred: Int = 0,
        byDocument: [String: Int] = [:],
        chapters: [String: [[String]: ExerciseChapterStat]] = [:]
    ) {
        self.total = total
        self.wrong = wrong
        self.starred = starred
        self.byDocument = byDocument
        self.chapters = chapters
    }
}

/// 挂在某个章节路径上的题：几道、最早在第几页（0 起；全没页码 = `Int.max`）、其中几道在错题本里、几道收藏了。
/// 每组题做过几道（`LibraryStore.exerciseDoneCounts`，侧栏行尾「已做 / 共」，`EXERCISE-PLAN.md §16`）。
/// 「做过」= 至少一次作答（含书上的作答），同「只看没做过」。
public struct ExerciseDoneSummary: Equatable {
    /// 文档 id → 章节路径（恰好挂在这一级）→ 做过的题数 + 其中收藏了的几道。
    public var chapters: [String: [[String]: ExerciseDoneStat]] = [:]

    /// 这一组做过几道。错题本那一支返回 nil：里面的题都是答错进来的、全都做过，行尾只显示题数。
    public func done(_ scope: ExerciseScope) -> Int? {
        func sum(_ id: String?, _ path: [String]?, _ n: KeyPath<ExerciseDoneStat, Int>) -> Int {
            let books = id.map { [chapters[$0] ?? [:]] } ?? Array(chapters.values)
            var total = 0
            for book in books {
                for (chapter, stat) in book where path.map({ ExerciseScope.chapterContains($0, chapter) }) ?? true {
                    total += stat[keyPath: n]
                }
            }
            return total
        }
        let n: KeyPath<ExerciseDoneStat, Int>
        switch scope.list {
        case .all: n = \.done
        case .starred: n = \.starred
        case .mistakes: return nil
        }
        switch scope.place {
        case .anywhere: return sum(nil, nil, n)
        case .document(let id): return sum(id, nil, n)
        case .chapter(let id, let p): return sum(id, p, n)
        }
    }

    public init(chapters: [String: [[String]: ExerciseDoneStat]] = [:]) {
        self.chapters = chapters
    }
}
public struct ExerciseDoneStat: Equatable {
    public var done: Int
    public var starred: Int = 0

    public init(done: Int, starred: Int = 0) {
        self.done = done
        self.starred = starred
    }
}

public struct ExerciseChapterStat: Equatable {
    public var count: Int
    public var firstPage: Int
    public var wrong: Int = 0
    public var starred: Int = 0

    public init(count: Int, firstPage: Int, wrong: Int = 0, starred: Int = 0) {
        self.count = count
        self.firstPage = firstPage
        self.wrong = wrong
        self.starred = starred
    }
}
