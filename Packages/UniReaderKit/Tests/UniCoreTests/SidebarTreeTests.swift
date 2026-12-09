import Foundation
import Testing
@testable import UniCore
@testable import UniStore

/// 侧栏的纯逻辑（清理方案 T5）：建树规则（WC F2）、按身份算增删挪（`SidebarDiff`）、上移 / 下移（F4）、展开记忆（F5）、
/// 笔记拖进目录（F7）。卷路径匹配（F6）在 `VolumeScopeTests`。
@Suite struct SidebarTreeTests {
    static func doc(_ id: String, _ group: String = "", title: String? = nil, page: Int = 0) -> LibDocument {
        LibDocument(id: id, title: title ?? id, pageCount: 10, addedAt: .distantPast, lastOpenedAt: .distantPast,
                    sortOrder: 0, readPage: page, group: group)
    }
    static func web(_ id: String, _ created: TimeInterval) -> LibWebDoc {
        LibWebDoc(id: id, title: id, entry: "index.html", manifest: "[]", bytes: 1,
                  createdAt: Date(timeIntervalSince1970: created), updatedAt: .distantPast)
    }
    static func ids(_ nodes: [SidebarTree.Node]) -> [String] { nodes.map(\.id) }

    // MARK: 建树（F2）

    @Test func libraryWithoutGroupsIsOneSectionNamedAfterTheWorkspace() {
        let a = SidebarTree.library([Self.doc("a"), Self.doc("b")], workspaceName: "高数")
        #expect(a.count == 1)
        guard case .section(nil, "高数")? = a.first?.kind else { Issue.record("段名应为工作区名：\(String(describing: a.first?.kind))"); return }
        #expect(Self.ids(a[0].children) == ["a", "b"], "书照传进来的顺序")
        guard case .section(nil, let t)? = SidebarTree.library([], workspaceName: "").first?.kind else { Issue.record("没书也有一段"); return }
        #expect(t == L("Library"), "工作区没名字 → 「书库」")
    }

    @Test func groupsComeAfterUngroupedAndUngroupedHidesWhenEmpty() {
        let docs = [Self.doc("a", "乙"), Self.doc("b"), Self.doc("c", "甲"), Self.doc("d", "乙")]
        let s = SidebarTree.library(docs, workspaceName: "w")
        #expect(Self.ids(s) == ["§group:", "§group:乙", "§group:甲"], "未分组在最前，分组按名字排（乙 U+4E59 在甲 U+7532 前）")
        #expect(Self.ids(s[0].children) == ["b"])
        #expect(Self.ids(s.first { $0.id == "§group:乙" }?.children ?? []) == ["a", "d"], "组里保持书库顺序")
        let all = SidebarTree.library([Self.doc("a", "甲")], workspaceName: "w")
        #expect(Self.ids(all) == ["§group:甲"], "没有未分组的书：那一段不出现")
    }

    @Test func wholeTreeSegmentsAndOptionalRows() {
        let empty = NoteFolder.build([], rootName: "笔记")
        let ref = NoteRoot(id: "r1", kind: .reference, paths: ["/x"], name: "外部")
        let ws = NoteRoot.workspaceRoot(name: "笔记")
        let none = SidebarTree.build(notice: nil, hasLibrary: false, docs: [], workspaceName: "w",
                                     notes: [(ws, empty), (ref, NoteFolder.build([], rootName: "外部"))],
                                     boards: [], web: [], exercises: [])
        #expect(Self.ids(none) == ["§library", "§notes:r1", "§boards", "§webs"],
                "没库没日程、内建笔记空着不出现、引用源恒出现、画板 / 网页空也出现、没题没有习题段：\(Self.ids(none))")
        let notice = MirrorNotice.unsynced(URL(fileURLWithPath: "/m"), 2)
        let note = NoteItem(ref: NoteRef(sourceID: ws.id, relPath: "甲/一.md"))
        let ex = [ExerciseGroupNode(scope: .all, title: "全部", count: 3)]
        let full = SidebarTree.build(notice: notice, hasLibrary: true, docs: [Self.doc("a")], workspaceName: "w",
                                     notes: [(ws, NoteFolder.build([note], rootName: "笔记"))], boards: [], web: [], exercises: ex)
        #expect(Self.ids(full) == ["§notice", "schedule", "§library", "§notes:ws", "§boards", "§webs", "§exercises"])
        #expect(full.map(\.kind.segment) == [.notice, .schedule, .library, .notes, .boards, .web, .exercises], "段的顺序")
        let folder = full[3].children
        #expect(Self.ids(folder) == ["§folder:ws:甲"] && Self.ids(folder[0].children) == [TabContent.markdown(note.ref).rowID],
                "笔记按目录层级")
        #expect(folder[0].expansionKey == "ws:甲" && full[2].expansionKey == nil, "只有子目录 / 有章节的习题行记展开")
    }

    @Test func webPagesNewestFirstTiesKeepOrder() {
        let s = SidebarTree.web([Self.web("a", 1), Self.web("b", 3), Self.web("c", 1), Self.web("d", 2)])
        #expect(Self.ids(s[0].children) == ["web:b", "web:d", "web:a", "web:c"])
    }

    @Test func rowLooksTheSameUnlessWhatIsDrawnChanged() {
        let a = SidebarTree.Kind.doc(Self.doc("a", page: 1))
        #expect(a.looksSame(as: .doc(Self.doc("a", page: 9))), "读到别的页不重画")
        #expect(!a.looksSame(as: .doc(Self.doc("a", title: "新名"))), "改名要重画")
        let e = SidebarTree.Kind.exercise(.all, title: "全部", count: 3, done: 1)
        #expect(!e.looksSame(as: .exercise(.all, title: "全部", count: 3, done: 2)), "已做变了要重画")
        #expect(!a.looksSame(as: .boardSection))
    }

    // MARK: 增删挪

    @Test func diffStepsTurnOldIntoNew() {
        let cases: [([String], [String])] = [
            ([], ["a", "b"]), (["a", "b"], []), (["a", "b", "c"], ["a", "b", "c"]),
            (["a", "b", "c"], ["c", "a", "b"]), (["a", "b", "c"], ["b", "c", "a"]),
            (["a", "b", "c", "d"], ["d", "x", "b"]), (["a", "b"], ["x", "a", "y", "b", "z"]),
        ]
        for (old, new) in cases {
            var a = old
            let steps = SidebarDiff.steps(from: old, to: new)
            SidebarDiff.apply(steps, to: &a) { new[$0] }
            #expect(a == new, "\(old) → \(new)：做完是 \(a)")
        }
        #expect(SidebarDiff.steps(from: ["a", "b", "c"], to: ["a", "b", "c"]).isEmpty, "没变 = 一步不做")
        #expect(SidebarDiff.steps(from: ["a", "b", "c"], to: ["a", "c"]) == [.remove(1)], "删一行只删那一行")
        #expect(SidebarDiff.steps(from: ["a", "c"], to: ["a", "b", "c"]) == [.insert(1)], "插一行只插那一行")
        // 随机：打乱 + 增删
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            let pool = (0..<12).map { "n\($0)" }
            let old = Array(pool.shuffled(using: &rng).prefix(Int.random(in: 0...8, using: &rng)))
            let new = Array(pool.shuffled(using: &rng).prefix(Int.random(in: 0...8, using: &rng)))
            var a = old
            SidebarDiff.apply(SidebarDiff.steps(from: old, to: new), to: &a) { new[$0] }
            #expect(a == new, "\(old) → \(new)")
        }
    }

    // MARK: 上移 / 下移（F4）

    @Test func shiftKeepsGapsAndStopsAtTheEnds() {
        let g = ["a", "b", "c", "d", "e"]
        #expect(SidebarOrder.shift(g, selected: ["c"], up: true) == ["a", "c", "b", "d", "e"])
        #expect(SidebarOrder.shift(g, selected: ["c"], up: false) == ["a", "b", "d", "c", "e"])
        #expect(SidebarOrder.shift(g, selected: ["b", "d"], up: true) == ["b", "c", "d", "a", "e"], "不连续多选上移：间隔保持")
        #expect(SidebarOrder.shift(g, selected: ["b", "d"], up: false) == ["a", "e", "b", "c", "d"], "不连续多选下移")
        #expect(SidebarOrder.shift(g, selected: ["a", "c"], up: true) == nil, "到顶了")
        #expect(SidebarOrder.shift(g, selected: ["e"], up: false) == nil, "到底了")
        #expect(SidebarOrder.shift(g, selected: ["x"], up: true) == nil, "一样都没选中")
        // 填回整份书库：别的组不动
        let global = ["a", "x1", "b", "x2", "c"]
        let moved = SidebarOrder.shift(["a", "b", "c"], selected: ["c"], up: true)!
        #expect(SidebarOrder.fill(global, group: moved) == ["a", "x1", "c", "x2", "b"], "只换这一组占着的位置")
    }

    // MARK: 展开记忆（F5）

    @Test func expansionMemory() {
        var e = SidebarExpansion()
        e.expandFolder(source: "ws", path: "甲/乙/丙")
        #expect(e.expanded == ["ws:甲", "ws:甲/乙", "ws:甲/乙/丙"], "连同每一级祖先")
        e.expandFolder(source: "ws", path: "")
        #expect(e.expanded.count == 3, "源根不记")
        var c = SidebarExpansion(expanded: ["r1:A", "r1:A/B", "r2:A", "ws:X"])
        c.moveSource("r1", intoNotesFolder: "外部")
        #expect(c.expanded == ["ws:外部", "ws:外部/A", "ws:外部/A/B", "r2:A", "ws:X"], "转为导入：搬到 Notes/外部/ 底下照样开着：\(c.expanded)")
    }

    // MARK: 笔记拖进目录（F7）

    @Test func noteMovesOnlyNotesOfTheSameSourceNotAlreadyThere() {
        let n1 = TabContent.markdown(NoteRef(sourceID: "ws", relPath: "一.md")).rowID
        let n2 = TabContent.markdown(NoteRef(sourceID: "ws", relPath: "甲/二.md")).rowID
        let other = TabContent.markdown(NoteRef(sourceID: "r1", relPath: "三.md")).rowID
        #expect(SidebarTree.noteMoves([n1, n2], intoSource: "ws", folder: "甲").map(\.relPath) == ["一.md"], "已在目标目录的滤掉")
        #expect(SidebarTree.noteMoves([n1, other], intoSource: "ws", folder: "甲").isEmpty, "跨源 → 空")
        #expect(SidebarTree.noteMoves([n1, "some-pdf-id"], intoSource: "ws", folder: "甲").isEmpty, "混了 PDF → 空")
    }
}
