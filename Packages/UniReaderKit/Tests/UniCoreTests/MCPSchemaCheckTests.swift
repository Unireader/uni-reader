import Foundation
import Testing
@testable import UniCore

/// 结构化结果对 `outputSchema` 的校验器本身（清理方案 P0-11）：多一个没声明的键、枚举外的值、类型不对、null 不许为 null，都要抓得出来。
@Suite struct MCPSchemaCheckTests {
    private let schema = MCPSchema.object([
        "kind": MCPSchema.enumeration(["pdf", "board"], "kind"),
        "id": MCPSchema.nullable(MCPSchema.string("id")),
        "page": MCPSchema.integer("page"),
        "zoom": MCPSchema.number("zoom"),
        "on": MCPSchema.boolean("on"),
        "tags": MCPSchema.array(of: MCPSchema.string("tag")),
        "inner": MCPSchema.object(["x": MCPSchema.integer("x")]),
    ], required: ["kind"])

    private func errs(_ v: MCPObject) -> [String] { MCPSchemaCheck.errors(v, against: schema) }

    @Test func aConformingResultPasses() {
        let ok: MCPObject = ["kind": "pdf", "id": NSNull(), "page": 3, "zoom": 1.25, "on": true, "tags": ["a"], "inner": ["x": 1]]
        #expect(errs(ok).isEmpty)
        #expect(errs(["kind": "board", "id": "B1", "zoom": 2]).isEmpty, "number 收整数也行")
    }

    @Test func undeclaredKeysAndEnumValuesAreCaught() {
        #expect(errs(["kind": "web"]) == ["$.kind: “web” 不在 enum 里"])
        #expect(errs(["kind": "pdf", "web_id": "W1"]) == ["$.web_id: schema 没声明"])
        #expect(errs(["kind": "pdf", "inner": ["x": 1, "y": 2]]) == ["$.inner.y: schema 没声明"], "嵌套里多一个键")
        #expect(errs([:]) == ["$.kind: 缺 required"])
    }

    @Test func wrongTypesAreCaught() {
        #expect(!errs(["kind": "pdf", "page": true]).isEmpty, "true 不冒充整数")
        #expect(!errs(["kind": "pdf", "page": 1.5]).isEmpty, "1.5 不是整数")
        #expect(!errs(["kind": "pdf", "on": 1]).isEmpty, "1 不冒充布尔")
        #expect(!errs(["kind": "pdf", "id": 5]).isEmpty, "nullable string 收不了数字")
        #expect(!errs(["kind": "pdf", "tags": [1]]).isEmpty)
        #expect(!errs(["kind": "pdf", "page": NSNull()]).isEmpty, "没写 nullable 的不许 null")
    }

    @Test func malformedSchemasAreReported() {
        #expect(MCPSchemaCheck.malformed(schema).isEmpty)
        let bad: MCPObject = ["type": "object", "properties": ["a": ["description": "没写 type"]]]
        #expect(MCPSchemaCheck.malformed(bad) == ["$: 没写 additionalProperties:false", "$.a: 缺 type"])
    }
}
