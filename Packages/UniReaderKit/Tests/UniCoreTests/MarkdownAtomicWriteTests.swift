import Foundation
import Testing
@testable import UniCore

/// 笔记的原子写入（`MarkdownImport.writeAtomically`）换不上去时不留 `.part`、原文件不动（清理方案 P0-7：原来失败留下 `.part`）。
@Suite struct MarkdownAtomicWriteTests {
    private func tempDir() throws -> URL {
        let d = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("md-atomic-\(UInt64.random(in: 0..<1_000_000_000))")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test func writesNewAndReplacesExisting() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("极限.md")
        try MarkdownImport.writeAtomically("第一版", to: url)
        try MarkdownImport.writeAtomically("第二版", to: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == "第二版")
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("part").path), "成功时不留 .part")
    }

    @Test func aFailedReplaceLeavesNoPartAndKeepsTheOriginal() throws {
        let dir = try tempDir()
        let url = dir.appendingPathComponent("锁着的.md")
        try MarkdownImport.writeAtomically("原来的", to: url)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)   // 原文件锁住：换不上去
        defer {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: dir)
        }
        #expect(throws: (any Error).self) { try MarkdownImport.writeAtomically("新的", to: url) }
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("part").path), "换不上去：.part 收拾掉")
        #expect(try String(contentsOf: url, encoding: .utf8) == "原来的", "原文件不动")
    }
}
