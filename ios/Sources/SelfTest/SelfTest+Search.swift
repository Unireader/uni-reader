#if DEBUG
import MarkdownEngineNative
import UIKit
import UniCore

/// 书库的搜索框：正文、题目、目录都搜得到，点开就到那一处。索引放在临时目录（`start()` 里设的）。
extension SelfTest {
    func librarySearch(_ split: WorkspaceSplitController, doc: String) async throws {
        let ws = split.workspace
        guard let notes = ws.folder?.appendingPathComponent("Notes") else { return }
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try Self.noteText.write(to: notes.appendingPathComponent("极限.md"), atomically: true, encoding: .utf8)
        ws.refreshNotes()
        _ = try importSamples(ws, doc: doc)
        guard let library = (split.viewController(for: .primary) as? UINavigationController)?.viewControllers.first as? LibraryViewController,
              let bar = library.navigationItem.searchController else { throw Stop(description: "没有书库的搜索框") }
        try ws.replaceCustomTOC(documentId: doc, items: [CustomTOCItem(page: 16, frac: 0, level: 0, title: "泰勒公式", seq: 0)])
        // 一本 300 页的：量建索引的时间与内存
        let big = try await importLong(into: ws, pages: 300)
        func type(_ q: String) {
            bar.searchBar.text = q
            library.updateSearchResults(for: bar)
        }
        func items(_ id: String) -> [QuickOpenItem] { library.search.groups.first { $0.id == id }?.items ?? [] }
        func content() -> [QuickOpenItem] { items("hits:content") }
        let began = Date(), before = MemoryDiag.footprintBytes()
        var peak = before
        type("zebra 287")
        check(await wait(40) { peak = max(peak, MemoryDiag.footprintBytes()); return content().contains { $0.target == .page(documentId: big, page: 286, term: "zebra") } },
              "300 页的书：搜得到第 287 页的字", content().map(\.title).joined(separator: "、"))
        let took = Date().timeIntervalSince(began), grown = (peak - before) / 1_048_576
        log(String(format: "· 建索引 %.1f 秒，内存最多涨 %d MB", took, grown))
        check(took < 20, "建索引不慢", String(format: "%.1f 秒", took))
#if !targetEnvironment(macCatalyst)   // Mac 上空着的内存多、分配得大方，量出来的数没有意义
        check(grown < 150, "建索引不吃内存", "\(grown) MB")
#endif
        check(await wait(20) { !library.search.groups.contains { $0.title != L("In Text") && $0.id == "hits:content" } }, "索引建完，段名不再写「还在建」")

        // 正文：打开停在那一页，词标出来
        type("Line 7 of page 23")
        check(await wait { content().contains { if case .page(let d, 22, _) = $0.target { return d == doc }; return false } }, "几个词都要出现：有第 23 页", "\(content().count) 条")
        type("lazy dog")
        _ = await wait { content().count > 10 }
        if split.isCollapsed { split.show(.primary) }
        await pause(0.8)
        shot("24-搜索")
        split.open(hit: .page(documentId: doc, page: 22, term: "quick"))
        check(await wait(8) { split.reader?.session.currentPageIndex == 22 && split.reader?.session.searchMatches.isEmpty == false }, "点正文命中：停在那一页", "第 \(split.reader?.session.currentPageIndex ?? -1) 页（0 起）")
        check(split.reader?.session.currentMatchIndex.flatMap { split.reader?.session.searchMatches[$0].page } == 22, "搜的词标在这一页上")
        await pause(0.4)
        shot("24a-搜到的页")
        split.reader?.close()

        // 笔记的一段
        type("第二个重要极限")
        check(await wait { content().contains { if case .notePlace = $0.target { return true }; return false } }, "笔记里的字搜得到", content().map(\.title).joined(separator: "、"))
        if let hit = content().first(where: { if case .notePlace = $0.target { return true }; return false }) {
            split.open(hit: hit.target)
            check(await wait { (split.detailTop as? MarkdownNoteViewController)?.editor.selectedText == "第二个重要极限" }, "点开：选中那几个字", (split.detailTop as? MarkdownNoteViewController).map { "\(hit.target)，选区 \($0.editor.selectedRange())，窗口 \($0.editor.window != nil)，正文里有 \($0.editor.text.contains("第二个重要极限"))" } ?? "没打开笔记")
            await pause(0.4)
            shot("24b-搜到的笔记")
            if let e = (split.detailTop as? MarkdownNoteViewController)?.editor, let r = e.rects(for: e.selectedRange()).first, let w = e.window {
                check(w.bounds.contains(e.convert(r, to: w)), "那几个字在屏幕上", "\(e.convert(r, to: w))")
            }
        }

        // 题目、目录
        type("可导必连续")
        check(await wait { !items("hits:\(QuickOpenMatch.Section.exercises.rawValue)").isEmpty }, "题干搜得到")
        if let x = items("hits:\(QuickOpenMatch.Section.exercises.rawValue)").first {
            split.open(hit: x.target)
            check(await wait { (split.detailTop as? ExerciseViewController)?.deck.current?.payload.stem.contains("可导必连续") == true }, "点开：停在那道题")
        }
        type("泰勒公式")
        check(await wait { items("hits:\(QuickOpenMatch.Section.toc.rawValue)").count == 1 }, "目录项搜得到")
        if let x = items("hits:\(QuickOpenMatch.Section.toc.rawValue)").first {
            split.open(hit: x.target)
            check(await wait(8) { split.reader?.session.currentPageIndex == 16 }, "点开：停在目录指的那一页", "第 \(split.reader?.session.currentPageIndex ?? -1) 页（0 起）")
        }
        type("没有这样的字xyzzy")
        await pause(0.6)
        check(library.search.groups.isEmpty && library.contentUnavailableConfiguration != nil, "搜不到：说没有结果")
        type("")
        check(library.search.groups.isEmpty && library.contentUnavailableConfiguration == nil, "清空搜索框：回到书库")
        split.reader?.close()
        try ws.trashDocument(id: big)
    }

    private func importLong(into ws: WorkspaceManager, pages: Int) async throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("长书.pdf"), page = CGRect(x: 0, y: 0, width: 595, height: 842)
        defer { try? FileManager.default.removeItem(at: url) }
        let text = (0..<35).map { "Row \($0): some ordinary words that fill the page of a textbook, again and again" }.joined(separator: "\n")
        try UIGraphicsPDFRenderer(bounds: page).writePDF(to: url) { c in
            for i in 1...pages {
                c.beginPage()
                ("zebra \(i)\n" + text as NSString).draw(in: page.insetBy(dx: 50, dy: 50), withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
            }
        }
        return try await ws.importPDF(at: url).0.id
    }
}
#endif
