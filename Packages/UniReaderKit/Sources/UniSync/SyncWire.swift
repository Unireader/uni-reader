import Foundation
import UniStore

/// 连接服务器的同步线格式（方案 `SERVER-MODE-PLAN.md §3.3 / §4.2`）：push / pull 的 HTTP 请求体与响应体。
///
/// 🔴 **跨端契约**（`PROTOCOL.md §9`）：服务器（`server/`）、Mac、安卓（`android/…/local/server/SyncWire.kt`）字节一致。
/// 跨端向量 `spike/sync-wire-vectors.txt`（`Packages/UniReaderKit/Tests/UniSyncTests/SyncWireSpikeTests.swift` 生成，安卓 `SyncWireTest` 比对）。本文件同时被 App 与服务器编译（服务器经符号链接
/// `server/Sources/UniServerCore/Sync`），所以**只许依赖 Foundation 与 Store 层**。
///
/// ## 原语（全部小端，同 `PROTOCOL.md §2`）
/// ```
/// u8 / u16 / u32 / u64      无符号整数
/// i64                       有符号整数（值里的 INTEGER）
/// f64                       IEEE754 双精度原始位（值里的 REAL，**不做任何规格化**，原样搬运）
/// str                       u16 字节数 + UTF-8（表名 / 行 id / 列名 / 指纹这类短串）
/// bytes                     u32 字节数 + 原字节（值里的 TEXT / BLOB）
/// value                     u8 标签（与 `MirrorFp` 同值：0 NULL / 1 INTEGER / 2 REAL / 3 TEXT / 4 BLOB）+ 内容
/// row                       u16 列数 + 每列（str 列名 + value），**列名按字典序**（同一行编出来的字节唯一）
/// ```
/// 每个消息以 `u8 版本`（= `SyncWire.version`）开头。
public enum SyncWire {

    public static let version: UInt8 = 1

    public enum Op: UInt8 { case upsert = 0, delete = 1 }

    /// 客户端推上来的一行改动。
    public struct RowChange: Equatable {
        public var table: String
        public var rowId: String
        public var op: Op
        /// 这一行在客户端基线里的指纹（`sync_base`）。nil = 基线里没有（本机新增的行）。
        public var baseFp: String?
        /// upsert 时的整行；delete 时为 nil。
        public var row: [String: MirrorFp.Value]?

        public init(table: String, rowId: String, op: Op, baseFp: String? = nil, row: [String: MirrorFp.Value]? = nil) {
            self.table = table
            self.rowId = rowId
            self.op = op
            self.baseFp = baseFp
            self.row = row
        }
    }

    /// `u8 版本 · u32 schema 版本 · u32 条数 · 每条（str 表 · str 行 id · u8 op · u8 有无基线 [· str 基线指纹] [· row]）`
    public struct PushRequest: Equatable {
        public var schemaVersion: Int
        public var changes: [RowChange]

        public init(schemaVersion: Int, changes: [RowChange]) {
            self.schemaVersion = schemaVersion
            self.changes = changes
        }
    }

    /// 服务器怎么处理了推上来的某一行。
    public enum Outcome: UInt8 {
        /// 写进服务器了（`rev` = 新修订号）。
        case applied = 0
        /// 服务器保留了自己那份（别的设备先改过，冲突规则判服务器赢）——客户端接着拉取就会拿到它。
        case keptServer = 1
        /// 父行（文档 / 画板 / 习题）在服务器上已经删了，这一行被丢弃（同离线镜像 `orphansSkipped`）。
        case skippedOrphan = 2
        /// 唯一键撞了（同一份 PDF 两边各自入库 / 同路径的 Markdown 笔记），被丢弃（同 `hashClashesSkipped`）。
        case skippedClash = 3
        /// 与服务器现状一致，什么都没做。
        case unchanged = 4
        /// 文件还没传上来（图片本体），这一行先不收；传完文件再推一次。
        case missingFile = 5
    }

    public struct RowResult: Equatable {
        public var table: String
        public var rowId: String
        public var outcome: Outcome
        /// 这一行在服务器上当前的修订号（0 = 服务器上没有这一行的记录）。
        public var rev: UInt64

        public init(table: String, rowId: String, outcome: Outcome, rev: UInt64) {
            self.table = table
            self.rowId = rowId
            self.outcome = outcome
            self.rev = rev
        }
    }

    /// 冲突说明（给客户端的同步报告用；人话由客户端按 kind / keptServer 自己拼）。
    public struct Conflict: Equatable {
        public enum Kind: UInt8 { case bothModified = 0, deleteVsEdit = 1, bothAdded = 2 }
        public var table: String
        public var rowId: String
        public var kind: Kind
        public var keptServer: Bool

        public init(table: String, rowId: String, kind: Kind, keptServer: Bool) {
            self.table = table
            self.rowId = rowId
            self.kind = kind
            self.keptServer = keptServer
        }
    }

    /// `u8 版本 · u64 head · u32 条数 · 每条（str 表 · str 行 id · u8 outcome · u64 rev）· u32 冲突数 · 每条（str · str · u8 kind · u8 keptServer）
    /// · u32 服务器版本数 · 每条（同 `PullResponse` 的一行）`
    public struct PushResponse: Equatable {
        public var head: UInt64
        public var results: [RowResult]
        public var conflicts: [Conflict]
        /// outcome = `keptServer` 的那些行在服务器上的现状（已删除也在内）。客户端按「拉下来的行」处理，
        /// 不必指望下一次拉取刚好覆盖到它（那一行的修订号可能早于客户端上次拉到的位置）。
        public var serverRows: [PulledRow] = []

        public init(head: UInt64, results: [RowResult], conflicts: [Conflict], serverRows: [PulledRow] = []) {
            self.head = head
            self.results = results
            self.conflicts = conflicts
            self.serverRows = serverRows
        }
    }

    /// 拉下来的一行：当前内容，或「已删除」。
    public struct PulledRow: Equatable {
        public var table: String
        public var rowId: String
        public var rev: UInt64
        public var deleted: Bool
        public var row: [String: MirrorFp.Value]?

        public init(table: String, rowId: String, rev: UInt64, deleted: Bool, row: [String: MirrorFp.Value]? = nil) {
            self.table = table
            self.rowId = rowId
            self.rev = rev
            self.deleted = deleted
            self.row = row
        }
    }

    /// `u8 版本 · u64 head · u8 还有没有 · u32 条数 · 每条（str 表 · str 行 id · u64 rev · u8 已删除 [· row]）`
    public struct PullResponse: Equatable {
        public var head: UInt64
        public var more: Bool
        public var rows: [PulledRow]

        public init(head: UInt64, more: Bool, rows: [PulledRow]) {
            self.head = head
            self.more = more
            self.rows = rows
        }
    }

    public enum DecodeError: Error, Equatable {
        case truncated, badVersion(UInt8), badTag(UInt8), badOp(UInt8), badOutcome(UInt8), badUTF8, trailingBytes
    }

    // MARK: - 与 SQLite 行互转

    /// `SQLiteDB.query` 取出的值（String / Int64 / Double / Data / NSNull）→ 线上的值。
    /// **按实际存储类搬运，不按列的声明类型归一**：服务器写回去的字节要和客户端库里的一模一样。
    public static func value(fromSQLite raw: Any?) -> MirrorFp.Value {
        switch raw {
        case let s as String: return .text(s)
        case let n as Int64: return .int(n)
        case let n as Int: return .int(Int64(n))
        case let d as Double: return .real(d)
        case let b as Data: return .blob(b)
        default: return .null
        }
    }

    public static func row(fromSQLite raw: [String: Any]) -> [String: MirrorFp.Value] {
        raw.mapValues { value(fromSQLite: $0) }
    }

    /// 线上的一行 → `MirrorDiff` / `MirrorApply` 认的形态（同 `SQLiteDB.query` 的输出）。
    public static func sqliteRow(_ row: [String: MirrorFp.Value]) -> [String: Any] {
        row.mapValues { v -> Any in
            switch v {
            case .null: return NSNull()
            case .int(let n): return n
            case .real(let d): return d
            case .text(let s): return s
            case .blob(let b): return b
            }
        }
    }

    // MARK: - 编码

    public static func encode(_ m: PushRequest) -> Data {
        var w = Writer()
        w.u8(version)
        w.u32(UInt32(clamping: m.schemaVersion))
        w.u32(UInt32(m.changes.count))
        for c in m.changes {
            w.str(c.table); w.str(c.rowId); w.u8(c.op.rawValue)
            if let b = c.baseFp { w.u8(1); w.str(b) } else { w.u8(0) }
            if c.op == .upsert { w.row(c.row ?? [:]) }
        }
        return w.data
    }

    public static func encode(_ m: PushResponse) -> Data {
        var w = Writer()
        w.u8(version)
        w.u64(m.head)
        w.u32(UInt32(m.results.count))
        for r in m.results {
            w.str(r.table); w.str(r.rowId); w.u8(r.outcome.rawValue); w.u64(r.rev)
        }
        w.u32(UInt32(m.conflicts.count))
        for c in m.conflicts {
            w.str(c.table); w.str(c.rowId); w.u8(c.kind.rawValue); w.u8(c.keptServer ? 1 : 0)
        }
        w.pulledRows(m.serverRows)
        return w.data
    }

    public static func encode(_ m: PullResponse) -> Data {
        var w = Writer()
        w.u8(version)
        w.u64(m.head)
        w.u8(m.more ? 1 : 0)
        w.pulledRows(m.rows)
        return w.data
    }

    // MARK: - 解码

    public static func decodePushRequest(_ data: Data) throws -> PushRequest {
        var r = Reader(data)
        try r.expectVersion()
        let schema = Int(try r.u32())
        let n = try r.u32()
        var changes: [RowChange] = []
        changes.reserveCapacity(Int(min(n, 100_000)))
        for _ in 0..<n {
            let table = try r.str(), rowId = try r.str()
            let rawOp = try r.u8()
            guard let op = Op(rawValue: rawOp) else { throw DecodeError.badOp(rawOp) }
            let base: String? = try r.u8() == 1 ? try r.str() : nil
            let row = op == .upsert ? try r.row() : nil
            changes.append(RowChange(table: table, rowId: rowId, op: op, baseFp: base, row: row))
        }
        try r.expectEnd()
        return PushRequest(schemaVersion: schema, changes: changes)
    }

    public static func decodePushResponse(_ data: Data) throws -> PushResponse {
        var r = Reader(data)
        try r.expectVersion()
        let head = try r.u64()
        var results: [RowResult] = []
        for _ in 0..<(try r.u32()) {
            let table = try r.str(), rowId = try r.str()
            let raw = try r.u8()
            guard let outcome = Outcome(rawValue: raw) else { throw DecodeError.badOutcome(raw) }
            results.append(RowResult(table: table, rowId: rowId, outcome: outcome, rev: try r.u64()))
        }
        var conflicts: [Conflict] = []
        for _ in 0..<(try r.u32()) {
            let table = try r.str(), rowId = try r.str()
            let raw = try r.u8()
            guard let kind = Conflict.Kind(rawValue: raw) else { throw DecodeError.badOutcome(raw) }
            conflicts.append(Conflict(table: table, rowId: rowId, kind: kind, keptServer: try r.u8() == 1))
        }
        let serverRows = try r.pulledRows()
        try r.expectEnd()
        return PushResponse(head: head, results: results, conflicts: conflicts, serverRows: serverRows)
    }

    public static func decodePullResponse(_ data: Data) throws -> PullResponse {
        var r = Reader(data)
        try r.expectVersion()
        let head = try r.u64()
        let more = try r.u8() == 1
        let rows = try r.pulledRows()
        try r.expectEnd()
        return PullResponse(head: head, more: more, rows: rows)
    }

    // MARK: - 读写器

    public struct Writer {
        public private(set) var data = Data()

        public mutating func u8(_ v: UInt8) { data.append(v) }
        /// 原样字节（向量同步的定长哈希 / 向量，`SyncVecWire.swift`）。
        public mutating func raw(_ d: Data) { data.append(d) }
        public mutating func u16(_ v: UInt16) { le(UInt64(v), 2) }
        public mutating func u32(_ v: UInt32) { le(UInt64(v), 4) }
        public mutating func u64(_ v: UInt64) { le(v, 8) }
        public mutating func i64(_ v: Int64) { le(UInt64(bitPattern: v), 8) }
        public mutating func f64(_ v: Double) { le(v.bitPattern, 8) }

        public mutating func str(_ s: String) {
            let b = Data(s.utf8)
            precondition(b.count <= Int(UInt16.max), "SyncWire.str 超长：\(b.count) 字节")
            u16(UInt16(b.count)); data.append(b)
        }

        public mutating func bytes(_ b: Data) { u32(UInt32(b.count)); data.append(b) }

        public mutating func value(_ v: MirrorFp.Value) {
            switch v {
            case .null: u8(MirrorFp.tagNull)
            case .int(let n): u8(MirrorFp.tagInt); i64(n)
            case .real(let d): u8(MirrorFp.tagReal); f64(d)
            case .text(let s): u8(MirrorFp.tagText); bytes(Data(s.utf8))
            case .blob(let b): u8(MirrorFp.tagBlob); bytes(b)
            }
        }

        public mutating func row(_ r: [String: MirrorFp.Value]) {
            u16(UInt16(r.count))
            for k in r.keys.sorted() { str(k); value(r[k]!) }
        }

        public mutating func pulledRows(_ rows: [PulledRow]) {
            u32(UInt32(rows.count))
            for r in rows {
                str(r.table); str(r.rowId); u64(r.rev); u8(r.deleted ? 1 : 0)
                if !r.deleted { row(r.row ?? [:]) }
            }
        }

        private mutating func le(_ v: UInt64, _ n: Int) {
            for i in 0..<n { data.append(UInt8(truncatingIfNeeded: v >> (8 * UInt64(i)))) }
        }

        public init() {
        }
    }

    public struct Reader {
        private let bytes: [UInt8]
        private var pos = 0

        public init(_ data: Data) { bytes = [UInt8](data) }

        public mutating func expectVersion() throws {
            let v = try u8()
            guard v == SyncWire.version else { throw DecodeError.badVersion(v) }
        }

        public func expectEnd() throws { if pos != bytes.count { throw DecodeError.trailingBytes } }

        public mutating func u8() throws -> UInt8 {
            guard pos < bytes.count else { throw DecodeError.truncated }
            defer { pos += 1 }
            return bytes[pos]
        }
        public mutating func u16() throws -> UInt16 { UInt16(try le(2)) }
        public mutating func u32() throws -> UInt32 { UInt32(try le(4)) }
        public mutating func u64() throws -> UInt64 { try le(8) }
        public mutating func i64() throws -> Int64 { Int64(bitPattern: try le(8)) }
        public mutating func f64() throws -> Double { Double(bitPattern: try le(8)) }

        public mutating func str() throws -> String {
            let n = Int(try u16())
            return try utf8(take(n))
        }

        public mutating func bytes32() throws -> Data { Data(try take(Int(try u32()))) }
        /// 定长 n 字节（向量同步的哈希 / 向量，`SyncVecWire.swift`）。
        public mutating func fixed(_ n: Int) throws -> Data { Data(try take(n)) }

        public mutating func value() throws -> MirrorFp.Value {
            let tag = try u8()
            switch tag {
            case MirrorFp.tagNull: return .null
            case MirrorFp.tagInt: return .int(try i64())
            case MirrorFp.tagReal: return .real(try f64())
            case MirrorFp.tagText: return .text(try utf8(take(Int(try u32()))))
            case MirrorFp.tagBlob: return .blob(try bytes32())
            default: throw DecodeError.badTag(tag)
            }
        }

        public mutating func row() throws -> [String: MirrorFp.Value] {
            var out: [String: MirrorFp.Value] = [:]
            for _ in 0..<(try u16()) {
                let k = try str()
                out[k] = try value()
            }
            return out
        }

        public mutating func pulledRows() throws -> [PulledRow] {
            var rows: [PulledRow] = []
            for _ in 0..<(try u32()) {
                let table = try str(), rowId = try str()
                let rev = try u64()
                let deleted = try u8() == 1
                rows.append(PulledRow(table: table, rowId: rowId, rev: rev, deleted: deleted,
                                      row: deleted ? nil : try row()))
            }
            return rows
        }

        private mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
            guard n >= 0, pos + n <= bytes.count else { throw DecodeError.truncated }
            defer { pos += n }
            return bytes[pos..<(pos + n)]
        }

        private func utf8(_ s: ArraySlice<UInt8>) throws -> String {
            guard let str = String(bytes: s, encoding: .utf8) else { throw DecodeError.badUTF8 }
            return str
        }

        private mutating func le(_ n: Int) throws -> UInt64 {
            let s = try take(n)
            var v: UInt64 = 0
            for (i, b) in s.enumerated() { v |= UInt64(b) << (8 * UInt64(i)) }
            return v
        }
    }
}
