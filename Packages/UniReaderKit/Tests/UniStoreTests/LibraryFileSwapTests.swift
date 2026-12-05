import Foundation
import Testing
@testable import UniStore

/// P0-6（`docs/CLEANUP-PLAN.md`）：还原备份换库文件——会失败的都在关连接之前，失败时原库一点不动。
@Suite struct LibraryFileSwapTests {

    /// 一个工作区（库里记一条 meta 标记）+ 一份备份（另一个工作区的库，标记不同）。
    private func withWorkspaceAndBackup(_ body: (_ dbURL: URL, _ backup: URL, _ dir: URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString)", isDirectory: true)
        let ws = dir.appendingPathComponent("WS"), other = dir.appendingPathComponent("Backup")
        try FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = try LibraryStore(workspaceFolder: ws)
        try a.setMeta("mark", "当前")
        let dbURL = a.fileURL
        a.close()
        let b = try LibraryStore(workspaceFolder: other)
        try b.setMeta("mark", "备份")
        b.checkpointTruncate()
        let backup = dir.appendingPathComponent("backup.sqlite")
        try b.vacuumInto(backup.path)
        b.close()
        try body(dbURL, backup, ws)
    }

    private func mark(_ ws: URL) throws -> String? {
        let s = try LibraryStore(workspaceFolder: ws)
        defer { s.close() }
        return s.meta("mark")
    }

    private func leftovers(_ dbURL: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dbURL.deletingLastPathComponent().path).filter { $0.contains(".restoring-") }
    }

    @Test func stageThenCommitReplacesTheLibrary() throws {
        try withWorkspaceAndBackup { dbURL, backup, ws in
            let staged = try LibraryFileSwap.stage(backup, besides: dbURL)
            try LibraryFileSwap.commit(staged: staged, into: dbURL)
            let now = try mark(ws)
            #expect(now == "备份")
            let left = try leftovers(dbURL)
            #expect(left.isEmpty)
        }
    }

    @Test func missingSourceThrowsAndLeavesTheLibrary() throws {
        try withWorkspaceAndBackup { dbURL, _, ws in
            #expect(throws: (any Error).self) {
                _ = try LibraryFileSwap.stage(dbURL.deletingLastPathComponent().appendingPathComponent("不存在.sqlite"), besides: dbURL)
            }
            let now = try mark(ws)
            #expect(now == "当前")
            let left = try leftovers(dbURL)
            #expect(left.isEmpty)
        }
    }

    @Test func notALibraryIsRejected() throws {
        try withWorkspaceAndBackup { dbURL, _, ws in
            let junk = dbURL.deletingLastPathComponent().appendingPathComponent("junk.sqlite")
            try Data("这不是数据库".utf8).write(to: junk)
            #expect(throws: LibraryFileSwap.SwapError.notALibrary) { _ = try LibraryFileSwap.stage(junk, besides: dbURL) }
            let now = try mark(ws)
            #expect(now == "当前")
            let left = try leftovers(dbURL)
            #expect(left.isEmpty)
        }
    }

    @Test func newerBackupIsRejected() throws {
        try withWorkspaceAndBackup { dbURL, backup, ws in
            let db = try SQLiteDB(path: backup.path)
            try db.run("UPDATE meta SET value='99' WHERE key='schema_version'")
            try db.exec("PRAGMA journal_mode=DELETE")   // 同真实备份（VACUUM INTO 出来的独立文件）：改动落进主文件，不留 -wal
            db.close()
            #expect(throws: LibraryStoreError.newerSchema(found: 99, supported: LibraryStore.schemaVersion)) {
                _ = try LibraryFileSwap.stage(backup, besides: dbURL)
            }
            let now = try mark(ws)
            #expect(now == "当前")
            let left = try leftovers(dbURL)
            #expect(left.isEmpty)
        }
    }

    @Test func failedCommitKeepsTheOriginalLibrary() throws {
        try withWorkspaceAndBackup { dbURL, backup, ws in
            let staged = try LibraryFileSwap.stage(backup, besides: dbURL)
            let parent = dbURL.deletingLastPathComponent()
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.path)   // 目录只读：换不进去
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path) }
            #expect(throws: (any Error).self) { try LibraryFileSwap.commit(staged: staged, into: dbURL) }
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path)
            LibraryFileSwap.discard(staged)
            let now = try mark(ws)
            #expect(now == "当前")
        }
    }
}
