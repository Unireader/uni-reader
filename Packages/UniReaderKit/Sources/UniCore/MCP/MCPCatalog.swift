import Foundation

/// 工具注册表（方案 §5.1 `MCPCatalog`）：名字 → 说明 / 入参 schema / 出参 schema / 分级 / 处理函数。
/// 只依赖 Foundation；具体工具在 `MCPTools+*.swift` 里注册。

/// 一次调用的上下文：谁在调（`initialize` 的 `clientInfo`，写入来源标记要用）+ 写入开关此刻的状态。
public struct MCPCallContext {
    public var clientName: String
    public var clientVersion: String
    public var writesEnabled: Bool
    /// 这次调用来自 App 内置的 Agent 面板（它启动的 Agent 在请求头里带 `AgentFollow.header`）。
    /// 只用来**收紧**（「跟随 Agent」关着时不动阅读区），不授予任何额外权限——所以谁伪造这个头都占不到便宜。
    public var fromInAppAgent = false

    public static let anonymous = MCPCallContext(clientName: "unknown", clientVersion: "", writesEnabled: false)

    public init(clientName: String, clientVersion: String, writesEnabled: Bool, fromInAppAgent: Bool = false) {
        self.clientName = clientName
        self.clientVersion = clientVersion
        self.writesEnabled = writesEnabled
        self.fromInAppAgent = fromInAppAgent
    }
}

/// 「跟随 Agent」开关（`ACP-AGENT-PLAN.md`）：App 内置 Agent 调 `goto` / `open_document` 时，
/// 阅读区跟不跟着跳。默认开。放在这里（只依赖 Foundation）是因为网络队列上的工具要读它。
public enum AgentFollow {
    public static let key = "agentFollow"
    /// App 内置 Agent 连 MCP 时带的请求头（值无意义，有就算）。
    public static let header = "x-unireader-agent"

    public static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// 开关关着时导航类工具给 Agent 的回话：说清楚没动、为什么，免得它以为跳过去了。
    public static let declined = "Follow Agent is turned off in UniReader, so the user's view was not moved. Tell the user which page or document you mean instead of navigating."
}

/// 工具分级（方案 §1 / §6.5）：读取 / 导航（改界面不改数据）/ 写入（受设置里的开关管）。
public enum MCPToolTier {
    /// `delete`：删除类（2026-10-03 起只有 `delete_annotations`，删的先进回收站）。与 `write` 同受写入开关管。
    case read, navigate, write, delete

    /// 协议 `annotations`：客户端据此决定要不要向用户确认。只有 `delete` 标 `destructiveHint: true`。
    public var annotations: MCPObject {
        switch self {
        case .read:     return ["readOnlyHint": true, "openWorldHint": false]
        case .navigate: return ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false]
        case .write:    return ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false]
        case .delete:   return ["readOnlyHint": false, "destructiveHint": true, "idempotentHint": false, "openWorldHint": false]
        }
    }

    public var writes: Bool { self == .write || self == .delete }
}

/// 工具返回：`text` 给模型读，`structured` 给程序用，两份并存（方案 §6.4）；`image` 是页图那类。
///
/// 🔴 **Claude Code 有 `structuredContent` 时只把它给模型，`text` 整段丢掉**（不管有没有 `outputSchema`；
/// 图片照给。2026-10-20 用一个文字、结构化各带不同标记的最小服务实测）。所以 text 里结构化数据没有的话——
/// 「跟随 Agent 关着、视图没动」「已加入回收站」「稍后再调 read_pages」——原先模型根本看不到。
/// 现在短文字（≤ `messageLimit`）抄进结构化结果的 `message` 键，每个 `outputSchema` 也在 `MCPTool.listing()`
/// 里统一声明这个键（`additionalProperties: false`，不声明 Kimi 就判失败）。长文字不抄：那是 read_pages /
/// read_markdown 一类把结构化数据排版成文的，正文本来就在结构化里，抄一遍 token 翻倍。
public struct MCPToolResult {
    public var text: String
    public var structured: MCPObject? = nil
    public var image: (data: Data, mime: String)? = nil
    public var isError = false

    /// 文字抄进结构化结果用的键名，和多长以内才抄（见类型注释）。
    public static let messageKey = "message"
    static let messageLimit = 500

    public static func failure(_ message: String) -> MCPToolResult {
        MCPToolResult(text: message, isError: true)
    }

    /// 结果后面再接一段提示（写入后的公式检查等）。结构化结果里同时进 `message`——Claude Code 只看结构化（见类型注释），
    /// 不放进去模型就看不到；原先的短文字照样抄在前面。
    public mutating func append(notice: String) {
        let before = text
        text = before.isEmpty ? notice : before + "\n\n" + notice
        guard var s = structured else { return }
        let head = (s[Self.messageKey] as? String) ?? (before.count <= Self.messageLimit ? before : "")
        s[Self.messageKey] = head.isEmpty ? notice : head + "\n\n" + notice
        structured = s
    }

    /// `tools/call` 的 `result` 对象。
    public func json() -> MCPObject {
        var content: [MCPObject] = []
        if let image {
            content.append(["type": "image", "data": image.data.base64EncodedString(), "mimeType": image.mime])
        }
        if !text.isEmpty || content.isEmpty {
            content.append(["type": "text", "text": text])
        }
        var out: MCPObject = ["content": content, "isError": isError]
        if var structured, !isError {
            if !text.isEmpty, text.count <= Self.messageLimit, structured[Self.messageKey] == nil {
                structured[Self.messageKey] = text
            }
            out["structuredContent"] = structured
        }
        return out
    }

    /// `outputSchema` 加上可选的 `message` 键（已有就不动）。
    static func declaringMessage(_ schema: MCPObject) -> MCPObject {
        guard var props = schema["properties"] as? MCPObject, props[messageKey] == nil else { return schema }
        props[messageKey] = ["type": "string",
                             "description": "What happened, in a sentence — notices and hints not repeated in the other fields"]
        var s = schema
        s["properties"] = props
        return s
    }

    public init(text: String, structured: MCPObject? = nil, image: (data: Data, mime: String)? = nil, isError: Bool = false) {
        self.text = text
        self.structured = structured
        self.image = image
        self.isError = isError
    }
}

public typealias MCPToolHandler = (MCPCallContext, MCPArgs) async throws -> MCPToolResult

public struct MCPTool {
    public var name: String
    public var title: String
    public var description: String
    public var inputSchema: MCPObject
    public var outputSchema: MCPObject? = nil
    public var tier: MCPToolTier
    /// 导航级工具默认由 `MCPCatalog.call` 统一照「跟随 Agent」拦；导航之外还有副作用的（`open_document` 带 `path` 时的导入）
    /// 设 true，自己判断（只拦显示、副作用照做）。
    public var handlesFollow = false
    public var handler: MCPToolHandler

    /// `tools/list` 里的一项。读取类工具的入参统一多一个 `allow_large`（大响应拦截，见 `MCPLargeResponse`）：
    /// schema 每层都是 `additionalProperties: false`，不声明的话客户端会拒掉这个参数。
    public func listing() -> MCPObject {
        var o: MCPObject = ["name": name, "title": title, "description": description,
                            "inputSchema": tier == .read ? MCPLargeResponse.declaringAllowLarge(inputSchema) : inputSchema,
                            "annotations": tier.annotations]
        if let outputSchema { o["outputSchema"] = MCPToolResult.declaringMessage(outputSchema) }
        return o
    }

    public init(
        name: String,
        title: String,
        description: String,
        inputSchema: MCPObject,
        outputSchema: MCPObject? = nil,
        tier: MCPToolTier,
        handlesFollow: Bool = false,
        handler: @escaping MCPToolHandler
    ) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = inputSchema
        self.outputSchema = outputSchema
        self.tier = tier
        self.handlesFollow = handlesFollow
        self.handler = handler
    }
}

/// `resources/read` 的一项内容：文本或二进制（base64 由这里编）。
public struct MCPResourceContent {
    public var uri: String
    public var mimeType: String
    public var text: String? = nil
    public var blob: Data? = nil

    public func json() -> MCPObject {
        var o: MCPObject = ["uri": uri, "mimeType": mimeType]
        if let text { o["text"] = text }
        if let blob { o["blob"] = blob.base64EncodedString() }
        return o
    }

    public init(uri: String, mimeType: String, text: String? = nil, blob: Data? = nil) {
        self.uri = uri
        self.mimeType = mimeType
        self.text = text
        self.blob = blob
    }
}

/// 资源提供者（方案 §8，批 2）：列表 / 模板 / 按 URI 读。内容与同名工具完全一致，不另起一套读法。
public struct MCPResourceProvider {
    /// `resources/list`：此刻能列出来的具体资源（开着的文档等）。
    public var list: () async -> [MCPObject]
    /// `resources/templates/list`：URI 模板（静态）。
    public var templates: [MCPObject]
    /// `resources/read`：认不出的 URI 抛 `MCPResourceNotFound`。
    public var read: (String) async throws -> MCPResourceContent

    public init(
        list: @escaping () async -> [MCPObject],
        templates: [MCPObject],
        read: @escaping (String) async throws -> MCPResourceContent
    ) {
        self.list = list
        self.templates = templates
        self.read = read
    }
}

/// `resources/read` 找不到 URI（协议错误码 -32002）。
public struct MCPResourceNotFound: Error {
    public let uri: String

    public init(uri: String) {
        self.uri = uri
    }
}

public final class MCPCatalog {
    public private(set) var tools: [MCPTool] = []
    private var byName: [String: MCPTool] = [:]
    /// 批 2 装上；nil = `initialize` 不声明 resources 能力，`resources/*` 应答空列表。
    public var resources: MCPResourceProvider?
    /// 写入类工具（`.write`）成功之后的检查：拿这次的入参，返回要接在结果后面的提示（nil = 没问题）。
    /// App 里装的是公式检查（`LatexCheck`：写进去的公式排不出来就提示 Agent 改，2026-11-17）；测试里不装。
    public var afterWrite: ((MCPObject) async -> String?)?
    /// 读取类工具一次最多回多少（估算的 token 数）；超了先不回内容、回提示（`MCPLargeResponse`）。测试里调小。
    var largeResponseTokens = MCPLargeResponse.defaultLimit
    /// 「跟随 Agent」此刻开没开（默认读 `AgentFollow.enabled`；测试换成固定值）。
    public var followEnabled: () -> Bool = { AgentFollow.enabled }

    public init() {}

    public func register(_ tool: MCPTool) {
        precondition(byName[tool.name] == nil, "MCP 工具重名：\(tool.name)")
        tools.append(tool)
        byName[tool.name] = tool
    }

    public func listing() -> [MCPObject] { tools.map { $0.listing() } }

    /// 执行一个工具。两层错误分开（方案 §4.4）：
    /// - 工具不存在 / 参数不合法 → 抛 `MCPInvalidParams`（调度器映射成 -32602）；
    /// - 执行失败（`MCPToolError` 或任何别的错误）→ `isError: true` 的正常应答，模型读了自己纠正。
    public func call(name: String, arguments: MCPObject, context: MCPCallContext) async throws -> MCPObject {
        guard let tool = byName[name] else {
            throw MCPInvalidParams("unknown tool '\(name)'")
        }
        try Self.checkRequired(tool.inputSchema, arguments)
        let arguments = Self.clamped(tool.inputSchema, arguments)
        if tool.tier.writes, !context.writesEnabled {
            return MCPToolResult.failure("writes are disabled in UniReader › Settings › Agent; ask the user to enable them").json()
        }
        // 「跟随 Agent」关着：App 内置 Agent 的导航一律不动阅读区，回话形状统一（清理方案 T8 / MS D1：原来每个工具自己判断、有的没判断）
        if tool.tier == .navigate, !tool.handlesFollow, context.fromInAppAgent, !followEnabled() {
            return MCPToolResult(text: AgentFollow.declined, structured: [:]).json()
        }
        do {
            var result = try await tool.handler(context, MCPArgs(arguments))
            if tool.tier == .write, !result.isError, let check = afterWrite, let notice = await check(arguments) {
                result.append(notice: notice)
            }
            let json = result.json()
            // 大响应拦截（2026-12-12 用户要）：只拦读取类——写入 / 导航已经做了，结果不能扣
            if tool.tier == .read, (try? MCPArgs(arguments).bool(MCPLargeResponse.argument, default: false)) != true,
               let warning = MCPLargeResponse.warning(tool: tool, result: json, structured: result.structured, limit: largeResponseTokens) {
                return warning.json()
            }
            return json
        } catch let e as MCPInvalidParams {
            throw e
        } catch let e as MCPToolError {
            return MCPToolResult.failure(e.message).json()
        } catch {
            return MCPToolResult.failure("\(tool.name) failed: \(error.localizedDescription)").json()
        }
    }

    /// 入参里的全部字符串（逐层展开对象 / 数组）。给 `afterWrite` 用：各工具的正文字段名不一样（`text` / `new_text` /
    /// `edits[].new_text` / 习题的 `stem`、`options` …），一律扫一遍——不含 `$` 的字段查起来零成本。
    public static func strings(in value: Any) -> [String] {
        switch value {
        case let s as String: return [s]
        case let o as MCPObject: return o.keys.sorted().flatMap { strings(in: o[$0]!) }
        case let a as [Any]: return a.flatMap { strings(in: $0) }
        default: return []
        }
    }

    /// 只查 `required` 列表——类型由各工具的 `MCPArgs` 读取器逐个判（错了同样是 -32602）。
    /// 顶层整数 / 小数参数夹进 schema 声明的 `minimum` / `maximum`（清理方案 T8 / MS D3：范围只在 schema 里写一次，
    /// 处理函数不再各自手写 `min(max(...))`——原来 20 处，有的和 schema 对不上）。照旧宽容：超出的夹到边上，不报错；
    /// 不是数的原样留给处理函数报类型错。
    static func clamped(_ schema: MCPObject, _ args: MCPObject) -> MCPObject {
        guard let props = schema["properties"] as? MCPObject else { return args }
        var out = args
        for (key, v) in args {
            guard let p = props[key] as? MCPObject, ["integer", "number"].contains(p["type"] as? String ?? "") else { continue }
            let lo = (p["minimum"] as? NSNumber)?.doubleValue, hi = (p["maximum"] as? NSNumber)?.doubleValue
            guard lo != nil || hi != nil else { continue }
            let d: Double
            if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { d = n.doubleValue }
            else if let t = v as? String, let x = Double(t.trimmingCharacters(in: .whitespaces)) { d = x }
            else { continue }
            let c = min(max(d, lo ?? -.infinity), hi ?? .infinity)
            guard c != d else { continue }
            out[key] = p["type"] as? String == "integer" ? NSNumber(value: Int(c)) : NSNumber(value: c)
        }
        return out
    }

    private static func checkRequired(_ schema: MCPObject, _ args: MCPObject) throws {
        guard let required = schema["required"] as? [String] else { return }
        for key in required where args[key] == nil || args[key] is NSNull {
            throw MCPInvalidParams("argument '\(key)' is required")
        }
    }
}
