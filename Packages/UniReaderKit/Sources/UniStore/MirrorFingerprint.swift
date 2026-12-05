import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto          // Linux 上的服务器（swift-crypto，API 与 CryptoKit 相同）
#endif

/// 离线镜像三方合并的**行指纹**（方案见 `OFFLINE-MIRROR-PLAN.md` §3）。
///
/// 用途：镜像库里的 `sync_base(tbl,row_id,fp)` 记下「建镜像那一刻」每行的样子；合并时重算一遍
/// 就能判出新增 / 删除 / 修改，**不需要墓碑表、不需要改任何写路径、不需要动 schema 契约**。
///
/// 🔴 **跨端契约：与安卓 `local/store/MirrorFp.kt` 必须字节一致**，改一边必须同步另一边，
/// 并让 `Packages/UniReaderKit/Tests/UniStoreTests/MirrorFpTests.swift` 与安卓 `MirrorFpTest` 跑同一组向量（同 `wire-cross-test` 的既有纪律）。
/// 两端算出的 fp 差一个 bit，整张表就会被误判成「全都改过」——干跑预览里刷出几万条，等于这功能废了。
///
/// ## 编码
///
/// 每列按 `enc()` 编码，列间以 `0x1F` 分隔，整串 SHA-256，取**前 16 个 hex 字符**。
/// ```
/// enc(NULL)    = 0x00
/// enc(INTEGER) = 0x01 + 十进制 ASCII（含负号）
/// enc(REAL)    = 0x02 + IEEE754 双精度 8 字节【小端】原始字节
/// enc(TEXT)    = 0x03 + UTF-8 原文
/// enc(BLOB)    = 0x04 + 原字节
/// ```
/// - **REAL 走原始字节而不是十进制文本**：`%.17g` 这类格式化在两端的实现不保证逐字符一致，
///   而 fp 差一个字符就是全表误判。位模式是 IEEE754 定死的，没有解释空间。
/// - **首字节是类型标签，不是「非空」标志**：只用一个 `0x01` 的话，NULL 撞空 TEXT、
///   空 TEXT 撞空 BLOB、`int 1` 撞 `text "1"`。这些撞法**眼下都碰不着**（同一列的声明类型固定，
///   见 `coerce`），但那是"因为别处不会那么用"的侥幸；带上类型标签编码就是单射的，
///   一整类「这样安不安全」的推理直接不用做，代价是零。
/// - 值按**列的声明类型**强制归一（见 `coerce`），不看它在库里实际存成了什么存储类：
///   同一个 `read_zoom=1`，一端绑 `Double` 存成 REAL、另一端绑 `Int` 存成 INTEGER，
///   不归一就是「明明没改却判成改了」。
public enum MirrorFp {

    // MARK: - 表规格

    public enum ColType { case int, real, text, blob }

    public struct Column {
        public let name: String
        public let type: ColType
        public init(_ name: String, _ type: ColType) { self.name = name; self.type = type }
    }

    /// 一张参与同步的表：主键列 + 参与指纹的列（**顺序即契约**）+ 冲突时按哪一列判新旧。
    public struct TableSpec {
        public let table: String
        public let key: String
        public let columns: [Column]
        /// 两端都改了同一行时，按这一列的 ISO-8601 时间戳取新的（方案 §6）。
        /// nil = 这张表没有时间戳列，冲突一律**保留源盘那份**并报告。
        ///
        /// 放在表规格里而不是另起一张映射表：这一列就在上面 `columns` 里躺着，
        /// 分开写迟早出现「加了 updated_at 却忘了登记 LWW」。
        public let lww: String?

        public init(table: String, key: String, columns: [Column], lww: String? = nil) {
            self.table = table; self.key = key; self.columns = columns; self.lww = lww
        }
    }

    /// 🔴 **列顺序是写死的，不许改成读 `PRAGMA table_info`。**
    /// 那个顺序对「全新建的 v12 库」和「v1 一路 ALTER 上来的 v12 库」**是不一样的**
    /// （`ADD COLUMN` 永远追加在末尾），拿它当契约 = 同一份数据在两台机器上算出两个 fp。
    /// 这里的顺序 = 全新库 `CREATE TABLE` 里的顺序（也就是安卓 `Schema.kt` 建出来的那个）。
    ///
    /// 表的取舍见 `OFFLINE-MIRROR-PLAN.md` §4：`location` 是设备本地事实**绝不同步**、
    /// `ocr_page` 纯 additive 走 `INSERT OR IGNORE` 不需要 base。
    public static let specs: [TableSpec] = [
        TableSpec(table: "document", key: "id", columns: [
            Column("id", .text), Column("title", .text), Column("page_count", .int),
            Column("added_at", .text), Column("sort_order", .int),
            Column("read_page", .int), Column("read_frac", .real),
            Column("read_zoom", .real), Column("read_hfrac", .real),
            Column("group_name", .text), Column("canvas_mode", .int),
            // ⚠️ `last_opened_at` **刻意不在这里**（方案 §4）：进了指纹的话，「在镜像上翻开过这本书」
            // 就会把整行标记成「改过」，干跑预览里满屏都是无意义条目。合并时无条件取 max 即可。
        ],
        // 🔴 用 `last_opened_at` 当 LWW 依据（2026-09-01 实测后加）。这张表**没有** `updated_at`，
        // 原先 lww=nil ⇒ 落到「没有时间戳可比，保留硬盘那份」——于是**在离线副本上读到哪儿会被
        // 静默丢弃**，而方案 §13 拍板过「阅读进度跨镜像同步」。`last_opened_at` 是 NOT NULL、
        // 一定有值，而且语义正好：**谁最后打开过这本书，谁那份进度就是更近的那次阅读的结果**。
                  lww: "last_opened_at"),
        TableSpec(table: "variant", key: "id", columns: [
            Column("id", .text), Column("document_id", .text), Column("content_hash", .text),
            Column("page_count", .int), Column("added_at", .text),
        ]),
        TableSpec(table: "note", key: "id", columns: [
            Column("id", .text), Column("document_id", .text), Column("kind", .int), Column("page", .int),
            Column("anchor_x", .real), Column("anchor_y", .real),
            Column("anchor_w", .real), Column("anchor_h", .real),
            Column("payload", .blob), Column("created_at", .text), Column("updated_at", .text),
        ], lww: "updated_at"),
        TableSpec(table: "ink_layer", key: "id", columns: [
            Column("id", .text), Column("document_id", .text), Column("name", .text),
            Column("color_key", .text), Column("sort_order", .int), Column("visible", .int),
            Column("created_at", .text),
        ]),
        TableSpec(table: "scratch_pad", key: "id", columns: [
            Column("id", .text), Column("document_id", .text), Column("title", .text),
            Column("anchor_page", .int), Column("anchor_x", .real), Column("anchor_y", .real),
            Column("bg", .text), Column("pattern", .text), Column("show_page", .int),
            Column("created_at", .text), Column("updated_at", .text),
        ], lww: "updated_at"),
        // v15：Markdown 笔记的**元数据行**（`MARKDOWN-NOTES-PLAN.md §2.2`）。正文是 `Notes/` 下的文件，
        // 不在这张表里——它按 `Images/` 那条纯 additive 通道复制，两边同一篇都改过时**不合并正文**、
        // 按 `updated_at` 整份取新（欠账，方案 §7）。这里合并的只是标题 / 路径 / 分组 / 位次。
        TableSpec(table: "md_doc", key: "id", columns: [
            Column("id", .text), Column("title", .text), Column("rel_path", .text),
            Column("group_name", .text), Column("sort_order", .int),
            Column("created_at", .text), Column("updated_at", .text),
            // `last_opened_at` 同 `document`：刻意不进指纹（翻开过一次就满屏「改过」）。
        ], lww: "updated_at"),
        // v16：画板笔记（`BOARD-NOTE-PLAN.md §6`）。父表在前（`board_item.board_id` 指向它），两张都按
        // `updated_at` 取新；`board_item` 一条一行，两边各加的笔迹 / 图自然并起来。
        // `last_opened_at` 同 `document` / `md_doc`：刻意不进指纹。`viewport_x`/`viewport_y`/`viewport_zoom`
        // （v19，记上次滚动位置）同理刻意不进——单纯翻看挪了挪视口不算内容修改，进了指纹会把
        // 「只是看了看」的画板判成「改过」。
        TableSpec(table: "board_note", key: "id", columns: [
            Column("id", .text), Column("title", .text), Column("bg", .text), Column("pattern", .text),
            Column("group_name", .text), Column("created_at", .text), Column("updated_at", .text),
        ], lww: "updated_at"),
        // v17：分页画板的页（`BOARD-NOTE-PLAN.md §9`），在 board_note 之后、board_item 之前（外键序）。
        TableSpec(table: "board_page", key: "id", columns: [
            Column("id", .text), Column("board_id", .text), Column("sort_key", .real),
            Column("width", .real), Column("height", .real), Column("template", .text),
            Column("created_at", .text), Column("updated_at", .text),
        ], lww: "updated_at"),
        TableSpec(table: "board_item", key: "id", columns: [
            Column("id", .text), Column("board_id", .text), Column("kind", .int),
            Column("x", .real), Column("y", .real), Column("w", .real), Column("h", .real),
            Column("payload", .blob), Column("created_at", .text), Column("updated_at", .text),
        ], lww: "updated_at"),
        // v20：习题（`EXERCISE-PLAN.md §10.3`，2026-10-11 起同步）。父表在前（`exercise_attempt.exercise_id` 指向它）。
        // `exercise` 按 `updated_at` 取新（收藏 / 进出错题本 / 设章节都改它）；`exercise_attempt` 一次作答一行、
        // 两边各做的自然并起来，没有修改时间（只有 Mac 重判会改 `correct`）→ 冲突保留源盘。
        // 列序 = 全新库 `CREATE TABLE` 的顺序（`chapter` / `source` 在表尾）。
        // v22（`EXERCISE-PLAN.md §12`）表尾多一列笔记 `note`；写笔记也改 `updated_at`，照样按它取新。
        // v24 再多一列题目标签 `tags`（JSON 字符串数组），同样改 `updated_at`。
        // v27 再多一列高亮 `marks`（JSON 数组，`EXERCISE-PLAN.md §32`），同样改 `updated_at`。
        TableSpec(table: "exercise", key: "id", columns: [
            Column("id", .text), Column("document_id", .text), Column("page", .int), Column("seq", .int),
            Column("kind", .int), Column("number", .text), Column("section", .text), Column("payload", .blob),
            Column("starred", .int), Column("wrong", .int), Column("source", .text),
            Column("created_at", .text), Column("updated_at", .text), Column("chapter", .text),
            Column("note", .text), Column("tags", .text), Column("marks", .text),
        ], lww: "updated_at"),
        // v21（`EXERCISE-PLAN.md §11`）表尾多三列：手写 / 谁判的 / Agent 评语。自己判、Agent 判都会改已有的行，
        // 只在 Mac 上发生（安卓本轮不做填空 / 主观题），三方合并下单边改动照常取改了的那边。
        TableSpec(table: "exercise_attempt", key: "id", columns: [
            Column("id", .text), Column("exercise_id", .text), Column("answer", .text), Column("correct", .int),
            Column("elapsed_ms", .int), Column("created_at", .text), Column("source", .text),
            Column("ink", .blob), Column("judged_by", .text), Column("feedback", .text),
        ]),
        // v23：Agent 上下文（`ACP-AGENT-PLAN.md §12`），工作区级、没有子表。改标题 / 改摘要都改 `updated_at`，按它取新。
        TableSpec(table: "agent_context", key: "id", columns: [
            Column("id", .text), Column("title", .text), Column("summary", .text), Column("agent", .text),
            Column("session_id", .text), Column("created_at", .text), Column("updated_at", .text),
        ], lww: "updated_at"),
        // v25：Agent 记忆与对话记录（`ACP-AGENT-PLAN.md §21–22`），工作区级、没有子表。记忆改了就改 `updated_at`；
        // 对话记录只追加（`updated_at` = `created_at`），两张都按 `updated_at` 取新。
        TableSpec(table: "agent_memory", key: "id", columns: [
            Column("id", .text), Column("content", .text), Column("agent", .text),
            Column("created_at", .text), Column("updated_at", .text),
        ], lww: "updated_at"),
        TableSpec(table: "agent_turn", key: "id", columns: [
            Column("id", .text), Column("conversation_id", .text), Column("agent", .text), Column("session_id", .text),
            Column("user_text", .text), Column("reply_text", .text), Column("created_at", .text), Column("updated_at", .text),
        ], lww: "updated_at"),
        // v26：日程（`SCHEDULE-PLAN.md`），工作区级。计划与事项各自按 `updated_at` 取新（改标题 / 打勾 / 挪日子都改它）；
        // 事项的 `plan_id` 只是个标签，删计划时连事项一起删（先进回收站），合并时两张表各管各的行。
        TableSpec(table: "schedule_plan", key: "id", columns: [
            Column("id", .text), Column("title", .text), Column("goal", .text), Column("agent", .text),
            Column("created_at", .text), Column("updated_at", .text),
        ], lww: "updated_at"),
        TableSpec(table: "schedule_item", key: "id", columns: [
            Column("id", .text), Column("plan_id", .text), Column("title", .text), Column("detail", .text),
            Column("day", .text), Column("start_min", .int), Column("duration_min", .int), Column("done_at", .text),
            Column("result", .text), Column("seq", .int), Column("agent", .text),
            Column("created_at", .text), Column("updated_at", .text),
        ], lww: "updated_at"),
        // 网页（`WEB-DOC-PLAN.md §4`）：清单随行走（文件按哈希另补，同图片）；重新导入 = 换清单、改 `updated_at`。
        // `last_opened_at` 同 `document` / `board_note`：刻意不进指纹。
        TableSpec(table: "web_doc", key: "id", columns: [
            Column("id", .text), Column("title", .text), Column("entry", .text), Column("manifest", .text),
            Column("bytes", .int), Column("group_name", .text), Column("created_at", .text), Column("updated_at", .text),
        ], lww: "updated_at"),
        // 网页存的数据（`WEB-DOC-PLAN.md §5`）：一个键一行，两边都改了按 `updated_at` 取新。
        TableSpec(table: "web_kv", key: "id", columns: [
            Column("id", .text), Column("web_id", .text), Column("key", .text), Column("value", .text),
            Column("updated_at", .text),
        ], lww: "updated_at"),
        TableSpec(table: "meta", key: "key", columns: [
            Column("key", .text), Column("value", .text),
        ]),
    ]

    public static func spec(_ table: String) -> TableSpec? { specs.first { $0.table == table } }

    /// `meta` 表里**参与同步**的键（方案 §4）。`meta` 是个杂物袋：既有工作区级配置（该同步），
    /// 也有本机状态与库自身属性（绝不能同步）。所以它跟别的表不一样，除了列规格还要一张键白名单。
    ///
    /// 刻意在外的：`schema_version`/`created_at`（库自身属性）、`open_documents`（本机开着哪几篇）、
    /// `workspace_id`/`mirror_*`/`offline_checkouts`（血缘元数据 —— 同步它们就是让两边互相
    /// 把对方的身份覆盖掉）。
    ///
    /// `note_sources`（引用的笔记目录）2026-10-29 起同步：每个目录可以记几条路径、每台电脑用本机存在的那条
    /// （`MARKDOWN-NOTES-PLAN.md §10`），两端都改了按目录合并路径（`MirrorDiff.mergeNoteSources`）。
    /// ⚠️ 安卓 `MirrorFp.kt` 的白名单还没有它（平板上打不开外部目录）；哪天加上，合并也要照搬过去。
    ///
    /// `board_order` / `exercise_order` / `note_order`（侧栏拖拽排出来的手动顺序，`SIDEBAR-DRAG-PLAN.md`）2026-10-31 起同步：
    /// 两端都改了按 meta 的老规矩保留源那份（没有时间戳可比）。安卓的白名单没有它们（平板上不拖）；
    /// 服务器认这张白名单，**旧版服务器会把它们丢掉**（推送整理那一步记成 unchanged），换了新服务器才跨设备同步。
    public static let syncedMetaKeys: Set<String> = ["workspace_name", "note_types", "note_sources",
                                              "board_order", "exercise_order", "note_order"]

    /// `document` 里纯粹表示「读到哪儿」的列。
    ///
    /// 两端各翻过同一本书，这几列就都会变 —— 那是**正常使用**，不是冲突。按 `last_opened_at`
    /// 取最近读过的那次即可，不该弹到用户面前让他裁决（2026-09-01 用户实测："几乎什么都没动"
    /// 却收到一条看不懂的冲突）。除这几列之外还有差异，才是真冲突。
    public static let progressColumns: Set<String> = ["read_page", "read_frac", "read_zoom", "read_hfrac"]

    /// 忽略掉某些列之后这一行的指纹，用来判断「两端的差异是不是只在那几列上」。
    public static func fingerprint(row: [String: Any], spec: TableSpec, ignoring: Set<String>) -> String {
        fingerprint(spec.columns.filter { !ignoring.contains($0.name) }
            .map { coerce(row[$0.name], as: $0.type) })
    }

    // MARK: - 值与编码

    public enum Value: Equatable {
        case null
        case int(Int64)
        case real(Double)
        case text(String)
        case blob(Data)
    }

    public static let separator: UInt8 = 0x1F

    /// 类型标签（编码首字节）。**跨端契约，值不许改。**
    public static let tagNull: UInt8 = 0x00
    public static let tagInt: UInt8 = 0x01
    public static let tagReal: UInt8 = 0x02
    public static let tagText: UInt8 = 0x03
    public static let tagBlob: UInt8 = 0x04

    public static func enc(_ v: Value) -> Data {
        switch v {
        case .null:
            return Data([tagNull])
        case .int(let n):
            return Data([tagInt]) + Data(String(n).utf8)
        case .real(let d):
            return Data([tagReal]) + Data(le8(canonical(d)))
        case .text(let s):
            return Data([tagText]) + Data(s.utf8)
        case .blob(let b):
            return Data([tagBlob]) + b
        }
    }

    /// 规格化浮点：`-0.0` 归 `+0.0`、任何 NaN 归同一个位模式。
    /// 两端在这两处的位模式本来就不保证一致，而它们**语义上没有区别**——不归一就是无谓的全表误判。
    public static func canonical(_ d: Double) -> Double {
        if d.isNaN { return Double(bitPattern: 0x7ff8_0000_0000_0000) }
        if d == 0 { return 0 }        // -0.0 == 0.0 为真，于是这一句把 -0.0 也拍平
        return d
    }

    public static func le8(_ d: Double) -> [UInt8] {
        let bits = d.bitPattern
        return (0..<8).map { UInt8truncating(bits >> (8 * UInt64($0))) }
    }

    private static func UInt8truncating(_ x: UInt64) -> UInt8 { UInt8(x & 0xFF) }

    /// 一行的指纹：各列 `enc()` 以 `0x1F` 相连 → SHA-256 → 前 16 个 hex 字符。
    ///
    /// 连接服务器时每次推送前都要把全库每行算一遍（`SyncClient.localChanges`），所以这里直接往一个缓冲里写、
    /// 不为每列另建 `Data`，hex 也查表拼（2026-11-10 采样：`String(format:)` 和每列的小块分配占了大头）。
    /// 🔴 写进去的字节必须与 `enc()` 逐字节相同（跨端契约，向量 `spike/mirror-fp-vectors.txt`）。
    public static func fingerprint(_ values: [Value]) -> String {
        var buf = [UInt8]()
        buf.reserveCapacity(256)
        for (i, v) in values.enumerated() {
            if i > 0 { buf.append(separator) }
            switch v {
            case .null:
                buf.append(tagNull)
            case .int(let n):
                buf.append(tagInt)
                buf.append(contentsOf: String(n).utf8)
            case .real(let d):
                buf.append(tagReal)
                let bits = canonical(d).bitPattern
                for k in 0..<8 { buf.append(UInt8(truncatingIfNeeded: bits >> (8 * UInt64(k)))) }
            case .text(let s):
                buf.append(tagText)
                buf.append(contentsOf: s.utf8)
            case .blob(let b):
                buf.append(tagBlob)
                buf.append(contentsOf: b)
            }
        }
        let digest = SHA256.hash(data: buf)
        var hex = [UInt8]()
        hex.reserveCapacity(16)
        for byte in digest.prefix(8) {
            hex.append(hexDigits[Int(byte >> 4)])
            hex.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: hex, as: UTF8.self)
    }

    private static let hexDigits = Array("0123456789abcdef".utf8)

    // MARK: - 从查询结果取值

    /// 把 `SQLiteDB.query` 返回的一行（列名 → `String`/`Int64`/`Double`/`Data`/`NSNull`）
    /// 按 spec 的**声明类型**归一成 `Value`。缺列按 NULL 处理（老库少一列时不炸）。
    public static func coerce(_ raw: Any?, as type: ColType) -> Value {
        guard let raw, !(raw is NSNull) else { return .null }
        switch type {
        case .int:
            if let n = raw as? Int64 { return .int(n) }
            if let n = raw as? Int { return .int(Int64(n)) }
            if let d = raw as? Double { return .int(Int64(d)) }
            if let s = raw as? String { return .int(Int64(s) ?? 0) }
            if let b = raw as? Data { return .int(Int64(String(decoding: b, as: UTF8.self)) ?? 0) }
            return .null
        case .real:
            if let d = raw as? Double { return .real(d) }
            if let n = raw as? Int64 { return .real(Double(n)) }
            if let n = raw as? Int { return .real(Double(n)) }
            if let s = raw as? String { return .real(Double(s) ?? 0) }
            if let b = raw as? Data { return .real(Double(String(decoding: b, as: UTF8.self)) ?? 0) }
            return .null
        case .text:
            if let s = raw as? String { return .text(s) }
            if let n = raw as? Int64 { return .text(String(n)) }
            if let n = raw as? Int { return .text(String(n)) }
            if let d = raw as? Double { return .text(String(d)) }
            if let b = raw as? Data { return .text(String(decoding: b, as: UTF8.self)) }
            return .null
        case .blob:
            if let b = raw as? Data { return .blob(b) }
            if let s = raw as? String { return .blob(Data(s.utf8)) }
            return .null
        }
    }

    /// 一行（列名 → 值）按 spec 算指纹。
    public static func fingerprint(row: [String: Any], spec: TableSpec) -> String {
        fingerprint(spec.columns.map { coerce(row[$0.name], as: $0.type) })
    }

    /// 整表：`row_id → fp`。`rows` 用 `SELECT * FROM <表>` 的结果即可（列多了不影响，按 spec 取）。
    public static func fingerprints(rows: [[String: Any]], spec: TableSpec) -> [String: String] {
        var out: [String: String] = [:]
        out.reserveCapacity(rows.count)
        for row in rows {
            guard case .text(let id) = coerce(row[spec.key], as: .text) else { continue }
            out[id] = fingerprint(row: row, spec: spec)
        }
        return out
    }
}
