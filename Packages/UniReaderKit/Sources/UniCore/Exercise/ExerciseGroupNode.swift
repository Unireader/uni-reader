import Foundation
import UniStore

/// 侧栏 / 平板抽屉的分组（原 `Exercise.swift`，清理方案 T13 拆）。

// MARK: - 侧栏 / 平板抽屉的分组（`EXERCISE-PLAN.md §4.1 / §10.1`）

/// 「习题」一段里的一行：一个范围 + 显示名 + 数 + 底下的几行。Mac 侧栏和平板抽屉（经 `exGroups` 下发）
/// 用的是**同一份**规则，安卓模式1 的 `ExerciseGroups.build` 逐条照抄这里。
public struct ExerciseGroupNode: Equatable {
    public var scope: ExerciseScope
    public var title: String
    public var count: Int
    public var children: [ExerciseGroupNode] = []
    /// 做过几道（侧栏行尾「已做 / 共」，§16）；nil = 不显示（错题本那一支，或调用方没给做题进度）。
    public var done: Int? = nil

    /// 整棵树填上「做过几道」。
    public func withDone(_ d: ExerciseDoneSummary) -> ExerciseGroupNode {
        var n = self
        n.done = d.done(scope)
        n.children = children.map { $0.withDone(d) }
        return n
    }

    /// 建整段。`documents` = 书库顺序的（id, 书名）；`title` 给全部 / 错题本 / 收藏三行起名；
    /// `noChapter` = 「未分章节」那一行的名字；`noGroup` = 不关联 PDF、又没分组的题那一行的名字（§33）。
    /// 没有题 → 空（这一段不出现）。
    /// 全部 / 错题本 / 收藏三行恒在；错题本、收藏底下各是有错题 / 有收藏的书 → 章节树（数的是错题 / 收藏）；
    /// 之后每本有题的书一行，底下章节树。
    public static func build(_ s: ExerciseSummary, documents: [(id: String, title: String)],
                      title: (ExerciseScope) -> String, noChapter: String, noGroup: String) -> [ExerciseGroupNode] {
        guard s.total > 0 else { return [] }
        var rows = [ExerciseScope.all, .wrong, .starred].map { ExerciseGroupNode(scope: $0, title: title($0), count: s.count($0)) }
        rows[1].children = documents.filter { s.count(.wrongDocument($0.id)) > 0 }.map { d in
            ExerciseGroupNode(scope: .wrongDocument(d.id), title: d.title, count: s.count(.wrongDocument(d.id)),
                              children: chapters(stats: s.mistakeChapters(d.id), noChapter: noChapter) { .wrongChapter(d.id, $0) })
        }
        // 收藏也按书 → 章展开（用户 2026-10-11 定，同错题本：标签顶上不再有「错题 / 收藏」筛选，组合都在侧栏里点）
        rows[2].children = documents.filter { s.count(.starredDocument($0.id)) > 0 }.map { d in
            ExerciseGroupNode(scope: .starredDocument(d.id), title: d.title, count: s.count(.starredDocument(d.id)),
                              children: chapters(stats: s.starredChapters(d.id), noChapter: noChapter) { .starredChapter(d.id, $0) })
        }
        rows += documents.filter { (s.byDocument[$0.id] ?? 0) > 0 }.map { d in
            ExerciseGroupNode(scope: .document(d.id), title: d.title, count: s.byDocument[d.id] ?? 0,
                              children: chapters(stats: s.chapters[d.id] ?? [:], noChapter: noChapter) { .chapter(d.id, $0) })
        }
        // 不关联 PDF 的题（§33）：每个分组一行、和书并列，排在书后面；错题本 / 收藏底下同样接在书后面
        let loose = ExerciseScope.looseId
        rows[1].children += looseGroups(stats: s.mistakeChapters(loose), noGroup: noGroup) { .wrongChapter(loose, $0) }
        rows[2].children += looseGroups(stats: s.starredChapters(loose), noGroup: noGroup) { .starredChapter(loose, $0) }
        rows += looseGroups(stats: s.chapters[loose] ?? [:], noGroup: noGroup) { .chapter(loose, $0) }
        return rows
    }

    /// 不关联 PDF 的题的那几行（§33）：章节路径第一级 = 分组名，每个分组一行（按名字排），底下照旧是章节树；
    /// 没分组的（空路径）末尾一行「未分组」。和 `chapters` 的区别：一个分组也没有时「未分组」那行照样要有
    /// （书那边有书那一行兜着，这里没有上一级）。
    static func looseGroups(stats: [[String]: ExerciseChapterStat], noGroup: String,
                            scope: ([String]) -> ExerciseScope) -> [ExerciseGroupNode] {
        func make(_ t: ExerciseChapterTree) -> ExerciseGroupNode {
            ExerciseGroupNode(scope: scope(t.path), title: t.label, count: t.count, children: t.children.map(make))
        }
        var out = ExerciseChapterTree.build(stats).map(make)
        if let none = stats[[]], none.count > 0 {
            out.append(ExerciseGroupNode(scope: scope([]), title: noGroup, count: none.count))
        }
        return out
    }

    /// 一本书底下的章节树：一道题都没设章节 → 不展开（书那一行就够了）；有设有没设 → 末尾多一行「未分章节」。
    /// `scope` = 章节路径在这一支里是哪个范围（书底下 / 错题本底下 / 收藏底下）；错题本、收藏那两棵的 `stats`
    /// 已只剩有错题 / 有收藏的章节、数是错题数 / 收藏数（`ExerciseSummary.mistakeChapters` / `starredChapters`）。
    public static func chapters(stats: [[String]: ExerciseChapterStat], noChapter: String,
                         scope: ([String]) -> ExerciseScope) -> [ExerciseGroupNode] {
        guard stats.keys.contains(where: { !$0.isEmpty }) else { return [] }
        func make(_ t: ExerciseChapterTree) -> ExerciseGroupNode {
            ExerciseGroupNode(scope: scope(t.path), title: t.label, count: t.count, children: t.children.map(make))
        }
        var out = ExerciseChapterTree.build(stats).map(make)
        if let none = stats[[]], none.count > 0 {
            out.append(ExerciseGroupNode(scope: scope([]), title: noChapter, count: none.count))
        }
        return out
    }

    /// 摊平成一列（先父后子），`depth` = 缩进层级（0 起）。平板抽屉就按这一列画（`exGroups`）。
    /// `done` 同节点上那个（nil = 不显示做题进度）。
    public static func flatten(_ nodes: [ExerciseGroupNode], depth: Int = 0)
        -> [(scope: ExerciseScope, title: String, count: Int, depth: Int, done: Int?)] {
        var out: [(scope: ExerciseScope, title: String, count: Int, depth: Int, done: Int?)] = []
        for n in nodes {
            out.append((n.scope, n.title, n.count, depth, n.done))
            out += flatten(n.children, depth: depth + 1)
        }
        return out
    }
}
