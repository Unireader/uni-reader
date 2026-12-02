// 公式**普查**：扫一个目录下所有 `.md` 里的公式，逐条走 App 显示时同一条路（`LatexCheck.formulas` 认公式 →
// `LatexCompat.rewrite` → `SwiftMathBridge`）试排，列出排不出来的（App 里会原样显示源码）和 SwiftMath 报的原因。
// 用户 2026-12-02：「去我的 unireader301 找到 md 笔记里面的所有公式看下还有哪些是不支持的」。运行（先按 AGENTS.md 编一次 Debug）：
//   P=build/dev/Build/Products/Debug; D=/tmp/latex-survey; mkdir -p $D && cp spike/latex-survey.swift $D/main.swift \
//     && { [ -d $D/SwiftMath_SwiftMath.bundle ] || cp -R $P/SwiftMath_SwiftMath.bundle $D/; } \
//     && swiftc -I $P $D/main.swift Sources/Markdown/LatexCheck.swift Sources/Markdown/LatexCompat.swift Sources/App/MarkdownLink.swift \
//        $P/MarkdownEngine.o $P/MarkdownEngineLatex.o $P/SwiftMath.o -o $D/run && $D/run <目录>
// 例：工作区的笔记在 `~/Library/Application Support/UniReader/Servers/<服务器>/<工作区>.unrd/Notes`。
// 只读不写。块公式（`$$…$$`）App 里会在前面加 `\displaystyle`，这里也加（`NoteLatexRenderer` 同款）。
// SwiftMath 的字体包按 `Bundle.module` 找，要和可执行文件放在同一目录——所以上面要把 bundle 复制过去。
import AppKit
import MarkdownEngine
import MarkdownEngineLatex
import SwiftMath

/// `LatexCheck` 依赖的渲染器的替身（同 `spike/latex-check-test.swift`）：App 里的那个依赖整套编辑器视图。
final class NoteLatexRenderer {
    static let shared = NoteLatexRenderer()
    private let bridge = SwiftMathBridge()
    func render(latex: String, fontSize: CGFloat, theme: MarkdownEditorTheme) -> LatexRenderResult? {
        bridge.render(latex: LatexCompat.rewrite(latex), fontSize: fontSize, theme: theme)
    }
}

_ = NSApplication.shared   // bridge 要读 NSApp.keyWindow 判深浅色，NSApp 不能是 nil

guard CommandLine.arguments.count > 1 else { print("用法：run <目录>"); exit(2) }
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let files = (FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
    .filter { $0.pathExtension.lowercased() == "md" }
    .sorted { $0.path < $1.path }

MainActor.assumeIsolated {
    var total = 0, badCount = 0
    var byReason: [String: Int] = [:]
    for file in files {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { print("⚠️ 读不了 \(file.path)"); continue }
        let formulas = LatexCheck.formulas(in: text)
        total += formulas.count
        let bad = LatexCheck.unrenderable(in: text)
        guard !bad.isEmpty else { continue }
        let rel = file.path.replacingOccurrences(of: root.path + "/", with: "")
        print("\n## \(rel)（\(formulas.count) 条公式，\(bad.count) 条排不出来）")
        for f in bad {
            badCount += 1
            let line = text.range(of: f).map { text[..<$0.lowerBound].filter { $0 == "\n" }.count + 1 } ?? 0
            var err: NSError?
            _ = MTMathListBuilder.build(fromString: LatexCompat.rewrite(f), error: &err)
            let known = LatexCheck.knownUnsupported(in: f)
            let reason = err?.localizedDescription ?? (known.isEmpty ? "（解析过了、排版失败）" : known.joined(separator: " "))
            byReason[reason, default: 0] += 1
            let clip = f.count > 220 ? String(f.prefix(220)) + "…" : f
            print("- L\(line)  原因：\(reason)\n    \(clip.replacingOccurrences(of: "\n", with: "⏎"))")
        }
    }
    print("\n# 汇总：\(files.count) 篇，\(total) 条公式，\(badCount) 条排不出来")
    for (reason, n) in byReason.sorted(by: { $0.value > $1.value }) { print("- \(n) × \(reason)") }
}
