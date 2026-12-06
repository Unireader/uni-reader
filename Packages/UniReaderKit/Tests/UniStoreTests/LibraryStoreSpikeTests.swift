import Foundation
import Testing
@testable import UniStore

/// LibraryStore DAO 回归测试。
/// （由 `spike/store-test.swift` 迁来，2026-12-05，清理方案 §2.4。）
@Suite struct LibraryStoreSpikeTests {
    @Test func libraryStoreSpike() throws {

        // 直接驱动 `UniStore` 的 DAO 逻辑（findOrCreate 去重 / mergeDocument 合并 / notes）。
        var pass = 0, fail = 0
        func check(_ cond: Bool, _ msg: @autoclosure () -> String, sourceLocation: SourceLocation = #_sourceLocation) {
            if cond { pass += 1 } else { fail += 1 }
            #expect(cond, Comment(rawValue: msg()), sourceLocation: sourceLocation)
        }

        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ws_test_\(UInt64.random(in: 0..<1_000_000))")
        try? FileManager.default.removeItem(at: tmp)
        try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = try LibraryStore(workspaceFolder: tmp)
        try store.setWorkspaceName("Test WS")
        check(store.workspaceName == "Test WS", "workspace name 写入/读回")

        // workspace_id（离线镜像的身份，OFFLINE-MIRROR-PLAN.md §5.1）：**懒建**，不在 migrate 里种
        check(store.workspaceId == nil, "新库默认没有 workspace_id（不塞进 migrate：绝大多数工作区永不做镜像）")
        let wsid = try store.ensureWorkspaceId()
        check(UUID(uuidString: wsid) != nil, "ensureWorkspaceId 生成合法 UUID")
        check(try store.ensureWorkspaceId() == wsid, "ensureWorkspaceId 幂等（再调不换 id —— 换了就等于把镜像的血缘切断）")
        check(store.workspaceId == wsid, "workspaceId 读回一致")

        // 1) 新建
        let (d1, v1) = try store.findOrCreate(hash: "h1", title: "DocA", pageCount: 10, path: "/tmp/a.pdf")
        check(d1.title == "DocA" && v1.contentHash == "h1", "findOrCreate 新建 document+variant")

        // 2) 同 hash 再来（不同路径）→ 复用 document，追加 location
        let (d1b, v1b) = try store.findOrCreate(hash: "h1", title: "DocA", pageCount: 10, path: "/tmp/a-copy.pdf")
        check(d1b.id == d1.id && v1b.id == v1.id, "同 hash 复用同一 document/variant（去重）")
        check(try store.locations(variantId: v1.id).count == 2, "同 hash 不同路径 → variant 下 2 个 location")

        // 3) 同 hash 同路径 → 不重复加 location
        _ = try store.findOrCreate(hash: "h1", title: "DocA", pageCount: 10, path: "/tmp/a.pdf")
        check(try store.locations(variantId: v1.id).count == 2, "同 hash 同路径 → location 不重复")

        // 4) 不同 hash → 新 document
        let (d2, _) = try store.findOrCreate(hash: "h2", title: "DocB", pageCount: 12, path: "/tmp/b.pdf")
        check(d2.id != d1.id, "不同 hash → 新 document")
        check(try store.allDocuments().count == 2, "此时共 2 个 document")

        // 5) 「关联为同一文档」（侧栏右键 → `WorkspaceManager.mergeDocuments`）：d2 并入 d1（多 hash 合并）→ d2 删掉
        check(try store.mergeDocument(sourceId: d2.id, intoTargetId: d1.id), "mergeDocument 返回成功")
        check(try store.allDocuments().count == 1, "合并后只剩 1 个 document")
        check(try store.variants(documentId: d1.id).count == 2, "d1 现在有 2 个 variant（h1+h2）")
        check(try store.locations(documentId: d1.id).count == 3, "d1 跨版本共 3 个 location（a,a-copy,b）")
        check(try store.document(id: d2.id) == nil, "空的源 document 已删除")

        // 6) 打开探测：h2 的 variant 仍能通过 d1 查到
        check(try store.variant(hash: "h2")?.documentId == d1.id, "h2 variant 现归属 d1")

        // 7) notes：upsert + 读取 + 更新
        let now = Date()
        var n = LibNote(id: UUID().uuidString, documentId: d1.id, kind: 2, page: 3,
                        anchor: CGRect(x: 1, y: 2, width: 3, height: 4),
                        payload: Data("{\"pts\":[[0.1,0.2,0.5]]}".utf8), createdAt: now, updatedAt: now)
        try store.upsertNote(n)
        check(try store.notes(documentId: d1.id).count == 1, "note 写入后可读")
        check(try store.notes(documentId: d1.id, page: 3).count == 1, "按 page 过滤 note")
        check(try store.notes(documentId: d1.id, page: 5).isEmpty, "别的 page 无 note")
        n.page = 7; n.updatedAt = Date()
        try store.upsertNote(n)   // 同 id → 更新
        check(try store.notes(documentId: d1.id).count == 1, "同 id upsert 不新增")
        check(try store.notes(documentId: d1.id, page: 7).count == 1, "note.page 已更新为 7")
        let got = try store.notes(documentId: d1.id).first!
        check(got.anchor == CGRect(x: 1, y: 2, width: 3, height: 4) && got.payload == Data("{\"pts\":[[0.1,0.2,0.5]]}".utf8),
              "note anchor/payload 往返一致")

        // 7a) 按 kind 过滤（开文档的热路径：五个 loader 各取一类，别再整表读五遍）
        var hi = LibNote(id: UUID().uuidString, documentId: d1.id, kind: 3, page: 3,
                         anchor: .zero, payload: Data("{}".utf8), createdAt: now, updatedAt: now)
        try store.upsertNote(hi)
        check(try store.notes(documentId: d1.id).count == 2, "两类各一条")
        check(try store.notes(documentId: d1.id, kind: 2).count == 1, "kind=2 只取笔迹")
        check(try store.notes(documentId: d1.id, kind: 3).first?.id == hi.id, "kind=3 只取高亮")
        check(try store.notes(documentId: d1.id, kind: 4).isEmpty, "没有的 kind 返回空")
        hi.page = 1
        try store.upsertNote(hi)
        check(try store.notes(documentId: d1.id, kind: 3).map(\.page) == [1], "kind 过滤保持 page ASC 排序")
        try store.deleteNote(id: hi.id)

        // 7a2) ISO 时间戳：规范形态走手写解析，必须与 ISO8601DateFormatter 逐位一致（见 `ISO.date`）
        let refFmt: ISO8601DateFormatter = {
            let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
        }()
        func sameDate(_ s: String) -> Bool {
            switch (ISO.date(s), refFmt.date(from: s)) {
            case (nil, nil): return true
            case let (a?, b?): return abs(a.timeIntervalSince1970 - b.timeIntervalSince1970) < 0.0005
            default: return false
            }
        }
        check(["1970-01-01T00:00:00.000Z", "1969-12-31T23:59:59.999Z", "2000-02-29T12:00:00.500Z",
               "2024-02-29T23:59:59.999Z", "2100-03-01T00:00:00.000Z", "1900-01-01T00:00:00.000Z",
               "2026-09-02T01:52:43.855Z"].allSatisfy(sameDate), "ISO 规范形态：手写解析 == formatter")
        check(["2026-09-02T01:52:43Z", "2026-09-02T01:52:43.855+08:00", "2026-09-02 01:52:43.855Z",
               "2026-13-02T01:52:43.855Z", "2026-09-32T01:52:43.855Z", "2026-09-02T25:52:43.855Z",
               "2026-12-31T23:59:60.000Z", "", "x"].allSatisfy(sameDate), "ISO 非规范形态：回落 formatter，结论一致")
        let rt = Date(timeIntervalSince1970: 1_788_000_000.123)
        check(ISO.date(ISO.string(rt)).map { abs($0.timeIntervalSince(rt)) < 0.0005 } == true, "ISO string → date 往返")

        // 7b) 阅读进度往返（含缩放倍率 + 横向比例，schema v5）
        try store.updateProgress(documentId: d1.id, page: 5, frac: 0.375, zoom: 1.75, hfrac: 0.4)
        let dp = try store.document(id: d1.id)!
        check(dp.readPage == 5 && abs(dp.readFrac - 0.375) < 1e-9, "阅读进度写入/读回")
        check(abs(dp.readZoom - 1.75) < 1e-9, "缩放倍率写入/读回")
        check(abs(dp.readHFrac - 0.4) < 1e-9, "横向比例写入/读回")

        // 7c) 工作区内 location（相对路径）增删
        let wsLoc = try store.addLocation(variantId: v1.id, path: "PDFs/copy.pdf", inWorkspace: true)
        check(try store.inWorkspaceLocations(documentId: d1.id).count == 1, "inWorkspace location 计入")
        check(try store.inWorkspaceLocations(documentId: d1.id).first?.inWorkspace == true, "inWorkspace 标志正确")
        try store.removeLocation(id: wsLoc.id)
        check(try store.inWorkspaceLocations(documentId: d1.id).isEmpty, "removeLocation 后工作区副本清空")

        // 7d) addVariant：给 d1 加第三版本 h3
        _ = try store.addVariant(documentId: d1.id, hash: "h3", pageCount: 10, path: "/tmp/c.pdf")
        check(try store.variant(hash: "h3")?.documentId == d1.id, "addVariant 归属 d1")
        check(try store.variants(documentId: d1.id).count == 3, "d1 现有 3 个 variant")

        // 7e) mergeDocument：新建 d3(带 note) 并入 d1 → d3 消失、其 note 归 d1
        let (d3, _) = try store.findOrCreate(hash: "h9", title: "DocC", pageCount: 8, path: "/tmp/d.pdf")
        try store.upsertNote(LibNote(id: UUID().uuidString, documentId: d3.id, kind: 0, page: 1,
                                     anchor: .zero, payload: Data("x".utf8), createdAt: Date(), updatedAt: Date()))
        check(try store.mergeDocument(sourceId: d3.id, intoTargetId: d1.id), "mergeDocument 成功")
        check(try store.document(id: d3.id) == nil, "mergeDocument 后源文档删除")
        check(try store.variant(hash: "h9")?.documentId == d1.id, "被并入的 variant 归 d1")
        check(try store.notes(documentId: d1.id).contains { $0.page == 1 }, "被并入文档的 note 归 d1")

        // 7f) 一级分组（schema v11）：设置 / 读回 / 整组改名 / 解散
        try store.setGroup(documentId: d1.id, group: "数学")
        check(try store.document(id: d1.id)?.group == "数学", "分组写入/读回")
        let (d4, _) = try store.findOrCreate(hash: "h10", title: "DocD", pageCount: 6, path: "/tmp/e.pdf")
        check(d4.group.isEmpty, "新文档默认未分组")
        try store.setGroup(documentId: d4.id, group: "数学")
        try store.renameGroup(from: "数学", to: "物理")
        check(try store.document(id: d1.id)?.group == "物理" && store.document(id: d4.id)?.group == "物理", "整组改名")
        try store.renameGroup(from: "物理", to: "")
        check(try store.document(id: d1.id)?.group.isEmpty == true, "解散分组 → 未分组")

        // 7g) 手动排序（侧栏拖拽，2026-09-03）：sort_order 写入 → allDocuments 按它排；0 = 没排过，排在最前
        let (d5, _) = try store.findOrCreate(hash: "h11", title: "DocE", pageCount: 7, path: "/tmp/f.pdf")
        check(d4.sortOrder == 0 && d5.sortOrder == 0, "新文档 sort_order 默认 0（= 没排过）")
        try store.setSortOrder(documentId: d4.id, order: 1)
        try store.setSortOrder(documentId: d5.id, order: 2)
        try store.setSortOrder(documentId: d1.id, order: 3)
        check(try store.allDocuments().map(\.id) == [d4.id, d5.id, d1.id], "allDocuments 按 sort_order 升序")
        try store.setSortOrder(documentId: d1.id, order: 1)
        try store.setSortOrder(documentId: d4.id, order: 3)
        check(try store.allDocuments().map(\.id) == [d1.id, d5.id, d4.id], "重排后顺序跟着变")
        try store.setSortOrder(documentId: d5.id, order: 0)
        check(try store.allDocuments().first?.id == d5.id, "sort_order=0（没排过）排在最前")
        try store.setSortOrder(documentId: d5.id, order: 2)
        try store.deleteDocument(id: d5.id)
        try store.deleteDocument(id: d4.id)

        // 8) 级联删除：删 document → variant/location/note 全清
        try store.deleteDocument(id: d1.id)
        check(try store.allDocuments().isEmpty, "删 document 后无文档")
        check(try store.variant(hash: "h1") == nil && store.variant(hash: "h2") == nil, "variant 级联删除")
        check(try store.notes(documentId: d1.id).isEmpty, "note 级联删除")

        print("\n结果：\(pass) 通过，\(fail) 失败")
    }
}
