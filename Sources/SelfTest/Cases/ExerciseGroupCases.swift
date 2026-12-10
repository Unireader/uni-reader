#if DEBUG
import AppKit
import UniCore
import UniStore

/// 不关联 PDF 的习题分组（`EXERCISE-PLAN.md §33.8` 第 1、2、3、5 条，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// Agent 出题存到分组 → 能练、「原题」「到原页」灰；同分组同题号再导 = 更新，另一分组同题号各是各的；
/// 分组改名后开着的标签标题跟着换，改成已有名字两组合并；换组 / 移出分组。
@MainActor
enum ExerciseGroupCases {
    static func exerciseGroups(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws, tag = String(UUID().uuidString.prefix(4))
        let g1 = "自测分组甲\(tag)", g2 = "自测分组乙\(tag)", g3 = "自测分组丙\(tag)"
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        func importTo(_ group: String, _ items: [MCPObject]) async throws -> MCPObject {
            let r = try await x.app.mcp.catalog.call(name: "import_exercises", arguments: [
                "workspace": ws.folder?.path ?? "", "group": group, "exercises": items,
            ], context: ctx)
            return (r["structuredContent"] as? MCPObject) ?? [:]
        }
        func q(_ n: String, _ stem: String) -> MCPObject { ["number": n, "type": "subjective", "stem": stem] }
        func inGroup(_ g: String) -> [Exercise] { ws.exercises(in: .chapter(ExerciseScope.looseId, [g])) }
        var made: [String] = []
        defer { if !made.isEmpty { try? ws.trashExercises(ids: made) } }

        // 第 2 条：同分组同题号再导 = 更新；另一分组同题号各是各的
        _ = try await importTo(g1, [q("1", "第一版"), q("2", "第二题")])
        let again = try await importTo(g1, [q("1", "改过的第一版")])
        _ = try await importTo(g2, [q("1", "乙组的第一题")])
        made = (inGroup(g1) + inGroup(g2)).map(\.id)
        x.check(inGroup(g1).count == 2 && again["updated"] as? Int == 1 && inGroup(g1).contains { $0.payload.stem == "改过的第一版" },
                "同分组同题号再导：更新那一道、不多一道（甲组 \(inGroup(g1).count) 道）")
        x.check(inGroup(g2).count == 1 && inGroup(g2).first?.payload.stem == "乙组的第一题", "另一分组同题号：各是各的")

        // 第 1 条：分组能练，「原题」「到原页」灰
        let (c, tab, _) = try delegate.showExercises(.chapter(ExerciseScope.looseId, [g1]), at: nil, mode: nil, in: ws, activate: false)
        defer { if c !== x.c { x.dismiss(c) } else { tab.select(x.docId) }; x.c.tabs.focusWindow() }
        var page: ExerciseTabView?
        _ = await x.wait(3) { page = c.selfTestPage as? ExerciseTabView; return page != nil }
        guard let practice = page?.selfTestPractice else { throw SelfTestFailure("练习页没出来") }
        await x.sleep(0.3)
        x.check(!practice.originalButton.isEnabled && !practice.sourceButton.isEnabled, "分组里的题能练：「原题」「到原页」都灰着")

        // 第 3 条：改名 → 开着的标签标题跟着换；改成已有名字 → 两组合并（走侧栏问到名字之后那一步）
        guard let sb = x.c.selfTestSidebar else { throw SelfTestFailure("侧栏不在") }
        try sb.renameExerciseGroup(g1, to: g3)
        await x.sleep(0.3)
        x.check(inGroup(g3).count == 2 && inGroup(g1).isEmpty, "分组改名：题都到了新名字下")
        x.check(tab.tabTitle.contains(g3), "开着的标签标题跟着换（\(tab.tabTitle)）")
        try sb.renameExerciseGroup(g2, to: g3)
        x.check(inGroup(g3).count == 3 && inGroup(g2).isEmpty, "改成已有的名字：两组合并（\(inGroup(g3).count) 道）")

        // 第 5 条：换组 / 移出分组（列表右键「移到分组 ›」走的就是它）
        guard let one = inGroup(g3).first else { return }
        try ws.setExerciseGroup(ids: [one.id], g1)
        x.check(inGroup(g1).map(\.id) == [one.id] && inGroup(g3).count == 2, "换到另一分组（新建的）")
        try ws.setExerciseGroup(ids: [one.id], "")
        x.check(inGroup(g1).isEmpty && ws.exercise(id: one.id)?.chapter.first != g1, "移出分组")
    }
}
#endif
