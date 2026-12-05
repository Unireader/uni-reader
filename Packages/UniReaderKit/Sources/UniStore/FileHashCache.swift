import Foundation

/// PDF 内容指纹的本机缓存：文件没变就不重算整文件的 SHA-256（大文件很慢）。存在 UserDefaults，键 = 文件的「样子」。
/// 文件被改 → 键变 → 自动重算。在后台队列调。
public final class FileHashCache: @unchecked Sendable {
    public static let shared = FileHashCache(defaults: .standard)

    private let defaults: UserDefaults
    private let storageKey: String
    private let lock = NSLock()

    init(defaults: UserDefaults, storageKey: String = "fileHashCache") {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    /// 文件的 SHA-256（`ContentHash`）：「样子」没变直接给缓存的，否则算一遍记下。
    public func sha256(of url: URL) throws -> String {
        let key = Self.statKey(url)
        if let key, let hit = cached(key) { return hit }
        let hash = try ContentHash.sha256Hex(fileAt: url)
        if let key { store(key, hash) }
        return hash
    }

    /// 文件的「样子」：`路径#大小#inode#修改时间`（取不到属性则返回 nil，退化为不缓存）。
    /// 修改时间**带小数**（APFS 精确到纳秒）、再加 inode（清理方案 P0-37）：原来只到整秒，同一秒里改过、大小没变的文件
    /// 拿到旧哈希；同样大小、同样修改时间的另一份文件挪过来顶替它（拷贝 / 同步工具会保留修改时间）也认不出。
    static func statKey(_ url: URL) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 else { return nil }
        let size = (attrs[.size] as? Int) ?? -1
        let inode = (attrs[.systemFileNumber] as? Int) ?? -1
        return "\(url.path)#\(size)#\(inode)#\(mtime)"
    }

    private func cached(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return (defaults.dictionary(forKey: storageKey) as? [String: String])?[key]
    }

    private func store(_ key: String, _ hash: String) {
        lock.lock(); defer { lock.unlock() }
        var dict = (defaults.dictionary(forKey: storageKey) as? [String: String]) ?? [:]
        if dict.count > 2000 { dict = [:] }   // 容量保护（改文件即换键、旧键自然作废）
        dict[key] = hash
        defaults.set(dict, forKey: storageKey)
    }
}
