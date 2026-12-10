import Foundation
import Testing
@testable import UniCore

/// MCP 入参读取器与 id 解析（清理方案 T8 / MS F3、F4）：原来各工具直接读 `args.raw[...]`、行为各异，id 前缀解析 12 份。
@Suite struct MCPArgsTests {
    func reason(_ f: () throws -> Void) -> String? {
        do { try f(); return nil } catch let e as MCPInvalidParams { return e.message } catch let e as MCPToolError { return e.message } catch { return "\(error)" }
    }

    @Test func numbersAndStrings() throws {
        let a = MCPArgs(["f": "0.5", "g": 0.25, "b": true, "s": "x", "i": "12", "n": NSNull()])
        #expect(try a.double("f") == 0.5, "字符串小数照收（原来静默当 0）")
        #expect(try a.double("g") == 0.25 && (try a.double("n")) == nil && (try a.double("missing")) == nil)
        #expect(reason { _ = try a.double("b") } == "argument 'b' must be a number", "布尔不当 1")
        #expect(reason { _ = try a.double("s") } == "argument 's' must be a number")
        #expect(try a.int("i") == 12 && reason { _ = try a.int("b") } != nil)
    }

    @Test func arraysObjectsAndPaths() throws {
        let a = MCPArgs(["exercises": [["tags": ["a", "b"]], ["tags": ["c", 3]]], "e": [], "o": ["k": 1], "bad": [1]])
        let ex = try #require(try a.objects("exercises"))
        #expect(try ex[0].strings("tags") == ["a", "b"])
        #expect(reason { _ = try ex[1].strings("tags") } == "argument 'exercises[1].tags[1]' must be a string", "混进数字报错且带路径")
        #expect(reason { _ = try a.strings("e", nonEmpty: true) } == "argument 'e' must be a non-empty array")
        #expect(try a.strings("e") == [])
        #expect(try a.object("o")?.int("k") == 1)
        #expect(reason { _ = try a.object("o")?.string("k") } == "argument 'o.k' must be a string")
        #expect(reason { _ = try a.objects("bad") } == "argument 'bad[0]' must be an object")
    }

    @Test func rectAndEnum() throws {
        let a = MCPArgs(["r": [0.1, 0.2, 0.3, 0.4], "big": [0, 0, 2, 1], "zero": [0, 0, 0, 1], "short": [1, 2], "abs": [10, 20, 30, 40],
                         "c": "Box", "x": "zigzag"])
        #expect(try a.rect("r") == [0.1, 0.2, 0.3, 0.4])
        #expect(reason { _ = try a.rect("big") }?.contains("0–1") == true)
        #expect(reason { _ = try a.rect("zero") }?.contains("w, h > 0") == true)
        #expect(reason { _ = try a.rect("short") } == "argument 'short' must be [x, y, w, h]")
        #expect(try a.rect("abs", unit: false) == [10, 20, 30, 40])
        enum Style: String, CaseIterable { case fill, underline, box }
        #expect(try a.enumValue("c", Style.self) == .box, "不分大小写")
        #expect(reason { _ = try a.enumValue("x", Style.self) } == #"argument 'x' must be one of "fill", "underline", "box""#)
    }

    @Test func idLookup() throws {
        let ids = ["0f1e2d3c-aaaa-4000-8000-000000000001", "0f1e2d3c-bbbb-4000-8000-000000000002", "99887766-cccc-4000-8000-000000000003"]
        func r(_ raws: [String]) throws -> [String] { try MCPIDLookup.resolve(raws, in: ids, id: { $0 }, noun: "note") }
        #expect(try r([ids[0]]) == [ids[0]], "完整 id")
        #expect(try r(["99887766"]) == [ids[2]], "8 位前缀唯一")
        #expect(try r(["  99887766-CCCC "]) == [ids[2]], "首尾空白、大小写不影响")
        #expect(reason { _ = try r(["9988776"]) } == "no note with id '9988776'", "7 位不认")
        #expect(reason { _ = try r(["0f1e2d3c"]) }?.contains("more than one note starts with '0f1e2d3c'") == true)
        #expect(reason { _ = try r([ids[0], "nope1234", "zzzzzzzz"]) } == "no note with id 'nope1234', 'zzzzzzzz'", "整批报全")
    }
}
