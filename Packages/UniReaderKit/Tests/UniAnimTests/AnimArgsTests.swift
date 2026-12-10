import Testing
@testable import UniAnim

/// 套件参数的列表解析（清理方案 T16 / AM B.2：原来 5 份）。报错文字进了跨端向量，这里把每种写法钉住。
@Suite struct AnimArgsTests {
    private func args(_ s: String) throws -> AnimKits.Args { try AnimKits.parseArgs("x " + s).1 }

    private func message(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch let e as AnimParseError { return e.message } catch { return "\(error)" }
    }

    @Test func items() {
        #expect(AnimKits.Args.items("[7, 0, 1]") == ["7", "0", "1"])
        #expect(AnimKits.Args.items("7,,0 , 1,") == ["7", "0", "1"], "空项跳过、去空白")
        #expect(AnimKits.Args.items("[]").isEmpty)
    }

    @Test func intList() throws {
        var a = try args("insert=[50, 30, 40] bad=1,x big=1000")
        #expect(try a.intList("insert", range: -999...999, like: "50,30,40") == [50, 30, 40])
        #expect(try a.intList("missing", like: "1") == nil, "没给这个键 = nil")
        #expect(message { _ = try a.intList("bad", like: "7,0,1") } == "bad= takes whole numbers like 7,0,1")
        #expect(message { _ = try a.intList("big", range: -999...999, like: "10,20,30") }
                == "big= takes whole numbers in -999…999, like 10,20,30")
    }

    @Test func intSet() throws {
        var a = try args("mark=2,5,2 bad=[2, y]")
        #expect(try a.ints("mark") == [2, 5])
        #expect(try a.ints("none").isEmpty)
        #expect(message { _ = try a.ints("bad") } == "bad= takes numbers like 2 or 2,5")
    }
}
