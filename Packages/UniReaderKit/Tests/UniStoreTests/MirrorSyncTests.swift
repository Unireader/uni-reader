import Foundation
import Testing
@testable import UniStore

/// 离线副本按「两个文件夹」做事（`MirrorSync`，清理方案 P0-2）：每件事给两边各开自己的连接、做完关掉；
/// 源工作区在 App 里开着（界面那条连接一直在）也照常合并；拔了盘的文件夹不会被顺手建出一个空库。
@Suite struct MirrorSyncTests {
    private struct Fixture {
        let root: URL, source: URL, mirror: URL
        let ui: LibraryStore          // 扮演 App 里开着的源工作区（界面那条连接）
        let docId: String

        init() throws {
            root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mirror_sync_\(UInt64.random(in: 0..<1_000_000_000))")
            source = root.appendingPathComponent("源.unrd")
            mirror = root.appendingPathComponent("副本.unrd")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            ui = try LibraryStore(workspaceFolder: source)
            docId = try ui.findOrCreate(hash: "h0", title: "高等数学", pageCount: 10, path: "a.pdf").0.id
            _ = try MirrorSync.create(source: source, destination: mirror, documentsWithPDF: [])
        }

        func note(_ id: String) -> LibNote {
            LibNote(id: id, documentId: docId, kind: 5, page: 1, anchor: .zero,
                    payload: Data("{\"title\":\"\(id)\"}".utf8), createdAt: .now, updatedAt: .now)
        }

        func mirrorNoteIds() throws -> Set<String> {
            let m = try LibraryStore(workspaceFolder: mirror)
            defer { m.close() }
            return Set(try m.notes(documentId: docId).map(\.id))
        }

        func cleanUp() {
            ui.close()
            try? FileManager.default.removeItem(at: root)
        }
    }

    @Test func autoPushCarriesSourceChangesWhileTheSourceIsOpen() throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        try fx.ui.upsertNote(fx.note("S1"))
        let first = try MirrorSync.autoPush(source: fx.source, mirror: fx.mirror)
        #expect(first.applied != nil && first.pendingToSource == 0)
        #expect(try fx.mirrorNoteIds().contains("S1"), "源这边新加的推到了副本")
        try fx.ui.upsertNote(fx.note("S2"))   // 界面那条连接照常能写
        let again = try MirrorSync.autoPush(source: fx.source, mirror: fx.mirror)
        let ids = try fx.mirrorNoteIds()
        #expect(again.applied != nil && ids.isSuperset(of: ["S1", "S2"]))
        let idle = try MirrorSync.autoPush(source: fx.source, mirror: fx.mirror)
        #expect(idle.applied == nil && idle.pendingToSource == 0, "两边一致时什么都不做")
    }

    @Test func changesWrittenOfflineWaitForConfirmation() throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        let m = try LibraryStore(workspaceFolder: fx.mirror)
        try m.upsertNote(fx.note("M1"))
        m.close()
        let r = try MirrorSync.autoPush(source: fx.source, mirror: fx.mirror)
        #expect(r.applied == nil && r.pendingToSource == 1, "副本 → 源要人工确认，不自动推")
        let dry = try MirrorSync.dryRun(mirror: fx.mirror, source: fx.source)
        _ = try MirrorSync.apply(plan: dry.plan, mirror: fx.mirror, source: fx.source)
        #expect(try fx.ui.notes(documentId: fx.docId).contains { $0.id == "M1" }, "确认后合并回源，开着的那条连接读得到")
    }

    @Test func aMissingFolderIsNotTurnedIntoAnEmptyLibrary() throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        let gone = fx.root.appendingPathComponent("拔掉的盘.unrd")
        do {
            _ = try MirrorSync.dryRun(mirror: fx.mirror, source: gone)
            Issue.record("拔掉的盘居然能干跑")
        } catch MirrorSync.Failure.notAWorkspace {}
        #expect(!FileManager.default.fileExists(atPath: gone.path), "没有在那里建出空库")
        #expect(throws: MirrorSync.Failure.self) { _ = try MirrorSync.dryRun(mirror: fx.source, source: fx.mirror) }
    }

    @Test func findsTheSourceAndTheExistingCopyByWorkspaceId() throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        let id = try #require(fx.ui.workspaceId)
        #expect(MirrorSync.findSource(id: id, candidates: [fx.mirror, fx.source]) == fx.source, "副本也带着同一个 id，但它不是源")
        func path(_ u: URL?) -> String? { u?.resolvingSymlinksInPath().standardizedFileURL.path }
        #expect(path(MirrorSync.existingMirror(of: id, in: fx.root)) == path(fx.mirror))
        #expect(MirrorSync.existingMirror(of: "别的工作区", in: fx.root) == nil)
    }
}
