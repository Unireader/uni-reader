import AppKit
import Foundation
import GrapherKit
import GrapherRender
import UniCore

/// ```grapher 函数图形块的工具（`GRAPHER-BLOCK-PLAN.md §7`，2026-12-07）：写法说明 + 出图查错。只读，不碰工作区。
/// 原先要另接 Grapher NG 自己的 MCP（`get_text_reference` / `render_text`）才能查；App 本来就链接了 GrapherKit /
/// GrapherRender，这里直接用，出图走笔记静态图同一条路（`GraphSnapshot.image(text:…)`，同 `GrapherImageCache`）。
extension MCPTools {

    /// 写法全文 = Grapher NG 的 `GrapherText.reference`，前面加一段 UniReader 里的说明。
    /// 原文是给 Grapher NG 自己的 MCP 写的：出图工具名换成这边的 `render_graph`；`get_reference`（公式写法全文）这边没有，开头说明。
    static var graphReference: String {
        let body = GrapherText.reference.replacingOccurrences(of: "render_text", with: "render_graph")
        return """
        In UniReader: check a block with render_graph (it draws the same still picture the note shows and lists errors by line), \
        then write it into a Markdown note with edit_markdown. Where the text below mentions get_reference, that is Grapher NG's own \
        formula reference, which UniReader does not have: the list in parentheses covers the usual names, and render_graph reports \
        a wrong formula on its line. A block in a note draws every layer that is not hidden; lesson steps only page in Grapher NG.

        """ + body
    }

    static func getGraphReference() -> MCPTool {
        MCPTool(
            name: "get_graph_reference",
            title: "grapher block reference",
            description: "The full syntax of ```grapher blocks (function graphs in Markdown notes that the reader can rotate and tune with sliders) with examples. Read it before writing or changing a grapher block.",
            inputSchema: MCPSchema.object([:]),
            outputSchema: MCPSchema.object(["reference": MCPSchema.string("Plain text")]),
            tier: .read
        ) { _, _ in
            let text = graphReference
            return MCPToolResult(text: text, structured: ["reference": text])
        }
    }

    static func renderGraph() -> MCPTool {
        MCPTool(
            name: "render_graph",
            title: "Render a grapher block",
            description: "Check the text of a ```grapher block (without the fence lines) and draw it as the note shows it when the cursor is elsewhere: lists errors by line (a line with an error is not drawn, the rest still is) and returns an image. Does not touch any note.",
            inputSchema: MCPSchema.object([
                "text": MCPSchema.string("The block's text, without the ```grapher and ``` lines."),
                "width": MCPSchema.integer("Block width in points (default 560; the note shows it between 200 and 640, height = width / aspect)", min: 200, max: 640),
                "dark": MCPSchema.boolean("Dark appearance", default: false),
                "step": MCPSchema.integer("Only for a lesson (step lines): draw that step, counted from 1, with its text card. A note does not page through steps.", min: 1),
            ], required: ["text"]),
            outputSchema: MCPSchema.object([
                "errors": MCPSchema.array(of: MCPSchema.object(["line": MCPSchema.integer("1-based line in the text"), "message": MCPSchema.string("what is wrong")])),
                "layers": MCPSchema.integer("layer lines that were read, including ones whose formula has an error"),
                "steps": MCPSchema.integer("lesson steps (0 when there are no step lines)"),
                "width": MCPSchema.integer("pixels"), "height": MCPSchema.integer("pixels"),
            ]),
            tier: .read
        ) { _, args in
            let text = try args.requiredString("text")
            guard text.utf8.count <= 60_000 else { throw MCPInvalidParams("text is too long") }
            let width = min(max(try args.int("width") ?? 560, 200), 640)
            let dark = try args.bool("dark", default: false)
            let step = try args.int("step")
            let out = try renderGraphText(text, width: width, dark: dark, step: step)
            guard let data = PageRenderer.encode(out.image, format: .png) else { throw MCPToolError("cannot encode the picture") }
            let errors: [MCPObject] = out.errors.map { ["line": $0.line, "message": $0.message] }
            var lines = ["\(out.layers) layer(s), \(out.image.width)×\(out.image.height) png"]
            lines += out.errors.isEmpty ? ["No errors."] : out.errors.map { "Line \($0.line): \($0.message) (that line is not drawn)" }
            if out.layers == 0 { lines.append("Nothing to draw: the block has no layer lines.") }
            return MCPToolResult(text: lines.joined(separator: "\n"),
                                 structured: ["errors": errors, "layers": out.layers, "steps": out.steps,
                                              "width": out.image.width, "height": out.image.height],
                                 image: (data, "image/png"))
        }
    }

    struct GraphRender {
        let image: CGImage
        let errors: [GrapherText.Diagnostic]
        let layers: Int
        let steps: Int
    }

    /// 出图：倍率 2，与笔记静态图同参数（`GrapherImageCache.picture`）；`step` 从 1 起，画讲解那一步（同 Grapher NG 的 `render_text`）。
    static func renderGraphText(_ text: String, width: Int, dark: Bool, step: Int?) throws -> GraphRender {
        let scale = 2
        let theme: Theme = dark ? .dark : .light
        var parsed = GrapherText.parse(text)
        parsed.document.theme = theme
        let stepCount = parsed.document.lessonSteps.count
        let image: CGImage?
        if let step {
            guard stepCount > 0 else { throw MCPInvalidParams("the text has no step lines") }
            guard (1...stepCount).contains(step) else { throw MCPInvalidParams("step must be between 1 and \(stepCount)") }
            let pixelWidth = width * scale
            let pixelHeight = max(Int((Double(pixelWidth) / parsed.aspect * 1.35).rounded()), 1)   // 下面留出讲解卡片
            image = GraphSnapshot.lessonImage(of: parsed.document, step: step - 1, pixelWidth: pixelWidth,
                                              pixelHeight: pixelHeight, pointScale: Double(scale), quality: .full)
        } else {
            image = GraphSnapshot.image(text: text, pixelWidth: width * scale, theme: theme,
                                        pointScale: Double(scale), quality: .full).image
        }
        guard let image else { throw MCPToolError("cannot render the block") }
        return GraphRender(image: image, errors: parsed.errors, layers: parsed.document.layers.count, steps: stepCount)
    }
}
