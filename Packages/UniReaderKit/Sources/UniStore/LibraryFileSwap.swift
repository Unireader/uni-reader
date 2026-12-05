import Foundation

/// 用另一份库文件整体换掉工作区库（还原备份，`BackupService.restore`；清理方案 P0-6）。
///
/// 分两步，**会失败的都在第一步**：
/// 1. `stage`（库连接还开着时）：把来源拷成库旁边的临时文件，核对它是一份能用的工作区库、版本不比本版本新。
///    失败就抛出，原库一点没动、App 照常可用。
/// 2. `commit`（连接已关、WAL 已合并进主文件之后）：去掉 `-wal` / `-shm`，原子替换主文件（同一块盘上的改名）。
///    万一替换失败，原库仍在原处。
/// 原来的顺序是「关连接 → 删库（失败被吞）→ 拷备份」：删不掉就拷不进去、App 卡在关了连接的状态；拷失败工作库就没了。
public enum LibraryFileSwap {

    public enum SwapError: Error, Equatable, LocalizedError {
        /// 来源不是一份工作区库（打不开，或没有结构版本号）。
        case notALibrary

        public var errorDescription: String? {
            switch self {
            case .notALibrary: return NSLocalizedString("That file is not a UniReader library.", comment: "")
            }
        }
    }

    /// 第一步：拷到库旁边（同一块盘，第二步才能原子替换）并核对。返回临时文件。
    /// 版本比本版本新 → `LibraryStoreError.newerSchema`（同 `LibraryStore` 打开时的规则）。
    public static func stage(_ source: URL, besides dbURL: URL) throws -> URL {
        let fm = FileManager.default
        let staged = dbURL.deletingLastPathComponent()
            .appendingPathComponent(".\(dbURL.lastPathComponent).restoring-\(UUID().uuidString)")
        try fm.copyItem(at: source, to: staged)
        do {
            let version = try schemaVersion(of: staged)
            guard let version else { throw SwapError.notALibrary }
            guard version <= LibraryStore.schemaVersion else {
                throw LibraryStoreError.newerSchema(found: version, supported: LibraryStore.schemaVersion)
            }
        } catch {
            discard(staged)
            throw error
        }
        return staged
    }

    /// 第二步：去掉旧库的 `-wal` / `-shm`（留着的话 SQLite 会拿旧 WAL 去「恢复」新库），再原子替换主文件。
    /// 调用方先合并 WAL（`LibraryStore.checkpointTruncate`）并关掉连接：之后 `-wal` 里没有未落盘的东西。
    public static func commit(staged: URL, into dbURL: URL) throws {
        let fm = FileManager.default
        for side in ["-wal", "-shm"] {
            let p = dbURL.path + side
            if fm.fileExists(atPath: p) { try fm.removeItem(atPath: p) }
        }
        _ = try fm.replaceItemAt(dbURL, withItemAt: staged)
    }

    /// 放弃第一步拷出来的临时文件（失败或改主意时）。
    public static func discard(_ staged: URL) {
        try? FileManager.default.removeItem(at: staged)
    }

    /// 库文件里记的结构版本；打不开 / 不是 SQLite / 没有 meta 表 → 打不开抛出，其余 → nil。
    static func schemaVersion(of url: URL) throws -> Int? {
        let db: SQLiteDB
        do { db = try SQLiteDB(readOnlyPath: url.path) } catch { throw SwapError.notALibrary }
        defer { db.close() }
        guard let rows = try? db.query("SELECT value FROM meta WHERE key='schema_version'"),
              let raw = rows.first?["value"] as? String else { return nil }
        return Int(raw)
    }
}
