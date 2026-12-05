import Foundation
import Testing
@testable import UniStore

/// PDF 内容指纹的缓存不能给出旧哈希（清理方案 P0-37）：原来键里的修改时间只到整秒，同一秒里改过、大小没变的文件
/// 拿到改之前的哈希——书库会把它认成另一本书（或认不出是同一本）。
@Suite struct FileHashCacheTests {
    private func scratch() throws -> (URL, FileHashCache, UserDefaults, String) {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hash_cache_\(UInt64.random(in: 0..<1_000_000_000))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "tech.xvanturing.unireader.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (dir, FileHashCache(defaults: defaults), defaults, suite)
    }

    private func write(_ text: String, to url: URL, mtime: Date) throws {
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
    }

    @Test func aFileChangedWithinTheSameSecondGetsItsNewHash() throws {
        let (dir, cache, defaults, suite) = try scratch()
        defer { try? FileManager.default.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
        let f = dir.appendingPathComponent("a.pdf")
        let second = Date(timeIntervalSince1970: 1_800_000_000)
        try write("AAAA", to: f, mtime: second.addingTimeInterval(0.1))
        #expect(try cache.sha256(of: f) == ContentHash.sha256Hex(Data("AAAA".utf8)))
        try write("BBBB", to: f, mtime: second.addingTimeInterval(0.6))   // 同一秒里改了、大小一样
        #expect(try cache.sha256(of: f) == ContentHash.sha256Hex(Data("BBBB".utf8)), "拿到改之后的哈希")
    }

    @Test func aFileReplacedAtTheSamePathWithTheSameSizeAndTimeGetsItsNewHash() throws {
        let (dir, cache, defaults, suite) = try scratch()
        defer { try? FileManager.default.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
        let f = dir.appendingPathComponent("a.pdf")
        let t = Date(timeIntervalSince1970: 1_800_000_000.25)
        try write("AAAA", to: f, mtime: t)
        _ = try cache.sha256(of: f)
        // 另一份同样大小、同样修改时间的文件挪过来顶替它（拷贝 / 同步工具保留了修改时间）
        let other = dir.appendingPathComponent("b.pdf")
        try write("CCCC", to: other, mtime: t)
        _ = try FileManager.default.replaceItemAt(f, withItemAt: other)
        #expect(try cache.sha256(of: f) == ContentHash.sha256Hex(Data("CCCC".utf8)), "换了文件就重算")
    }

    @Test func anUnchangedFileIsServedFromTheCache() throws {
        let (dir, cache, defaults, suite) = try scratch()
        defer { try? FileManager.default.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
        let f = dir.appendingPathComponent("a.pdf")
        try write("AAAA", to: f, mtime: Date(timeIntervalSince1970: 1_800_000_000.5))
        let first = try cache.sha256(of: f)
        #expect((defaults.dictionary(forKey: "fileHashCache") as? [String: String])?.values.contains(first) == true, "记下了")
        #expect(try cache.sha256(of: f) == first)
    }
}
