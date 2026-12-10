import AppKit
import XCTest
@testable import UniReader
import UniCore

/// MCP 的 ```grapher 工具（`GRAPHER-BLOCK-PLAN.md §7`，2026-12-07）：写法说明里的工具名换成这边的、出图真画出了曲线、
/// 错的行按行号报、讲解步越界报参数错，两个工具都登记进了服务。
final class GraphToolTests: XCTestCase {
    private func call(_ tool: MCPTool, _ args: MCPObject) async throws -> MCPToolResult {
        try await tool.handler(.anonymous, MCPArgs(args))
    }

    func testReferenceUsesUniReaderToolNames() async throws {
        let ref = MCPTools.graphReference
        XCTAssertTrue(ref.contains("render_graph"), "指向这边的出图工具")
        XCTAssertFalse(ref.contains("render_text"), "Grapher NG 的工具名都换掉了")
        XCTAssertTrue(ref.contains("polar"), "带着图层写法全文")
        let r = try await call(MCPTools.getGraphReference(), [:])
        XCTAssertEqual(r.structured?["reference"] as? String, ref)
    }

    /// 心形线 r = a(1 − cos θ)：没有错，画出来的图里有红色曲线的像素（不只是一张空坐标纸）。
    func testRenderDrawsThePolarCurve() async throws {
        let text = """
        plane
        param a = 1.5 [0.5, 3]
        view: center=-1,0 width=8
        polar C: a*(1 - cos(theta)); color=red; width=2
        """
        let r = try await call(MCPTools.renderGraph(), ["text": text, "width": 400])
        XCTAssertEqual((r.structured?["errors"] as? [MCPObject])?.count, 0, r.text)
        XCTAssertEqual(r.structured?["layers"] as? Int, 1)
        XCTAssertEqual(r.structured?["width"] as? Int, 800, "倍率 2")
        XCTAssertEqual(r.structured?["height"] as? Int, Int((800 / 1.5).rounded()), "高 = 宽 / 默认 3:2")
        let png = try XCTUnwrap(r.image?.data)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: png))
        var red = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if c.redComponent > 0.7, c.greenComponent < 0.45, c.blueComponent < 0.45 { red += 1 }
            }
        }
        XCTAssertGreaterThan(red, 100, "曲线画出来了（红色像素 \(red)）")
    }

    func testBrokenLineIsReportedByNumber() async throws {
        let text = "plane\npolar: 1 - cos(theta\nexplicit: sin(x)"
        let r = try await call(MCPTools.renderGraph(), ["text": text])
        let errors = try XCTUnwrap(r.structured?["errors"] as? [MCPObject])
        XCTAssertEqual(errors.compactMap { $0["line"] as? Int }, [2], r.text)
        XCTAssertEqual(r.structured?["layers"] as? Int, 2, "公式错的那层照样读进来（画不出），下一行照常")
        XCTAssertTrue(r.text.contains("Line 2:"), r.text)
        XCTAssertNotNil(r.image, "有错也出图")
    }

    func testStepWithoutLessonIsAnArgumentError() async {
        do {
            _ = try await call(MCPTools.renderGraph(), ["text": "explicit: x^2", "step": 1])
            XCTFail("没有 step 行却要第 1 步，应当报错")
        } catch {
            XCTAssertTrue(error is MCPInvalidParams, "\(error)")
        }
    }

    func testToolsAreRegistered() {
        let server = MCPServer(sessions: MCPSessionStore(defaultsKey: nil))
        MCPTools.registerBoardsAndSearch(into: server)
        let names = Set(server.catalog.tools.map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["get_graph_reference", "render_graph"]), "\(names.sorted())")
    }
}
