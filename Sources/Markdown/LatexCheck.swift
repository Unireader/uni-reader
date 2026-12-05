import AppKit
import MarkdownEngineNative
import UniCore

/// Agent 写进来的公式**能不能画出来**（用户 2026-11-17：给 Agent 加 LaTeX 约束，避免写出渲染不了的公式；不支持的命令以后按需要再加）。
///
/// MCP 写入类工具调完之后，把这次传进来的文字里的公式（`$$…$$`、`$…$`）逐条交给引擎包的公式检查
/// （`MDEngine.mathError`，与显示时同一个 RaTeX，不用建引擎）；排不出来的列给 Agent，让它当场改成支持的写法
/// （`MCPCatalog.afterWrite`）。只报告、不拦：内容照常写进去。
///
/// 只查带反斜杠或花括号的（不认的命令、括号不配对才会失败）：`$5 和 $10` 这类价格误配成公式也不会被误报。
/// 代码块 / 行内代码 / frontmatter 里的不查（`MarkdownLink.protectedRanges`）。
/// 排不出来的附上 RaTeX 的报错原文。
/// 线程：主线程（引擎包的报错文字只在同一线程下一次调用前有效）。
@MainActor
enum LatexCheck {
    /// 一条公式：源码（不含 `$`）与是不是块公式（`$$`）。
    struct Formula: Equatable {
        let tex: String
        let display: Bool
    }

    /// 试过能排的公式（避免同一条反复查）。超过上限整个清掉。
    private static var good = Set<String>()

    /// 这段文字里排不出来的公式与 RaTeX 的报错（按出现顺序、去重）。
    static func unrenderable(in text: String) -> [(formula: Formula, error: String)] {
        guard text.contains("$") else { return [] }
        var out: [(formula: Formula, error: String)] = []
        for f in formulas(in: text) where !out.contains(where: { $0.formula == f }) {
            if let err = error(f) { out.append((f, err)) }
        }
        return out
    }

    private static func error(_ f: Formula) -> String? {
        let key = (f.display ? "B|" : "I|") + f.tex
        if good.contains(key) { return nil }
        if let err = MDEngine.mathError(f.tex, display: f.display) { return err }
        if good.count > 2000 { good.removeAll() }
        good.insert(key)
        return nil
    }

    /// 正文里的公式：`$$…$$`（可跨行）与同一行里的 `$…$`；`\$` 是字面美元符。
    static func formulas(in text: String) -> [Formula] {
        let ns = text as NSString
        let guarded = MarkdownLink.protectedRanges(text)
        let u = Array(text.utf16)
        let n = u.count
        let dollar: UInt16 = 0x24, backslash: UInt16 = 0x5C, newline: UInt16 = 0x0A
        func isGuarded(_ i: Int) -> Bool { guarded.contains { NSLocationInRange(i, $0) } }
        func escaped(_ i: Int) -> Bool { i > 0 && u[i - 1] == backslash }
        var out: [Formula] = []
        var i = 0
        while i < n {
            guard u[i] == dollar, !escaped(i), !isGuarded(i) else { i += 1; continue }
            if i + 1 < n, u[i + 1] == dollar {   // 块公式
                var j = i + 2
                while j + 1 < n, !(u[j] == dollar && u[j + 1] == dollar) { j += 1 }
                guard j + 1 < n else { break }
                out.append(Formula(tex: ns.substring(with: NSRange(location: i + 2, length: j - i - 2)), display: true))
                i = j + 2
                continue
            }
            var j = i + 1   // 行内：同一行里下一个没转义的 `$`
            while j < n, u[j] != newline, !(u[j] == dollar && !escaped(j)) { j += 1 }
            guard j < n, u[j] == dollar else { i = j; continue }
            if j + 1 < n, u[j + 1] == dollar { i = j; continue }   // 撞上块公式的开头：这个 `$` 不成对
            out.append(Formula(tex: ns.substring(with: NSRange(location: i + 1, length: j - i - 1)), display: false))
            i = j + 1
        }
        return out.map { Formula(tex: $0.tex.trimmingCharacters(in: .whitespacesAndNewlines), display: $0.display) }
            .filter { !$0.tex.isEmpty && ($0.tex.contains("\\") || $0.tex.contains("{")) }
    }

    /// 给 Agent 的提示（英文）；没有排不出来的返回 nil。`texts`：这次调用传进来的全部文字参数。
    static func notice(for texts: [String]) -> String? {
        var bad: [(formula: Formula, error: String)] = []
        for t in texts {
            for item in unrenderable(in: t) where !bad.contains(where: { $0.formula == item.formula }) { bad.append(item) }
        }
        guard !bad.isEmpty else { return nil }
        let shown = bad.prefix(10).map { item -> String in
            let f = item.formula.tex
            let clip = f.count > 160 ? String(f.prefix(160)) + "…" : f
            let mark = item.formula.display ? "$$" : "$"
            // RaTeX 自己的说法（「Undefined control sequence: \foo」），比名单准
            return "- \(mark)\(clip)\(mark) (renderer: \(item.error))"
        }
        var s = "⚠️ \(bad.count) formula(s) you wrote cannot be drawn by UniReader's math renderer and will show as raw LaTeX source:\n"
            + shown.joined(separator: "\n")
        if bad.count > shown.count { s += "\n… and \(bad.count - shown.count) more" }
        s += "\nThe text was saved as written. Rewrite these formulas now (the renderer is KaTeX-compatible: check the "
            + "spelling of each command and that braces match), using the same tool that wrote them."
        return s
    }
}
