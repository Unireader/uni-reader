import Foundation
import Testing
@testable import UniCore

/// 列表工具的 `fields`（只回点名的字段）与日期参数（2026-12-12 Agent 反映结果太大、要按日期筛作答）。
@Suite struct MCPFieldsTests {
    @Test func pickKeepsNamedFieldsAndTheId() throws {
        let items: [MCPObject] = [["id": "a", "number": "1", "stem": "很长的题干", "answer": "B"], ["id": "b", "number": "2", "stem": "x"]]
        let known = ["id", "number", "stem", "answer"]
        let f = try MCPFields.read(MCPArgs(["fields": ["number", "answer"]]), known: known)
        let out = MCPFields.pick(items, f, always: ["id"])
        #expect(out[0].keys.sorted() == ["answer", "id", "number"] && out[1].keys.sorted() == ["id", "number"], "只留点名的 + id；没有的键不硬造")
        #expect(MCPFields.pick(items, nil, always: ["id"]).count == 2 && MCPFields.pick(items, nil, always: ["id"])[0].count == 4, "没给 fields 原样")
        #expect(throws: MCPInvalidParams.self) { try MCPFields.read(MCPArgs(["fields": ["numbr"]]), known: known) }
        do { _ = try MCPFields.read(MCPArgs(["fields": ["numbr"]]), known: known) } catch let e as MCPInvalidParams {
            #expect(e.message.contains("numbr") && e.message.contains("number"), "报错说哪个不对、能点哪些：\(e.message)")
        }
        let schema = MCPFields.schema(known, always: ["id"])
        #expect(MCPSchemaCheck.malformed(MCPSchema.object(["fields": schema])).isEmpty)
    }

    @Test func dates() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let d = try MCPArgs(["since": "2026-12-01"]).date("since", calendar: cal)
        #expect(d == Date(timeIntervalSince1970: 1_796_054_400), "YYYY-MM-DD = 本地那天零点（东八区 = 前一天 16:00Z）")
        #expect(try MCPArgs(["t": "2026-12-01T08:00:00Z"]).date("t") == Date(timeIntervalSince1970: 1_796_112_000))
        #expect(try MCPArgs(["t": "2026-12-01T08:00:00.500Z"]).date("t") == Date(timeIntervalSince1970: 1_796_112_000.5))
        #expect(try MCPArgs([:]).date("t") == nil)
        #expect(throws: MCPInvalidParams.self) { try MCPArgs(["t": "2026-02-31"]).date("t") }
        #expect(throws: MCPInvalidParams.self) { try MCPArgs(["t": "昨天"]).date("t") }
    }
}
