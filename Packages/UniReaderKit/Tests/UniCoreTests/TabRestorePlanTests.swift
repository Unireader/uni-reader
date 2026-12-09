import Foundation
import Testing
@testable import UniCore

/// 冷启动恢复标签组的计划（`TabRestorePlan.make`，清理方案 65.3 / `app-session.md` F18）。
@Suite struct TabRestorePlanTests {
    let a = NoteRef(sourceID: "s", relPath: "甲/一.md"), b = NoteRef(sourceID: "s", relPath: "甲/二.md")
    let c = NoteRef(sourceID: "s", relPath: "乙/三.md")

    /// 笔记按目录分共用槽，PDF 一个槽，其余不分共用。
    func slot(_ t: TabContent) -> String? {
        switch t {
        case .markdown(let r): return "md|" + (r.relPath as NSString).deletingLastPathComponent
        case .pdf: return "pdf|"
        default: return nil
        }
    }
    func plan(_ items: [TabContent], active: TabContent?, shared: [TabContent]? = nil, max: Int = 8,
              canShow: (TabContent) -> Bool = { _ in true }) -> TabRestorePlan? {
        TabRestorePlan.make(items: items.map(\.storageKey), active: active?.storageKey, shared: shared?.map(\.storageKey),
                            max: max, canShow: canShow, shareSlot: slot)
    }

    @Test func activeGoesIntoThisWindowAndTheRestKeepTheirSides() throws {
        let p = try #require(plan([.pdf(documentID: "D1"), .markdown(a), .schedule, .web("W")], active: .schedule))
        #expect(p.active.content == .schedule)
        #expect(p.before.map(\.content) == [.pdf(documentID: "D1"), .markdown(a)], "左边的按原顺序")
        #expect(p.after.map(\.content) == [.web("W")])
        #expect(p.count == 4)
    }

    @Test func activeMissingFallsBackToTheFirst() throws {
        let p = try #require(plan([.markdown(a), .schedule], active: .web("不在列表里")))
        #expect(p.active.content == .markdown(a) && p.before.isEmpty && p.after.map(\.content) == [.schedule])
        let q = try #require(plan([.markdown(a), .schedule], active: nil))
        #expect(q.active.content == .markdown(a), "存档里没有活动项：第一项")
    }

    @Test func unreachableAndBadKeysAreDroppedThenTruncated() throws {
        let items = (1...12).map { TabContent.pdf(documentID: "D\($0)") }
        let p = try #require(TabRestorePlan.make(
            items: ["乱写", "board:不是UUID"] + items.map(\.storageKey), active: "pdf:D11", shared: [], max: 8,
            canShow: { $0 != .pdf(documentID: "D2") }, shareSlot: { _ in nil }))
        #expect(p.count == 8, "超过上限截断")
        #expect(([p.active] + p.before + p.after).map(\.content).contains(.pdf(documentID: "D2")) == false, "打不开的不恢复")
        #expect(p.active.content == .pdf(documentID: "D1"), "活动项被截掉了：退回第一项")
        #expect(plan([.markdown(a)], active: nil, canShow: { _ in false }) == nil, "一个都开不出来：nil")
        #expect(plan([], active: nil) == nil)
    }

    @Test func sharedMarksFollowTheRecord() throws {
        let p = try #require(plan([.markdown(a), .markdown(b), .markdown(c), .schedule], active: .markdown(b),
                                  shared: [.markdown(b), .schedule]))
        #expect(p.active.shareKey == "md|甲", "记录里标了共用的")
        #expect(p.before[0].shareKey == nil, "同目录没标的：独立")
        #expect(p.after.map(\.shareKey) == [nil, nil], "别的目录没标的独立；日程不分共用，记录里有也不标")
    }

    /// v0.3.40 之前的存档没有 `shared`：每个目录按开的顺序第一个算共用——先本窗口那个，再左边、再右边。
    @Test func oldRecordsMarkTheFirstPerFolderInOpeningOrder() throws {
        let p = try #require(plan([.markdown(a), .markdown(b), .markdown(c), .pdf(documentID: "D1")], active: .markdown(b), shared: nil))
        #expect(p.active.shareKey == "md|甲", "本窗口那个先开，占了「甲」")
        #expect(p.before.map(\.shareKey) == [nil], "同目录左边那个就不是了")
        #expect(p.after.map(\.shareKey) == ["md|乙", "pdf|"], "别的目录、PDF 各自第一个")
    }
}
