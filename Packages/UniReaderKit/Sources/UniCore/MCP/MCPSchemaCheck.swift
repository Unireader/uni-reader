import Foundation

/// 结构化结果逐键对 `outputSchema` 校验（清理方案 P0-11）。我们的 schema 每层都是 `additionalProperties: false`，
/// Kimi 这类严格校验的客户端发现结果里多一个没声明的键、或者枚举外的值，就判整次调用失败（Claude Code 不校验，所以一直不暴露）。
/// 只认 `MCPSchema` 用到的那部分 JSON Schema：object / array / string / integer / number / boolean / null / anyOf / enum / required。
/// 自测（每种标签的 `get_state` / `get_current_view`）与模块测试（`workspace_stats`）共用。
public enum MCPSchemaCheck {
    /// `value` 不符合 `schema` 的地方，一条一句（空 = 符合）。`path` 用 `$.a.b[0]` 的写法。
    public static func errors(_ value: Any, against schema: MCPObject, path: String = "$") -> [String] {
        if let any = schema["anyOf"] as? [MCPObject] {
            return any.contains { errors(value, against: $0, path: path).isEmpty } ? [] : ["\(path): 不符合 anyOf"]
        }
        switch schema["type"] as? String {
        case "object":
            guard let o = value as? MCPObject else { return ["\(path): 应是 object，得到 \(type(of: value))"] }
            let props = schema["properties"] as? [String: MCPObject] ?? [:]
            var errs: [String] = []
            for k in o.keys.sorted() {
                guard let ps = props[k] else { errs.append("\(path).\(k): schema 没声明"); continue }
                errs += errors(o[k]!, against: ps, path: "\(path).\(k)")
            }
            for r in schema["required"] as? [String] ?? [] where o[r] == nil { errs.append("\(path).\(r): 缺 required") }
            return errs
        case "array":
            guard let a = value as? [Any] else { return ["\(path): 应是 array，得到 \(type(of: value))"] }
            let item = schema["items"] as? MCPObject ?? [:]
            return a.enumerated().flatMap { errors($1, against: item, path: "\(path)[\($0)]") }
        case "string":
            guard let s = value as? String else { return ["\(path): 应是 string，得到 \(type(of: value))"] }
            if let e = schema["enum"] as? [String], !e.contains(s) { return ["\(path): “\(s)” 不在 enum 里"] }
            return []
        case "integer":
            return isInteger(value) ? [] : ["\(path): 应是 integer，得到 \(type(of: value))"]
        case "number":
            return isNumber(value) ? [] : ["\(path): 应是 number，得到 \(type(of: value))"]
        case "boolean":
            return isBool(value) ? [] : ["\(path): 应是 boolean，得到 \(type(of: value))"]
        case "null":
            return value is NSNull ? [] : ["\(path): 应是 null，得到 \(type(of: value))"]
        default:
            return ["\(path): schema 缺 type"]
        }
    }

    /// schema 本身写得对不对：每个对象都 `additionalProperties: false`、每个属性都带 `type` 或 `anyOf`（写漏了 Kimi 也会拒）。
    public static func malformed(_ schema: MCPObject, path: String = "$") -> [String] {
        var errs: [String] = []
        if schema["type"] == nil && schema["anyOf"] == nil { errs.append("\(path): 缺 type") }
        if schema["type"] as? String == "object" {
            if schema["additionalProperties"] as? Bool != false { errs.append("\(path): 没写 additionalProperties:false") }
            let props = schema["properties"] as? [String: MCPObject] ?? [:]
            for k in props.keys.sorted() { errs += malformed(props[k]!, path: "\(path).\(k)") }
        }
        if let item = schema["items"] as? MCPObject { errs += malformed(item, path: "\(path)[]") }
        for (i, alt) in (schema["anyOf"] as? [MCPObject] ?? []).enumerated() { errs += malformed(alt, path: "\(path)|\(i)") }
        return errs
    }

    // Foundation 把 JSON 数字和布尔都装成 NSNumber：按它底下的类型分，别让 true 冒充 1、1.5 冒充整数。
    private static func isBool(_ v: Any) -> Bool {
        if v is Bool, let n = v as? NSNumber { return CFGetTypeID(n) == CFBooleanGetTypeID() }
        return false
    }
    private static func isNumber(_ v: Any) -> Bool {
        guard !isBool(v) else { return false }
        return v is Int || v is Double || v is Float || v is CGFloat || v is Int64 || v is Int32
    }
    private static func isInteger(_ v: Any) -> Bool {
        guard isNumber(v) else { return false }
        if let d = v as? Double, !(v is Int) { return d.rounded() == d && d.isFinite }
        return true
    }
}
