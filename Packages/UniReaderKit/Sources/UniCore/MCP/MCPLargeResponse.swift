import Foundation

/// 大响应拦截（2026-12-12 用户要；起因：`list_exercises` 列一套真题 47 道就有 5 万多字，超出 Agent 一次能收的上限，
/// 只能先存文件再用脚本筛）：读取类工具的结果估算超过上限时**先不回内容**，回一条提示——多大、能用哪些参数缩小范围；
/// 真要整份就带 `allow_large: true` 再调一次。只拦读取类（写入 / 导航的事已经做了，结果不能扣）；图片不算（另有上限）。
enum MCPLargeResponse {
    /// 默认上限（估算 token）。Claude Code 单次工具结果默认上限 25000 token，留点余量。
    static let defaultLimit = 20_000
    static let argument = "allow_large"

    /// 能缩小结果的参数（工具有哪个就提哪个，按这个顺序）。
    static let narrowing = ["fields", "limit", "offset", "pages", "page", "filter", "query", "chapter", "tag", "exercise_ids",
                            "document_id", "group", "folder", "source", "ungraded_only", "wrong_only", "since", "until",
                            "start_line", "end_line", "max_chars"]

    /// 模型会看到的那份有多大：有结构化结果看结构化（Claude Code 只给模型看它，见 `MCPToolResult`），否则看文字。
    static func estimatedTokens(result json: MCPObject) -> Int {
        if let s = json["structuredContent"] as? MCPObject,
           let d = try? JSONSerialization.data(withJSONObject: s, options: [.withoutEscapingSlashes]),
           let t = String(data: d, encoding: .utf8) {
            return estimatedTokens(t)
        }
        let texts = (json["content"] as? [MCPObject] ?? []).compactMap { $0["text"] as? String }
        return texts.reduce(0) { $0 + estimatedTokens($1) }
    }

    /// 粗估：ASCII 约 4 个字符一个 token，其余（中文等）一个字符约一个 token。宁可估大。
    static func estimatedTokens(_ s: String) -> Int {
        var ascii = 0, other = 0
        for u in s.unicodeScalars { if u.isASCII { ascii += 1 } else { other += 1 } }
        return (ascii + 3) / 4 + other
    }

    /// 超了上限 → 提示（`isError`：出错的结果不带结构化，不会撞各工具的 `outputSchema`）；没超 → nil。
    static func warning(tool: MCPTool, result json: MCPObject, structured: MCPObject?, limit: Int) -> MCPToolResult? {
        guard json["isError"] as? Bool != true else { return nil }
        let size = estimatedTokens(result: json)
        guard size > limit else { return nil }
        let props = (tool.inputSchema["properties"] as? MCPObject) ?? [:]
        let params = narrowing.filter { props[$0] != nil }
        var text = "\(tool.name) would return about \(size) tokens (limit \(limit)), so nothing was returned."
        if let total = structured?["total"] { text += " It matches \(total) item(s) in all." }
        text += params.isEmpty
            ? " Ask for less if you can."
            : " Narrow it first with " + params.map { "`\($0)`" }.joined(separator: ", ") + (params.contains("fields") ? " (fields returns only the fields you name)." : ".")
        text += " If you really need all of it in one response, call again with `\(argument): true`."
        return MCPToolResult(text: text, isError: true)
    }

    /// 入参 schema 加上 `allow_large`（已有就不动）。
    static func declaringAllowLarge(_ schema: MCPObject) -> MCPObject {
        guard var props = schema["properties"] as? MCPObject, props[argument] == nil else { return schema }
        props[argument] = ["type": "boolean", "default": false,
                           "description": "Return the result even if it is very large (over about \(defaultLimit) tokens). Without it a very large result is held back and you get a hint on how to narrow the request."]
        var s = schema
        s["properties"] = props
        return s
    }
}
