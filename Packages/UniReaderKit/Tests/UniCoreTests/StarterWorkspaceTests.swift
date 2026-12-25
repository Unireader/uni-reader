import Foundation
import Testing
import UniStore
import UniTestSupport
@testable import UniCore

/// 随 App 发的示例工作区（`docs/STARTER-WORKSPACE.md`）：仓库里提交的六份（三个平台 × 中英）都装得出来、里面的东西齐，
/// 笔记里的链接都指得到东西。内容改了要重新跑 `starter/build.py`，这里核对的是跑出来的成品。
@Suite struct StarterWorkspaceTests {
    static let seeds: [URL] = ["mac", "ios", "android"].flatMap { p in
        ["zh-Hans", "en"].map { URL(fileURLWithPath: SpikeFiles.root + "/starter/seed/\(p)/Starter/\($0)", isDirectory: true) }
    }

    private func temp() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("starter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test(arguments: seeds) func installs(seed: URL) throws {
        let dir = try temp()
        defer { try? FileManager.default.removeItem(at: dir) }
        let dest = dir.appendingPathComponent("示例.unrd", isDirectory: true)
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let got = try StarterWorkspace.install(seed: seed, to: dest, name: "示例", now: now)
        #expect(got.folder == dest)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["示例.unrd"], "没留下临时目录")

        let store = try LibraryStore(workspaceFolder: dest)
        defer { store.close() }
        #expect(store.workspaceName == "示例")
        #expect(store.workspaceId != nil)
        // 一本书，文件在工作区里、内容和登记的 hash 对得上
        let docs = try store.allDocuments()
        #expect(docs.map(\.id) == [got.documentId])
        #expect(docs.first.map { abs($0.addedAt.timeIntervalSince(now)) < 1 } == true, "时间是装的那一刻")
        let loc = try #require(try store.locations(documentId: got.documentId).first)
        #expect(loc.inWorkspace)
        let hash = try ContentHash.sha256Hex(fileAt: dest.appendingPathComponent(loc.path))
        #expect(try store.variants(documentId: got.documentId).map(\.contentHash) == [hash])
        // 书页上现成的标注，模型都读得回来
        let notes = try store.notes(documentId: got.documentId)
        #expect(notes.compactMap(Highlight.init(note:)).count == 1)
        #expect(notes.compactMap(TextNote.init(note:)).map(\.display) == [.always])
        #expect(notes.filter { $0.kind == NoteKind.bookmark }.count == 1)
        let ink = notes.compactMap(InkStroke.init(note:))
        #expect(ink.count == 5 && ink.allSatisfy { $0.points.count > 8 })
        #expect(ink.flatMap(\.points).allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) }, "笔迹在页内")
        // 画板
        let board = try #require(try store.boards().first)
        #expect(try store.boardItems(boardId: board.id).count > 40)
        // 笔记：清单那篇在，正文里的 [[链接]] 都指得到这本书或别的笔记
        let root = dest.appendingPathComponent("Notes")
        let files = try #require(FileManager.default.enumerator(atPath: root.path)).compactMap { $0 as? String }.filter { $0.hasSuffix(".md") }
        #expect(files.count == 3)
        #expect(files.contains(got.note.relPath))
        let known = Set(files.map { NoteRef(sourceID: NoteRoot.workspaceID, relPath: $0).title } + docs.map(\.title))
        for f in files {
            let text = try String(contentsOf: root.appendingPathComponent(f), encoding: .utf8)
            for m in text.matches(of: #/\[\[([^\]\#|]+)(?:\#page=(\d+))?/#) {
                #expect(known.contains(String(m.1)), "\(f)：[[\(m.1)]] 指不到东西")
                if let p = m.2 { #expect((1...docs[0].pageCount).contains(Int(p) ?? 0), "\(f)：第 \(p) 页不存在") }
            }
        }
    }

    @Test func eachCopyIsItsOwnWorkspace() throws {
        let dir = try temp()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ids = try (0..<2).map { i -> String? in
            let d = dir.appendingPathComponent("\(i).unrd", isDirectory: true)
            _ = try StarterWorkspace.install(seed: Self.seeds[0], to: d, name: "示例")
            return LibraryStore.peekIdentity(folder: d)?.id
        }
        #expect(ids[0] != nil && ids[0] != ids[1])
    }

    @Test func neverOverwrites() throws {
        let dir = try temp()
        defer { try? FileManager.default.removeItem(at: dir) }
        let d = dir.appendingPathComponent("有人用着.unrd", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        #expect(throws: (any Error).self) { try StarterWorkspace.install(seed: Self.seeds[0], to: d, name: "示例") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: d.path).isEmpty)
    }
}
