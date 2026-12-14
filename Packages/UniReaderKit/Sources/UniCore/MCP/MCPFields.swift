import Foundation

/// 列表工具的 `fields` 参数（2026-12-12 Agent 反映：`list_exercises` 一套真题 47 道就有 5 万多字，只想要题号、答案、对错）：
/// 每一项只留点名的键，外加认它用的键（`always`，如 `id`）。点了没有的键报参数错，并列出能点的，免得悄悄回一堆空对象。
public enum MCPFields {
    /// `fields` 参数的 schema。`known` = 能点的键（写进说明里）。
    public static func schema(_ known: [String], always: [String]) -> MCPObject {
        MCPSchema.array(of: MCPSchema.string("field name"),
                        "Return only these fields of each item (\(always.joined(separator: ", ")) always included), to keep a long list small. Omit for every field. Fields: \(known.sorted().joined(separator: ", ")).")
    }

    /// 读 `fields` 并核对；nil = 没给（全要）。
    public static func read(_ args: MCPArgs, known: [String], key: String = "fields") throws -> Set<String>? {
        guard let list = try args.strings(key) else { return nil }
        let bad = list.filter { !known.contains($0) }
        guard bad.isEmpty else {
            throw MCPInvalidParams("unknown field(s) in '\(args.name(key))': \(bad.joined(separator: ", ")); valid: \(known.sorted().joined(separator: ", "))")
        }
        return Set(list)
    }

    /// 每一项只留 `fields` + `always`（`fields` 为 nil 原样返回）。
    public static func pick(_ items: [MCPObject], _ fields: Set<String>?, always: [String]) -> [MCPObject] {
        guard let fields else { return items }
        let keep = fields.union(always)
        return items.map { $0.filter { keep.contains($0.key) } }
    }
}
