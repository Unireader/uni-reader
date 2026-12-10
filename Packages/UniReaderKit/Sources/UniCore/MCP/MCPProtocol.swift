import Foundation

/// MCP 协议层（方案 §4）：JSON-RPC 2.0 编解码、旧版（2025-03-26 ~ 2025-11-25）握手与会话、方法调度。
/// 只依赖 Foundation；**不碰网络**——`dispatch(...)` 是「(会话, 请求字节) → 应答」的纯逻辑，测试直接喂 JSON（`MCPProtocolTests`）。
///
/// 会话参数**可空**：新版协议（2026-07-28，`server/discover`，批 1c）没有会话，接上时只加方法、不改调度结构。
public enum MCPVersions {
    /// 能应答的旧版版本号（差异对我们用到的方法没有影响，见方案 §4.1）。
    public static let supported = ["2025-11-25", "2025-06-18", "2025-03-26"]
    public static let latest = "2025-11-25"

    /// 协商：客户端要的我们有就用它的，否则给我们最新的（协议规定，客户端不接受就自己断开）。
    static func negotiate(_ requested: String?) -> String {
        if let requested, supported.contains(requested) { return requested }
        return latest
    }
}

/// JSON-RPC 错误码。
public enum JSONRPCCode {
    static let parseError = -32700
    public static let invalidRequest = -32600
    static let methodNotFound = -32601
    static let invalidParams = -32602
    static let internalError = -32603
    /// 旧版握手前就来别的请求（协议没给固定码，用服务端保留区）。
    public static let notInitialized = -32002
    /// `resources/read` 找不到 URI（协议规定的码，与上面同值是协议自己的安排）。
    static let resourceNotFound = -32002
}

/// 一个旧版会话（`Mcp-Session-Id`）。只在 `MCPSessionStore` 的 actor 里改。
public struct MCPSession {
    public let id: String
    public var protocolVersion: String
    public var clientName: String
    public var clientVersion: String
    public let createdAt: Date
    var lastSeen: Date

    /// 随机 32 字节十六进制；协议只要求可见 ASCII，十六进制最省事。
    static func makeID() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }
}

/// 会话表。`actor`：请求从网络队列来、面板从主线程读，两边都要碰它。
///
/// 🔴 **不认识的会话 id 一律接纳，不回 404**（2026-10-20 改）。协议允许服务端让会话过期后回 404、由客户端重新
/// `initialize`，但官方 TypeScript SDK（Claude Code 用的就是它）收到 404 只抛错、不重新握手。原先「30 分钟没动静
/// 就清 + App 重启全丢」的结果就是：放一阵不用、电脑睡一觉、App 一更新，Claude Code 那边就一直显示断开，
/// 只能手动 `/mcp` 重连。会话在这里不是门禁（门禁是口令），只用来记 `clientInfo`（写入来源标记要用），所以：
/// - `sessions`（活跃表，面板「已连接的客户端」）照旧按 `maxIdle` 清，只影响面板；
/// - 另记一份 `remembered`（id → 客户端），存进 UserDefaults 跨重启保留，最多 `rememberLimit` 条；
/// - `touch` 先查活跃表、再查 `remembered`，都没有就按 "unknown" 客户端接纳。
public actor MCPSessionStore {
    private var sessions: [String: MCPSession] = [:]
    private var remembered: [String: MCPSession] = [:]
    /// 多久没动静就从活跃表里清（方案 §4.2：30 分钟）。
    let maxIdle: TimeInterval
    /// `remembered` 存在哪个 UserDefaults 键；nil = 只在内存（测试用，不写 plist）。
    private let defaultsKey: String?
    static let rememberLimit = 100

    public init(maxIdle: TimeInterval = 30 * 60, defaultsKey: String? = "mcpSessions") {
        self.maxIdle = maxIdle
        self.defaultsKey = defaultsKey
        guard let defaultsKey, let rows = UserDefaults.standard.array(forKey: defaultsKey) as? [[String: Any]] else { return }
        for r in rows {
            guard let id = r["id"] as? String, let client = r["client"] as? String else { continue }
            let created = Date(timeIntervalSince1970: (r["created"] as? Double) ?? 0)
            remembered[id] = MCPSession(id: id, protocolVersion: (r["protocol"] as? String) ?? MCPVersions.latest,
                                        clientName: client, clientVersion: (r["version"] as? String) ?? "",
                                        createdAt: created, lastSeen: created)
        }
    }

    public func create(protocolVersion: String, clientName: String, clientVersion: String) -> MCPSession {
        let s = MCPSession(id: MCPSession.makeID(), protocolVersion: protocolVersion,
                           clientName: clientName, clientVersion: clientVersion, createdAt: .now, lastSeen: .now)
        sessions[s.id] = s
        remembered[s.id] = s
        persist()
        return s
    }

    /// 取会话并刷新「最近见到」；不认识的 id 接纳（见类型注释），所以总有返回。
    public func touch(_ id: String) -> MCPSession {
        var s = sessions[id] ?? remembered[id]
            ?? MCPSession(id: id, protocolVersion: MCPVersions.latest, clientName: "unknown", clientVersion: "",
                          createdAt: .now, lastSeen: .now)
        s.lastSeen = .now
        sessions[id] = s
        return s
    }

    /// 客户端主动结束（DELETE）：两份都删。
    public func remove(_ id: String) {
        sessions.removeValue(forKey: id)
        if remembered.removeValue(forKey: id) != nil { persist() }
    }

    /// 停服务 / 改口令 / 改端口时清活跃表。`remembered` 留着：客户端回来时名字还在
    /// （口令换了的话它先吃 401，跟会话无关）。
    public func removeAll() { sessions.removeAll() }

    private func persist() {
        let kept = remembered.values.sorted { $0.createdAt > $1.createdAt }.prefix(Self.rememberLimit)
        remembered = Dictionary(uniqueKeysWithValues: kept.map { ($0.id, $0) })
        guard let defaultsKey else { return }
        UserDefaults.standard.set(kept.map { s -> [String: Any] in
            ["id": s.id, "client": s.clientName, "version": s.clientVersion,
             "protocol": s.protocolVersion, "created": s.createdAt.timeIntervalSince1970]
        }, forKey: defaultsKey)
    }

    public func sweep(now: Date = .now) {
        sessions = sessions.filter { now.timeIntervalSince($0.value.lastSeen) < maxIdle }
    }

    public var all: [MCPSession] { sessions.values.sorted { $0.createdAt < $1.createdAt } }
    public var count: Int { sessions.count }
}

/// 服务器自述（`initialize` 应答里的 `serverInfo` + `instructions`）。
public struct MCPServerInfo {
    public var name: String
    public var version: String
    /// 给模型看的使用说明（英文）。
    public var instructions: String

    public init(name: String, version: String, instructions: String) {
        self.name = name
        self.version = version
        self.instructions = instructions
    }
}

/// 调度结果；HTTP 层据此定状态码与头。
public enum MCPDispatchOutcome {
    /// 一个 JSON-RPC 应答对象（HTTP 200）。
    case response(MCPObject)
    /// 通知：没有 `id`，不应答（HTTP 202 空体）。
    case accepted
    /// `initialize` 成功：新会话 + 应答（HTTP 200 + `Mcp-Session-Id`）。
    case initialized(MCPSession, response: MCPObject)
}

public struct MCPDispatcher {
    public let catalog: MCPCatalog
    public let info: MCPServerInfo
    public let sessions: MCPSessionStore
    /// 每次调用时问一下写入开关（设置可能随时改）。
    public let writesEnabled: () -> Bool

    /// 处理一条 HTTP 请求体。`session` = HTTP 层按 `Mcp-Session-Id` 查到的会话（没带/查不到 = nil）。
    /// `inAppAgent` = 请求带了 `AgentFollow.header`（App 内置 Agent 面板启动的 Agent）。
    public func dispatch(body: Data, session: MCPSession?, inAppAgent: Bool = false) async -> MCPDispatchOutcome {
        guard let parsed = MCPJSON.parse(body) else {
            return .response(Self.error(id: nil, code: JSONRPCCode.parseError, message: "parse error: body is not valid JSON"))
        }
        if parsed is [Any] {
            // 2025-06-18 起协议已去掉批量（方案 §4.2）
            return .response(Self.error(id: nil, code: JSONRPCCode.invalidRequest, message: "JSON-RPC batches are not supported"))
        }
        guard let obj = parsed as? MCPObject, obj["jsonrpc"] as? String == "2.0",
              let method = obj["method"] as? String else {
            return .response(Self.error(id: (parsed as? MCPObject)?["id"], code: JSONRPCCode.invalidRequest,
                                        message: "invalid request: need jsonrpc \"2.0\" and a method"))
        }
        let params = (obj["params"] as? MCPObject) ?? [:]
        let id = obj["id"]
        let isNotification = id == nil || id is NSNull

        if isNotification {
            // notifications/initialized、notifications/cancelled 等：收下、不处理（所有操作都有上限，见方案 §4.2）
            return .accepted
        }

        switch method {
        case "initialize":
            return await initialize(id: id!, params: params)
        case "ping":
            return .response(Self.result(id: id!, [:]))
        default:
            break
        }

        guard let session else {
            return .response(Self.error(id: id!, code: JSONRPCCode.notInitialized,
                                        message: "session not initialized; send initialize first"))
        }
        let ctx = MCPCallContext(clientName: session.clientName, clientVersion: session.clientVersion,
                                 writesEnabled: writesEnabled(), fromInAppAgent: inAppAgent)

        switch method {
        case "tools/list":
            return .response(Self.result(id: id!, ["tools": catalog.listing()]))
        case "tools/call":
            return await callTool(id: id!, params: params, context: ctx)
        case "resources/list":
            let list = await catalog.resources?.list() ?? []
            return .response(Self.result(id: id!, ["resources": list]))
        case "resources/templates/list":
            return .response(Self.result(id: id!, ["resourceTemplates": catalog.resources?.templates ?? []]))
        case "resources/read":
            return await readResource(id: id!, params: params)
        case "prompts/list":
            return .response(Self.result(id: id!, ["prompts": [MCPObject]()]))
        default:
            return .response(Self.error(id: id!, code: JSONRPCCode.methodNotFound, message: "method not found: \(method)"))
        }
    }

    /// `tools/call`：错误按种类换成 JSON-RPC 错误码（参数错 = invalidParams，其余 = internalError）。
    private func callTool(id: Any, params: MCPObject, context ctx: MCPCallContext) async -> MCPDispatchOutcome {
        guard let name = params["name"] as? String else {
            return .response(Self.error(id: id, code: JSONRPCCode.invalidParams, message: "tools/call needs params.name"))
        }
        let args = (params["arguments"] as? MCPObject) ?? [:]
        do {
            let r = try await catalog.call(name: name, arguments: args, context: ctx)
            return .response(Self.result(id: id, r))
        } catch let e as MCPInvalidParams {
            return .response(Self.error(id: id, code: JSONRPCCode.invalidParams, message: e.message))
        } catch {
            return .response(Self.error(id: id, code: JSONRPCCode.internalError, message: "\(error)"))
        }
    }

    /// `resources/read`：找不到 = resourceNotFound，参数错 = invalidParams，其余 = internalError。
    private func readResource(id: Any, params: MCPObject) async -> MCPDispatchOutcome {
        guard let uri = params["uri"] as? String, !uri.isEmpty else {
            return .response(Self.error(id: id, code: JSONRPCCode.invalidParams, message: "resources/read needs params.uri"))
        }
        guard let provider = catalog.resources else {
            return .response(Self.error(id: id, code: JSONRPCCode.resourceNotFound, message: "resource not found: \(uri)"))
        }
        do {
            let c = try await provider.read(uri)
            return .response(Self.result(id: id, ["contents": [c.json()]]))
        } catch let e as MCPResourceNotFound {
            return .response(Self.error(id: id, code: JSONRPCCode.resourceNotFound, message: "resource not found: \(e.uri)"))
        } catch let e as MCPInvalidParams {
            return .response(Self.error(id: id, code: JSONRPCCode.invalidParams, message: e.message))
        } catch let e as MCPToolError {
            return .response(Self.error(id: id, code: JSONRPCCode.internalError, message: e.message))
        } catch {
            return .response(Self.error(id: id, code: JSONRPCCode.internalError, message: "\(error)"))
        }
    }

    private func initialize(id: Any, params: MCPObject) async -> MCPDispatchOutcome {
        let requested = params["protocolVersion"] as? String
        let version = MCPVersions.negotiate(requested)
        let client = (params["clientInfo"] as? MCPObject) ?? [:]
        let session = await sessions.create(protocolVersion: version,
                                            clientName: (client["name"] as? String) ?? "unknown",
                                            clientVersion: (client["version"] as? String) ?? "")
        var capabilities: MCPObject = ["tools": ["listChanged": false]]
        if catalog.resources != nil {
            capabilities["resources"] = ["subscribe": false, "listChanged": false]
        }
        let result: MCPObject = [
            "protocolVersion": version,
            "capabilities": capabilities,
            "serverInfo": ["name": info.name, "version": info.version],
            "instructions": info.instructions,
        ]
        return .initialized(session, response: Self.result(id: id, result))
    }

    // MARK: - 应答拼装

    public static func result(id: Any, _ result: MCPObject) -> MCPObject {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    public static func error(id: Any?, code: Int, message: String) -> MCPObject {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]]
    }

    public init(catalog: MCPCatalog, info: MCPServerInfo, sessions: MCPSessionStore, writesEnabled: @escaping () -> Bool) {
        self.catalog = catalog
        self.info = info
        self.sessions = sessions
        self.writesEnabled = writesEnabled
    }
}
