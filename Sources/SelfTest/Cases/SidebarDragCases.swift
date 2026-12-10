#if DEBUG
import AppKit
import UniCore
import UniStore

/// 侧栏拖拽排序（`SIDEBAR-DRAG-PLAN.md` 清单 69～72，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 用假的拖放信息（源 = 侧栏的大纲视图、剪贴板里放着行的选中键）喂给侧栏自己的 `validateDrop` / `acceptDrop`——
/// 书库分组里换位置、多选一起拖、拖到别的组放不下；笔记目录里只在笔记间换、子目录不动、新建的在最前；
/// 画板换位置、新建的在最前、顺序写进库；习题顶层换位置、侧栏没有空白行、发给平板的顺序同侧栏。
/// 「系统让出空位、放下的动画」那一半是系统画的，归观感。
@MainActor
enum SidebarDragCases {
    static func sidebarDrag(_ x: SelfTestContext) async throws {
        guard let sb = x.c.selfTestSidebar else { throw SelfTestFailure("没有侧栏") }
        let ws = x.ws, tag = String(UUID().uuidString.prefix(4))
        let exerciseOrder0 = ws.exerciseGroups().map(\.scope.key)
        var cleanups: [() -> Void] = []
        defer {
            cleanups.reversed().forEach { $0() }
            try? ws.setExerciseOrder(exerciseOrder0)
        }
        func settle() async { await x.sleep(0.15); _ = sb.selfTestMismatch() }
        func drags(_ ids: [String]) -> [String] { ids.filter { !$0.hasPrefix("§") } }

        // 69：书库分组里换位置、多选一起拖、跨组放不下
        let group = "自测拖拽\(tag)", dir = x.out.appendingPathComponent("data/drag-\(tag)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var docs: [String] = []
        for i in 1...3 {
            let u = dir.appendingPathComponent("拖拽书\(i)-\(tag).pdf")
            try Fixtures.makeTextPDF(at: u, pages: 2)
            docs.append(try await ws.importPDF(at: u).document.id)
        }
        cleanups.append { for d in docs { try? ws.trashDocument(id: d) } }
        ws.setGroup(ids: docs, group: group)
        await settle()
        let gid = "§group:" + group
        sb.selfTestExpand(gid)
        let before = sb.selfTestChildren(gid) ?? []
        x.check(Set(before) == Set(docs), "前提：分组里是这三本（\(before.count) 行）")
        var r = sb.selfTestDrop([before[2]], into: gid, at: 0)
        await settle()
        x.check(r.allowed && r.accepted && sb.selfTestChildren(gid) == [before[2], before[0], before[1]], "书库分组：第三本拖到最前")
        r = sb.selfTestDrop([before[0], before[1]], into: gid, at: 0)
        await settle()
        x.check(r.accepted && sb.selfTestChildren(gid) == [before[0], before[1], before[2]], "多选两本一起拖到最前：两本保持先后、整批挪")
        x.check(ws.documentsInSidebarOrder.map(\.id).filter(docs.contains) == [before[0], before[1], before[2]], "新顺序写进库（重读书库顺序一致）")
        r = sb.selfTestDrop([before[0]], into: "§boards", at: 0)
        x.check(!r.allowed, "拖到别的组：放不下")
        x.check(!sb.selfTestCanDrag([before[0], x.docId]), "跨组多选：拖不起来")

        // 71：画板换位置、新建的在最前、顺序写进库
        var boards: [BoardNote] = []
        for i in 1...3 { boards.append(try ws.createBoard(title: "自测拖拽画板\(i)-\(tag)")); await x.sleep(0.05) }
        cleanups.append { for b in boards { try? ws.trashBoard(id: b.id) } }
        await settle()
        sb.selfTestExpand("§boards")
        let rows = { (sb.selfTestChildren("§boards") ?? []).filter { id in boards.contains { TabContent.board($0.id).rowID == id } } }
        let b = boards.map { TabContent.board($0.id).rowID }
        x.check(sb.selfTestChildren("§boards")?.first == b[2], "新建的画板在最前")
        r = sb.selfTestDrop([b[0]], into: "§boards", at: 0)
        await settle()
        x.check(r.accepted && rows() == [b[0], b[2], b[1]], "画板：最早那块拖到最前（\(rows())）")
        ws.refreshBoards()
        await settle()
        x.check(ws.boardOrder.first == boards[0].id.uuidString && rows() == [b[0], b[2], b[1]], "顺序写进库：重读画板后还是这个顺序")

        // 70：笔记目录里只在笔记间换、子目录不动、新建的在最前
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        let folder = "自测拖拽笔记\(tag)"
        func create(_ title: String, in f: String) async throws {
            _ = try await x.app.mcp.catalog.call(name: "create_markdown",
                                                 arguments: ["workspace": ws.folder?.path ?? "", "title": title, "folder": f, "text": "# \(title)\n"], context: ctx)
            await x.sleep(0.05)
        }
        try await create("子目录里的", in: folder + "/子目录")
        for i in 1...3 { try await create("笔记\(i)", in: folder) }
        cleanups.append {   // 内建笔记目录在工作区包里的 Notes/ 底下
            if let root = ws.folder { try? FileManager.default.removeItem(at: root.appendingPathComponent("Notes/" + folder)) }
            ws.refreshNotes()
        }
        await settle()
        guard let fid = sb.selfTestFindID({ $0.hasPrefix("§folder:") && $0.hasSuffix(":" + folder) }) else {
            x.check(false, "侧栏里没有那个笔记目录"); return
        }
        if let src = sb.selfTestFindID({ id in id.hasPrefix("§notes:") && fid.hasPrefix("§folder:" + id.dropFirst("§notes:".count) + ":") }) { sb.selfTestExpand(src) }
        sb.selfTestExpand(fid)
        let n0 = sb.selfTestChildren(fid) ?? []
        let notes = drags(n0)
        x.check(n0.first?.hasPrefix("§folder:") == true, "子目录排在笔记前面")
        x.check(notes.count == 3, "前提：这一层三篇笔记")
        r = sb.selfTestDrop([notes[2]], into: fid, at: 0)   // 放到子目录前面：夹回笔记那一段的头上
        await settle()
        let n1 = sb.selfTestChildren(fid) ?? []
        x.check(r.accepted && n1.first?.hasPrefix("§folder:") == true && drags(n1) == [notes[2], notes[0], notes[1]],
                "笔记拖到最前：只在笔记间换，子目录还在最前")
        try await create("笔记4", in: folder)   // 这一层已经存过顺序：新建的排最前
        await settle()
        let n2 = drags(sb.selfTestChildren(fid) ?? [])
        x.check(n2.count == 4 && n2.first?.contains("笔记4") == true && Array(n2.dropFirst()) == [notes[2], notes[0], notes[1]],
                "新建的笔记在这一层最前、别的顺序不动（\(n2.map { $0.suffix(8) })）")

        // 72：习题顶层换位置，侧栏没有空白行，发给平板的顺序同侧栏；章节拖不起来
        var exIds: [String] = []
        let looseGroup = "自测分组\(tag)"
        for (doc, ch) in [(x.docId, ["自测章\(tag)"]), (docs[0], []), (nil, [])] as [(String?, [String])] {
            var q: MCPObject = ["number": "拖\(tag)", "type": "subjective", "stem": "拖拽"]
            if doc != nil { q["page"] = 1 }
            if !ch.isEmpty { q["chapter"] = ch }
            var args: MCPObject = ["workspace": ws.folder?.path ?? "", "exercises": [q]]
            if let doc { args["document_id"] = doc; args["chapters"] = "none" } else { args["group"] = looseGroup }   // 不关联 PDF：存进一个分组
            let res = try await x.app.mcp.catalog.call(name: "import_exercises", arguments: args, context: ctx)
            exIds += (((res["structuredContent"] as? MCPObject)?["results"] as? [MCPObject]) ?? []).compactMap { $0["id"] as? String }
        }
        cleanups.append { try? ws.trashExercises(ids: exIds) }
        await settle()
        sb.selfTestExpand("§exercises")
        let book = ExerciseScope.document(x.docId).rowID
        sb.selfTestExpand(book)
        if let chapter = sb.selfTestChildren(book)?.first(where: { ExerciseScope(rowID: $0)?.chapterPath != nil }) {
            x.check(!sb.selfTestCanDrag([chapter]), "章节那一行拖不起来")
        } else { x.check(false, "书底下没有章节那一行（\(sb.selfTestChildren(book) ?? [])）") }
        let e0 = sb.selfTestChildren("§exercises") ?? []
        // 每一行都能拖，含不关联 PDF 的分组（用户 2026-12-10 定：原来拖不起来，拖别的行之后还会跳到最前）
        let tops = drags(e0)
        let groupRow = ExerciseScope.chapter(ExerciseScope.looseId, [looseGroup]).rowID
        x.check(tops.contains(groupRow) && tops.allSatisfy { sb.selfTestCanDrag([$0]) }, "习题顶层每一行都能拖，含不关联 PDF 的分组（\(tops.map { $0.suffix(10) })）")
        guard tops.count >= 3, tops.contains(groupRow) else { x.check(false, "习题顶层不够三行 / 没有那个分组"); return }
        r = sb.selfTestDrop([groupRow], into: "§exercises", at: e0.firstIndex(of: tops[0]) ?? 0)
        await settle()
        let e1 = drags(sb.selfTestChildren("§exercises") ?? [])
        x.check(r.accepted && e1.first == groupRow && e1.count == tops.count, "习题顶层：分组那一行拖到最前、行数不变（\(e1.map { $0.suffix(10) })）")
        // 再拖别的一行：分组待在原处，不跳位
        let mover = e1.last!, at = (sb.selfTestChildren("§exercises") ?? []).firstIndex(of: e1[1]) ?? 1
        r = sb.selfTestDrop([mover], into: "§exercises", at: at)
        await settle()
        let e2 = drags(sb.selfTestChildren("§exercises") ?? [])
        x.check(r.accepted && e2.first == groupRow && e2.count == tops.count && e2[1] == mover,
                "再把最后一行拖到第二：它到第二、分组还在最前（\(e2.map { $0.suffix(10) })）")
        x.check(ws.exerciseOrder.contains(ExerciseScope.chapter(ExerciseScope.looseId, [looseGroup]).key), "分组的位置存进了顺序")
        x.check(sb.selfTestMismatch() == nil, "放下后侧栏和重建的树一致（没有空白行）")
        let pad = ws.exerciseGroups().map(\.scope.rowID)
        x.check(pad == e2.filter(pad.contains), "发给平板的习题顺序同侧栏（\(pad.count) 组）")
    }
}
#endif
