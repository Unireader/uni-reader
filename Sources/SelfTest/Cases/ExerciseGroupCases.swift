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

    /// 习题标签的章节与恢复（`EXERCISE-PLAN.md` 第 50、51 条与 §9.2 第 6 条，原写「待用户实测」）：
    /// 开着某一章时移除章节分级 → 标签换成整本书那一级；PDF 没有目录时「按目录分章节」弹一句说明；
    /// 习题标签存进标签存档、收掉后恢复出来还是那一组、停在原题。
    static func exerciseTabs(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared, let sb = x.c.selfTestSidebar, let folder = x.ws.folder else { throw SelfTestFailure("没有 AppDelegate / 侧栏") }
        let ws = x.ws, tag = String(UUID().uuidString.prefix(4)), ch = "自测章\(tag)"
        let r = try await x.app.mcp.catalog.call(name: "import_exercises", arguments: [
            "workspace": folder.path, "document_id": x.docId,
            "exercises": [["page": 40, "number": "章\(tag)-1", "type": "subjective", "stem": "一", "chapter": [ch]] as MCPObject,
                          ["page": 41, "number": "章\(tag)-2", "type": "subjective", "stem": "二", "chapter": [ch]] as MCPObject],
        ], context: MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true))
        let ids = (((r["structuredContent"] as? MCPObject)?["results"] as? [MCPObject]) ?? []).compactMap { $0["id"] as? String }
        guard ids.count == 2 else { throw SelfTestFailure("导题没成") }
        defer { try? ws.trashExercises(ids: ids) }
        let initial = Set(delegate.readerWindowControllers.map(ObjectIdentifier.init))
        defer {   // 恢复标签时其余几个是下一拍才开的：收拾时按「开始时不在的」一律关
            for c in delegate.readerWindowControllers where !initial.contains(ObjectIdentifier(c)) { x.dismiss(c) }
            x.c.tabs.focusWindow()
        }

        // 9.2-6：习题标签进存档、恢复出来还是那一组、停在原题
        let scope = ExerciseScope.chapter(x.docId, [ch])
        let (c1, tab1, deck) = try delegate.showExercises(scope, at: ids[1], mode: nil, in: ws, activate: false)
        await x.sleep(0.3)
        c1.tabs.persist()
        let key = "tabs:" + folder.standardizedFileURL.path
        let rec = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        let items = ((rec["items"] as? [String]) ?? []).compactMap(TabContent.init(storageKey:))
        x.check(items.contains(.exercises(scope)), "习题标签进了标签存档")
        if c1 !== x.c { x.dismiss(c1) }
        await x.sleep(0.3)
        UserDefaults.standard.set(rec, forKey: key)
        guard let host = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
        host.tabs.restoreTabs()
        _ = await x.wait(3) { ws.readers.all.contains { $0.tabs.tab.content == .exercises(scope) } }
        await x.sleep(0.4)
        let back = ws.readers.all.first { $0.tabs.tab.content == .exercises(scope) }
        x.check(back != nil && ExerciseDeck.shared(scope: scope, workspace: ws, entering: false).current?.id == ids[1],
                "恢复出来：还是那一组习题、停在原题")
        _ = tab1; _ = deck

        // 50：开着那一章时移除章节 → 标签换成整本书
        guard let chapterTab = back?.tabs.tab else { return }
        try sb.removeExerciseChapters(x.docId)
        await x.sleep(0.2)
        x.check(chapterTab.content == .exercises(.document(x.docId)), "移除章节：开着那一章的标签换成整本书那一级（\(chapterTab.tabTitle)）")
        x.check(ids.allSatisfy { ws.exercise(id: $0)?.chapter.isEmpty == true }, "题都不分章了")

        // 51：PDF 没有目录时「按目录分章节」弹一句说明
        guard let win = x.c.window else { return }
        sb.groupExercisesByTOC(x.docId)
        _ = await x.wait(3) { win.attachedSheet != nil }
        x.check(win.attachedSheet != nil, "PDF 没有目录：「按目录分章节」弹出说明")
        if let sheet = win.attachedSheet { win.endSheet(sheet) }
    }
}
#endif
