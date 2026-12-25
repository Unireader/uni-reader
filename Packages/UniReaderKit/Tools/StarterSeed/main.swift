import Foundation
#if os(macOS)
import PDFKit
import UniCore
import UniStore

// 生成随 App 一起发的示例工作区（`docs/STARTER-WORKSPACE.md`）。由 `starter/build.py` 调：它先印好 PDF、放好笔记，
// 再把要写进库的东西列成 JSON 交过来。这里用 App 自己的模型和存储层写库，格式就不会和 App 对不上；
// 高亮、批注、下划线按文字在 PDF 里的实际位置落。
//
//   swift run --package-path Packages/UniReaderKit StarterSeed <spec.json>

struct Spec: Decodable {
    struct Stroke: Decodable { let color: InkColor; let width: Double; let type: PenBrushType; let points: [[Double]] }
    /// 第几页（0 起）上的哪几个字。
    struct Quote: Decodable {
        let page: Int, text: String
        init(from d: Decoder) throws { var c = try d.unkeyedContainer(); page = try c.decode(Int.self); text = try c.decode(String.self) }
    }
    struct Mark: Decodable {
        let page: Int, frac: Double, title: String
        init(from d: Decoder) throws {
            var c = try d.unkeyedContainer()
            page = try c.decode(Int.self); frac = try c.decode(Double.self); title = try c.decode(String.self)
        }
    }
    let folder: String, pdf: String, title: String, pageSize: [Double], pageCount: Int
    let underline: Quote, highlight: Quote, quote: Quote, note: String, notePinX: Double, bookmark: Mark
    let page4: [Stroke], boardTitle: String, board: [Stroke]
}

func fail(_ s: String) -> Never {
    FileHandle.standardError.write(Data("StarterSeed：\(s)\n".utf8))
    exit(1)
}

/// 这几个字在页面上的逐行框（归一化，左上原点）。跨行的也认：比的时候两边都去掉空白，再换回原来的下标。
func rects(_ q: Spec.Quote, in doc: PDFDocument) -> [CGRect] {
    guard let page = doc.page(at: q.page), let text = page.string.map({ Array($0.utf16) }) else { fail("第 \(q.page + 1) 页没有文字") }
    let blank: (UInt16) -> Bool = { [0x20, 0x0A, 0x0D, 0xA0].contains($0) }
    let kept = text.indices.filter { !blank(text[$0]) }, want = Array(q.text.utf16).filter { !blank($0) }
    let hits = kept.indices.dropLast(want.count - 1).filter { i in want.indices.allSatisfy { text[kept[i + $0]] == want[$0] } }
    guard hits.count == 1 else { fail("「\(q.text)」在第 \(q.page + 1) 页出现了 \(hits.count) 次，要恰好 1 次") }
    let from = kept[hits[0]], to = kept[hits[0] + want.count - 1]
    guard let hit = page.selection(for: NSRange(location: from, length: to - from + 1)) else { fail("「\(q.text)」选不中") }
    let box = page.bounds(for: .cropBox)
    return hit.selectionsByLine().map { line in
        let r = line.bounds(for: page)
        return CGRect(x: (r.minX - box.minX) / box.width, y: (box.maxY - r.maxY) / box.height, width: r.width / box.width, height: r.height / box.height)
    }
}

func build(_ s: Spec) throws {
    let root = URL(fileURLWithPath: s.folder), source = URL(fileURLWithPath: s.pdf)
    guard let doc = PDFDocument(url: source), doc.pageCount == s.pageCount else { fail("\(s.pdf) 不是 \(s.pageCount) 页") }
    let store = try LibraryStore(workspaceFolder: root)
    try store.setWorkspaceName("")   // 名字由 App 装的时候定
    let pdfs = root.appendingPathComponent("PDFs")
    try FileManager.default.createDirectory(at: pdfs, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: source, to: pdfs.appendingPathComponent("guide.pdf"))
    let (document, variant) = try store.findOrCreate(hash: try ContentHash.sha256Hex(fileAt: source), title: s.title, pageCount: s.pageCount, path: "")
    for l in try store.locations(documentId: document.id) { try store.removeLocation(id: l.id) }
    _ = try store.addLocation(variantId: variant.id, path: "PDFs/guide.pdf", inWorkspace: true)

    func union(_ r: [CGRect]) -> CGRect { r.dropFirst().reduce(r[0]) { $0.union($1) } }
    func save(_ n: LibNote?) throws { if let n { try store.upsertNote(n) } }
    let lit = rects(s.highlight, in: doc)
    try save(Highlight(page: s.highlight.page, anchor: union(lit), quote: s.highlight.text, rects: lit, color: Highlight.defaultColor).toNote(documentId: document.id))
    let noted = rects(s.quote, in: doc)
    try save(TextNote(page: s.quote.page, anchor: union(noted), quote: s.quote.text, text: s.note, rects: noted, display: .always,
                      pin: CGPoint(x: s.notePinX, y: union(noted).midY)).toNote(documentId: document.id))
    // 书签的 payload 只有名字（模型在 App 里：`Sources/App/BookmarkModel.swift`）
    try store.upsertNote(LibNote(id: UUID().uuidString, documentId: document.id, kind: NoteKind.bookmark, page: s.bookmark.page,
                                 anchor: CGRect(x: 0, y: s.bookmark.frac, width: 0, height: 0),
                                 payload: JSONEncoder().encode(["title": s.bookmark.title]), createdAt: .now, updatedAt: .now))
    // 第 1 页那句话下面一道手画的线
    let under = union(rects(s.underline, in: doc))
    let wave = (0...24).map { i -> InkPoint in
        let t = Double(i) / 24
        return InkPoint(under.minX + under.width * t, under.maxY + 0.004 + 0.0012 * sin(t * 9), 0.42 + 0.14 * sin(t * .pi))
    }
    try save(InkStroke(page: s.underline.page, color: InkColor(r: 220, g: 40, b: 40, a: 0.95), width: 5, points: wave).toStoreNote(documentId: document.id))
    for k in s.page4 {
        let pts = k.points.map { InkPoint($0[0] / s.pageSize[0], $0[1] / s.pageSize[1], $0[2]) }
        try save(InkStroke(page: 3, color: k.color, width: k.width, type: k.type, points: pts).toStoreNote(documentId: document.id))
    }

    let board = BoardNote(title: s.boardTitle)
    try store.upsertBoard(board.row)
    for k in s.board {
        let stroke = InkStroke(page: 0, color: k.color, width: k.width, type: k.type, points: k.points.map { InkPoint($0[0], $0[1], $0[2]) })
        if let item = stroke.toBoardItem(boardId: board.id.uuidString, createdAt: board.createdAt) { try store.upsertBoardItem(item) }
    }
    // 收成一个干净的单文件：App 包里是只读的，不能带 -wal，也不能是 WAL 模式
    store.checkpointTruncate()
    let packed = root.appendingPathComponent("UniReader/packed.sqlite")
    try store.vacuumInto(packed.path)
    store.close()
    for f in ["library.sqlite", "library.sqlite-wal", "library.sqlite-shm"] { try? FileManager.default.removeItem(at: root.appendingPathComponent("UniReader/\(f)")) }
    try FileManager.default.moveItem(at: packed, to: root.appendingPathComponent("UniReader/library.sqlite"))
    print("\(s.folder)：\(s.page4.count + 1) 笔、画板 \(s.board.count) 笔")
}

guard CommandLine.arguments.count == 2 else { fail("用法：StarterSeed <spec.json>") }
let specs = try JSONDecoder().decode([Spec].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
for s in specs { try build(s) }
#endif
