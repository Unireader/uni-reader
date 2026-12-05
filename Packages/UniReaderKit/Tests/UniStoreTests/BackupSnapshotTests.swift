import Foundation
import Testing
@testable import UniStore

/// 定时备份快照（`LibraryStore.snapshotInto`，2026-12-05）回归测试：WAL 下走单独的只读连接跑 `VACUUM INTO`。
///
/// 要守住的：① 还在 `-wal` 里、没合并回主库的最新写入也进快照；② 只读连接跑完后写连接照常能写；
/// ③ 目标已存在时报错（不覆盖）；④ 快照期间写连接上的读写不被挡住（另一条线程同时写，计时）。
/// （由 `spike/backup-snapshot-test.swift` 迁来，2026-12-05，清理方案 §2.4。）
@Suite struct BackupSnapshotTests {
    @Test func backupSnapshot() throws {

        setvbuf(stdout, nil, _IONBF, 0)

        var pass = 0, fail = 0
        func check(_ cond: Bool, _ msg: @autoclosure () -> String, sourceLocation: SourceLocation = #_sourceLocation) {
            if cond { pass += 1 } else { fail += 1 }
            #expect(cond, Comment(rawValue: msg()), sourceLocation: sourceLocation)
        }

        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("backup_snapshot_test_\(UInt64.random(in: 0..<1_000_000))")
        try? FileManager.default.removeItem(at: tmp)
        try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = try! LibraryStore(workspaceFolder: tmp)
        // 写一批，不做 checkpoint：这些还在 -wal 里
        for i in 0..<200 {
            _ = try! store.addMarkdownDoc(id: UUID().uuidString, title: "笔记 \(i)", relPath: "Notes/n\(i).md")
        }
        let walPath = store.fileURL.path + "-wal"
        let walBytes = ((try? FileManager.default.attributesOfItem(atPath: walPath))?[.size] as? NSNumber)?.intValue ?? 0
        check(walBytes > 0, "写入还在 -wal 里（\(walBytes) 字节）")
        let before = try! store.allMarkdownDocs().count

        print("① 快照包含 WAL 里的写入")
        let snap1 = tmp.appendingPathComponent("snap1.sqlite").path
        try! store.snapshotInto(snap1)
        let s1 = try! LibraryStore(workspaceFolder: { () -> URL in
            // LibraryStore 只认「<文件夹>/UniReader/library.sqlite」：把快照放进一个临时工作区再打开
            let ws = tmp.appendingPathComponent("ws1")
            try! FileManager.default.createDirectory(at: ws.appendingPathComponent("UniReader"), withIntermediateDirectories: true)
            try! FileManager.default.moveItem(atPath: snap1, toPath: ws.appendingPathComponent("UniReader/library.sqlite").path)
            return ws
        }())
        check(try! s1.allMarkdownDocs().count == before, "快照里的文档数 = \(before)")
        s1.close()

        print("② 快照之后写连接照常能写")
        _ = try! store.addMarkdownDoc(id: UUID().uuidString, title: "之后", relPath: "Notes/after.md")
        check(try! store.allMarkdownDocs().count == before + 1, "写入成功")

        print("③ 目标已存在 → 报错")
        let snap3 = tmp.appendingPathComponent("snap3.sqlite").path
        FileManager.default.createFile(atPath: snap3, contents: Data("x".utf8))
        check((try? store.snapshotInto(snap3)) == nil, "已存在的文件不被覆盖")

        print("④ 快照期间写连接不被挡住")
        // 把库撑大一点，让 VACUUM INTO 跑得够久
        let big = String(repeating: "正文", count: 4000)
        for i in 0..<3000 { _ = try! store.addMarkdownDoc(id: UUID().uuidString, title: "大 \(i) \(big)", relPath: "Notes/b\(i).md") }
        let snap4 = tmp.appendingPathComponent("snap4.sqlite").path
        let started = DispatchSemaphore(value: 0)
        var snapMs = 0.0
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            started.signal()
            let t = Date()
            try! store.snapshotInto(snap4)
            snapMs = Date().timeIntervalSince(t) * 1000
            done.signal()
        }
        started.wait()
        Thread.sleep(forTimeInterval: 0.005)
        var worst = 0.0
        for i in 0..<20 {
            let t = Date()
            _ = try! store.addMarkdownDoc(id: UUID().uuidString, title: "并发 \(i)", relPath: "Notes/c\(i).md")
            worst = max(worst, Date().timeIntervalSince(t) * 1000)
        }
        done.wait()
        print("    快照 \(Int(snapMs))ms，同时写入最慢一次 \(String(format: "%.1f", worst))ms")
        check(worst < max(50, snapMs / 2), "写入没有等快照跑完")

        print("\n\(pass) 通过，\(fail) 失败")
    }
}
