import Foundation

/// SQL 小工具（清理方案 T10 / 第 63.1 项）：占位符、表在不在、取列名、分批、meta 读写。
/// 原来各处手写——占位符二十多处、取列名 / 查表在不在各五六处、分批 `IN` 三处、meta 读写三十多处（`data-sync-server.md` B.5 / B.6）。
extension SQLiteDB {
    /// `n` 个绑定占位符 `?,?,?`（`n == 0` 给空串：调用方自己挡掉空列表，别拼出 `IN ()`）。
    public static func placeholders(_ n: Int) -> String {
        Array(repeating: "?", count: max(0, n)).joined(separator: ",")
    }

    /// 按每批 `size` 个切开（`IN (…)` 一次别绑太多参数；SQLite 默认上限 32766，分批也让单条语句短）。
    public static func chunked<T>(_ items: [T], size: Int = 500) -> [[T]] {
        stride(from: 0, to: items.count, by: size).map { Array(items[$0..<min($0 + size, items.count)]) }
    }

    /// 这张表实际有哪些列（`PRAGMA table_info`，按建表顺序）。表不在 = 空。
    /// `schema` 是 `ATTACH` 进来的库名（回收站、快照），默认主库。
    public func columns(of table: String, schema: String = "main") throws -> [String] {
        try query("PRAGMA \(schema).table_info(\"\(table)\")").compactMap { $0["name"] as? String }
    }

    /// 库里有哪些表。
    func tableNames(schema: String = "main") throws -> Set<String> {
        Set(try query("SELECT name FROM \(schema).sqlite_master WHERE type='table'", row: { $0.text(0) }))
    }

    /// 这张表在不在。
    public func hasTable(_ name: String, schema: String = "main") throws -> Bool {
        !(try query("SELECT 1 FROM \(schema).sqlite_master WHERE type='table' AND name=?", [.text(name)], row: { _ in true })
            .isEmpty)
    }

    /// `meta` 表里一个键的值（没有这个键 = nil）。工作区库、服务器库、搜索索引库都是同一个 `meta(key, value)` 形状。
    public func metaValue(_ key: String) throws -> String? {
        try query("SELECT value FROM meta WHERE key=?", [.text(key)], row: { $0.text(0) }).first
    }

    /// 写 `meta` 表的一个键（有就覆盖）。
    public func setMetaValue(_ key: String, _ value: String) throws {
        try run("INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                [.text(key), .text(value)])
    }
}

extension SQLiteDB.Value {
    /// `query` 字典版读出来的值（String / Int64 / Int / Double / Data / 其它当 NULL）转回绑定值：按列通用地复制行时用。
    public init(any v: Any?) {
        switch v {
        case let s as String: self = .text(s)
        case let n as Int64: self = .int(n)
        case let n as Int: self = .int(Int64(n))
        case let d as Double: self = .double(d)
        case let b as Data: self = .blob(b)
        default: self = .null
        }
    }
}
