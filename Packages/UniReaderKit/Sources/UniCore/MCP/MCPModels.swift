import Foundation

// MCP 边界上的基础类型（方案 `MCP-PLAN.md §6`）。**只依赖 Foundation**：协议层（本目录）不碰界面与 PDF，
// 碰 App 活状态的只有 App 里的 `MCPFacade`。

/// MCP 边界上的 JSON 一律用 Foundation 的 `[String: Any]`（`JSONSerialization`），
/// 不为每个工具的入参/出参各写一套 Codable：协议里 `inputSchema` / `structuredContent` 本来就是自由形态。
public typealias MCPObject = [String: Any]

public enum MCPJSON {
    /// 编码；键排序让应答稳定（测试比对、日志可读）。编不出来（含 NaN 这类）回退到空对象而不是崩。
    public static func data(_ obj: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    public static func string(_ obj: Any, pretty: Bool = false) -> String {
        var opts: JSONSerialization.WritingOptions = [.sortedKeys]
        if pretty { opts.insert(.prettyPrinted) }
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: opts) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }

    public static func parse(_ data: Data) -> Any? {
        try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    /// ISO-8601（带小数秒，UTC）——与库里时间列同一写法，Agent 看到的时间戳和 SQLite 里的一致。
    public static func iso(_ d: Date) -> String {
        Self.isoFormatter.string(from: d)
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

/// 工具执行失败：一句模型读得懂的英文，落到 `tools/call` 的 `isError: true`（方案 §4.4 第二层）。
public struct MCPToolError: Error, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// 参数不合法（缺必填、类型不对、范围越界）：落到 JSON-RPC `-32602`（方案 §4.4 第一层）。
public struct MCPInvalidParams: Error, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// 页码换算的**唯一位置**：对 Agent 一律 1 起（决策 D2），App 内部一律 0 起。
public enum PageNo {
    /// 一次调用最多读的页数（方案 §7.7）。超了直接拒绝让 Agent 分次，而不是悄悄截断。
    public static let maxPagesPerCall = 40

    /// 内部下标 → 对外页码。
    public static func external(_ index: Int) -> Int { index + 1 }

    /// 对外页码 → 内部下标；越界给一句带总页数的话（模型据此自己纠正）。
    public static func index(_ page: Int, pageCount: Int) throws -> Int {
        guard page >= 1, page <= pageCount else {
            throw MCPToolError("page \(page) is out of range (document has \(pageCount) pages; pages are 1-based)")
        }
        return page - 1
    }

    /// 解析页范围写法 `"12"` / `"3-7"` / `"1-3,9,20-22"` → **去重、升序**的内部下标。
    /// 空白随意；`"7-3"` 这种倒着写按 3-7 处理（不猜用户是不是想倒序读，读出来的顺序永远升序）。
    /// `limit` = 最多几页（读文本用默认的 40；纯筛选（搜索/批注列表）传 `Int.max`）。
    public static func parse(_ spec: String, pageCount: Int, limit: Int = maxPagesPerCall) throws -> [Int] {
        let maxPagesPerCall = limit
        var out = Set<Int>()
        for rawPart in spec.split(separator: ",") {
            let part = rawPart.trimmingCharacters(in: .whitespaces)
            if part.isEmpty { continue }
            let ends = part.split(separator: "-", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            switch ends.count {
            case 1:
                guard let p = Int(ends[0]) else { throw MCPInvalidParams("invalid page spec '\(part)'") }
                out.insert(try index(p, pageCount: pageCount))
            case 2:
                guard let a = Int(ends[0]), let b = Int(ends[1]) else {
                    throw MCPInvalidParams("invalid page range '\(part)' (use e.g. \"3-7\" or \"1-3,9\")")
                }
                let lo = try index(min(a, b), pageCount: pageCount)
                let hi = try index(max(a, b), pageCount: pageCount)
                if hi - lo + 1 > maxPagesPerCall {
                    throw MCPToolError("page range '\(part)' spans \(hi - lo + 1) pages; at most \(maxPagesPerCall) pages per call")
                }
                for i in lo...hi { out.insert(i) }
            default:
                throw MCPInvalidParams("invalid page range '\(part)'")
            }
            if out.count > maxPagesPerCall {
                throw MCPToolError("too many pages requested (\(out.count)); at most \(maxPagesPerCall) pages per call")
            }
        }
        if out.isEmpty { throw MCPInvalidParams("pages must name at least one page") }
        return out.sorted()
    }
}

/// 工具入参的读取器：类型不对就是 `MCPInvalidParams`（-32602），而不是悄悄当作没传。
public struct MCPArgs {
    public let raw: MCPObject
    /// 这份参数在整个入参里的位置（嵌套对象 / 数组元素用，如 `exercises[2].`），报错时接在键名前面。顶层为空。
    public let path: String
    public init(_ raw: MCPObject, path: String = "") { self.raw = raw; self.path = path }

    /// 报错里的参数名：带路径。
    public func name(_ key: String) -> String { path + key }

    private func value(_ key: String) -> Any? {
        guard let v = raw[key], !(v is NSNull) else { return nil }
        return v
    }
    private static func isBool(_ v: Any) -> Bool { (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false }

    public func string(_ key: String) throws -> String? {
        guard let v = value(key) else { return nil }
        guard let s = v as? String else { throw MCPInvalidParams("argument '\(name(key))' must be a string") }
        return s
    }

    public func requiredString(_ key: String) throws -> String {
        guard let s = try string(key), !s.isEmpty else { throw MCPInvalidParams("argument '\(name(key))' is required") }
        return s
    }

    public func int(_ key: String) throws -> Int? {
        guard let v = value(key) else { return nil }
        // JSON 的 true/false 解出来也是 NSNumber，按类型 id 挡掉，别把 `true` 当成 1 页。
        if let n = v as? NSNumber, !Self.isBool(n) {
            let d = n.doubleValue
            guard d == d.rounded(), abs(d) < 1e12 else { throw MCPInvalidParams("argument '\(name(key))' must be an integer") }
            return n.intValue
        }
        if let s = v as? String, let i = Int(s) { return i }   // 有些客户端把数字当字符串发
        throw MCPInvalidParams("argument '\(name(key))' must be an integer")
    }

    /// 小数（`frac` 这类）：数字或数字字符串（`"0.5"`）都收；布尔、非数字报错（原来 `as? NSNumber` 把 `"0.5"` 静默当 0、`true` 当 1，P0-24）。
    public func double(_ key: String) throws -> Double? {
        guard let v = value(key) else { return nil }
        if let n = v as? NSNumber, !Self.isBool(n), n.doubleValue.isFinite { return n.doubleValue }
        if let s = v as? String, let d = Double(s.trimmingCharacters(in: .whitespaces)), d.isFinite { return d }
        throw MCPInvalidParams("argument '\(name(key))' must be a number")
    }

    public func bool(_ key: String, default def: Bool) throws -> Bool {
        guard let v = value(key) else { return def }
        if let n = v as? NSNumber, Self.isBool(n) { return n.boolValue }
        if let s = v as? String {
            if s == "true" { return true }
            if s == "false" { return false }
        }
        throw MCPInvalidParams("argument '\(name(key))' must be a boolean")
    }

    /// 页范围：整数或字符串都收（`12` / `"3-7"`）。
    public func pages(_ key: String) throws -> String? {
        guard let v = value(key) else { return nil }
        if let n = v as? NSNumber, !Self.isBool(n) { return String(n.intValue) }
        if let s = v as? String { return s }
        throw MCPInvalidParams("argument '\(name(key))' must be a page number or a range like \"3-7\"")
    }

    /// 时间点：`YYYY-MM-DD`（本地那天的零点）或带时间的 ISO 8601（`2026-12-01T08:00:00Z`、带时区偏移的都认）。
    public func date(_ key: String, calendar: Calendar = .current) throws -> Date? {
        guard let s = try string(key)?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        let parts = s.split(separator: "-")
        if s.count == 10, parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
           let day = calendar.date(from: DateComponents(year: y, month: m, day: d)),
           calendar.component(.day, from: day) == d {
            return day
        }
        let f = ISO8601DateFormatter()
        if let t = f.date(from: s) { return t }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let t = f.date(from: s) { return t }
        throw MCPInvalidParams("argument '\(name(key))' must be a date like 2026-12-01 or a time like 2026-12-01T08:00:00Z")
    }

    /// 字符串数组：混进别的类型报错（带下标，如 `exercises[2].tags[1]`），不再静默丢掉。`nonEmpty` = 空数组也报错。
    public func strings(_ key: String, nonEmpty: Bool = false) throws -> [String]? {
        guard let v = value(key) else { return nil }
        guard let list = v as? [Any] else { throw MCPInvalidParams("argument '\(name(key))' must be an array of strings") }
        if nonEmpty, list.isEmpty { throw MCPInvalidParams("argument '\(name(key))' must be a non-empty array") }
        return try list.enumerated().map { i, x in
            guard let s = x as? String else { throw MCPInvalidParams("argument '\(name(key))[\(i)]' must be a string") }
            return s
        }
    }

    /// 一个对象参数（读它里面的键用返回的 `MCPArgs`，报错带路径）。
    public func object(_ key: String) throws -> MCPArgs? {
        guard let v = value(key) else { return nil }
        guard let o = v as? MCPObject else { throw MCPInvalidParams("argument '\(name(key))' must be an object") }
        return MCPArgs(o, path: name(key) + ".")
    }

    /// 对象数组（每一项的报错带下标）。`nonEmpty` = 空数组也报错。
    public func objects(_ key: String, nonEmpty: Bool = false) throws -> [MCPArgs]? {
        guard let v = value(key) else { return nil }
        guard let list = v as? [Any] else { throw MCPInvalidParams("argument '\(name(key))' must be an array of objects") }
        if nonEmpty, list.isEmpty { throw MCPInvalidParams("argument '\(name(key))' must be a non-empty array") }
        return try list.enumerated().map { i, x in
            guard let o = x as? MCPObject else { throw MCPInvalidParams("argument '\(name(key))[\(i)]' must be an object") }
            return MCPArgs(o, path: "\(name(key))[\(i)].")
        }
    }

    /// 页内归一化矩形 `[x, y, w, h]`（左上原点）：四个数，`unit` 时都在 0…1、宽高 > 0。
    public func rect(_ key: String, unit: Bool = true) throws -> [Double]? {
        guard let v = value(key) else { return nil }
        guard let list = v as? [Any], list.count == 4 else {
            throw MCPInvalidParams("argument '\(name(key))' must be [x, y, w, h]")
        }
        let r = try list.enumerated().map { i, x -> Double in
            guard let n = x as? NSNumber, !Self.isBool(n), n.doubleValue.isFinite else {
                throw MCPInvalidParams("argument '\(name(key))[\(i)]' must be a number")
            }
            return n.doubleValue
        }
        if unit, !(r.allSatisfy { $0 >= 0 && $0 <= 1 } && r[2] > 0 && r[3] > 0) {
            throw MCPInvalidParams("argument '\(name(key))' must be [x, y, w, h] with values 0–1 (top-left origin) and w, h > 0")
        }
        return r
    }

    /// 取值限定在几个字符串里的参数（不分大小写）；不认识的报错并列出能用的值。
    public func enumValue<E: RawRepresentable & CaseIterable>(_ key: String, _ type: E.Type) throws -> E? where E.RawValue == String {
        guard let s = try string(key) else { return nil }
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        if let e = E.allCases.first(where: { $0.rawValue.lowercased() == t }) { return e }
        let names = E.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ", ")
        throw MCPInvalidParams("argument '\(name(key))' must be one of \(names)")
    }
}

/// 「完整 id 或至少 8 位前缀、唯一才算」（Agent 常抄 id 的前 8 位）：全工具共用一份规则（清理方案 T8 / MS B3，原来 12 份各有出入）。
/// 先 trim、不分大小写；完整 id 优先；前缀至少 `minPrefix` 位且只命中一条才算；整批里找不到 / 不唯一的**一起**报出来。
public enum MCPIDLookup {
    public static let minPrefix = 8

    public static func resolve<T>(_ raws: [String], in items: [T], id: (T) -> String, noun: String) throws -> [T] {
        var out: [T] = [], missing: [String] = [], ambiguous: [String] = []
        for raw in raws {
            switch match(raw, in: items, id: id) {
            case .one(let t): out.append(t)
            case .none: missing.append(raw)
            case .many: ambiguous.append(raw)
            }
        }
        var why: [String] = []
        if !missing.isEmpty { why.append("no \(noun) with id " + missing.map { "'\($0)'" }.joined(separator: ", ")) }
        if !ambiguous.isEmpty {
            why.append("more than one \(noun) starts with " + ambiguous.map { "'\($0)'" }.joined(separator: ", ") + "; give the full id")
        }
        guard why.isEmpty else { throw MCPToolError(why.joined(separator: "; ")) }
        return out
    }

    public static func resolve<T>(_ raw: String, in items: [T], id: (T) -> String, noun: String) throws -> T {
        try resolve([raw], in: items, id: id, noun: noun)[0]
    }

    /// 一条 id 的匹配结果：唯一命中 / 没有 / 前缀命中好几条。
    public enum Match<T> {
        case one(T), none, many
        public var value: T? { if case .one(let t) = self { return t }; return nil }
        public var isNone: Bool { if case .none = self { return true }; return false }
    }

    /// 一条 id 在 `items` 里按上面的规则找（几个工作区挨个找、逐条收集问题的调用方用它，报错文字各自写）。
    public static func match<T>(_ raw: String, in items: [T], id: (T) -> String) -> Match<T> {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return .none }
        if let exact = items.first(where: { id($0).lowercased() == key }) { return .one(exact) }
        guard key.count >= minPrefix else { return .none }
        let hits = items.filter { id($0).lowercased().hasPrefix(key) }
        return hits.count == 1 ? .one(hits[0]) : (hits.isEmpty ? .none : .many)
    }
}

/// `inputSchema` / `outputSchema` 的拼装小工具（JSON Schema 子集，够协议用）。
public enum MCPSchema {
    public static func object(_ properties: [String: MCPObject], required: [String] = [], description: String? = nil) -> MCPObject {
        var o: MCPObject = ["type": "object", "properties": properties, "additionalProperties": false]
        if !required.isEmpty { o["required"] = required }
        if let description { o["description"] = description }
        return o
    }
    public static func string(_ description: String) -> MCPObject { ["type": "string", "description": description] }
    public static func integer(_ description: String, min: Int? = nil, max: Int? = nil) -> MCPObject {
        var o: MCPObject = ["type": "integer", "description": description]
        if let min { o["minimum"] = min }
        if let max { o["maximum"] = max }
        return o
    }
    public static func number(_ description: String) -> MCPObject { ["type": "number", "description": description] }
    public static func boolean(_ description: String, default def: Bool? = nil) -> MCPObject {
        var o: MCPObject = ["type": "boolean", "description": description]
        if let def { o["default"] = def }
        return o
    }
    public static func array(of item: MCPObject, _ description: String? = nil) -> MCPObject {
        var o: MCPObject = ["type": "array", "items": item]
        if let description { o["description"] = description }
        return o
    }
    /// 给一个字段类型加上「或 null」（JSON Schema `anyOf` 写法）。用于描述里写了 "or null" / "null for …"
    /// 但底层就是普通 `string`/`integer` 类型的字段——不加这个，DTO 侧一旦真赋值 `NSNull()`，输出就会被
    /// 客户端按 `type` 校验拒收（`data/x must be string`），哪怕文档已经说明可以是 null。
    public static func nullable(_ schema: MCPObject) -> MCPObject {
        var inner = schema
        let description = inner.removeValue(forKey: "description")
        var o: MCPObject = ["anyOf": [inner, ["type": "null"]]]
        if let description { o["description"] = description }
        return o
    }
    public static func enumeration(_ values: [String], _ description: String, default def: String? = nil) -> MCPObject {
        var o: MCPObject = ["type": "string", "enum": values, "description": description]
        if let def { o["default"] = def }
        return o
    }
    /// 页范围参数（整数或字符串两种写法）：读页一类，一次最多 `PageNo.maxPagesPerCall` 页。
    public static var pageSpec: MCPObject { pageSpec(limited: true) }

    /// 页范围参数。`limited: false` = 筛选类（不限页数，`run_ocr` / `search_text` / `list_annotations`）；`example` 换说明里的例子，
    /// `whenOmitted` 写没给时是什么（清理方案 T8 / MS B5：原来筛选类各自手写三份 `anyOf`）。
    public static func pageSpec(limited: Bool, example: String = "\"3-7\"", whenOmitted: String? = nil) -> MCPObject {
        var d = "Page or page range, 1-based: 12, \(example), or \"1-3,9,20-22\"."
        if limited { d += " At most \(PageNo.maxPagesPerCall) pages per call." }
        if let whenOmitted { d += " " + whenOmitted }
        return ["anyOf": [["type": "integer"], ["type": "string"]], "description": d]
    }
}
