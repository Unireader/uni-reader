import Foundation
import SwiftMath   // 只为 `MTMathAtomFactory.add(latexSymbol:)`（补符号，见 `extraSymbols`）；SwiftMath 是引擎 MarkdownEngineLatex 带进来的

/// SwiftMath（公式排版库）不认的 LaTeX 写法，交给它之前换成**意思相同**、它认的写法。
///
/// 起因（用户 2026-10-07）：块公式 `$$… e^{-x}\big[…\big]$$` 整条显示成源码——SwiftMath 不认 `\big`，一个命令不认
/// 整条公式就渲染失败。同一轮用 `spike/latex-look.swift` 普查了笔记里常见的写法，不认的里面凡是能一一对应的都在这里换掉：
/// 只差括号大小（`\big` 一组、`\dfrac`）、字形变体（`\leqslant`、`\mathscr`）、同义命令（`\implies`、`\not=`）。
/// 每个替换目标都实测能渲染（SwiftMath 1.7.3）。只能近似的（`array` 环境、`\boxed`、`\overset`、`\xrightarrow`、
/// `\overbrace` …）**不在这里**：换了显示效果会和原意有出入，要不要做、怎么做由用户定（见 `docs/agents/PITFALLS.md`）。
/// 结构上的一处：多列 `aligned` 写的分段函数换成两列 `cases`（`piecewise`，显示与原意一致）。
///
/// 逐个扫命令而不用正则：`\\`（换行）要当一个整体跳过，正则分不清 `\\dots`（换行 + 文字 dots）和 `\dots`。
/// 另有一类是 SwiftMath **缺符号**、又没有同义命令可换（`\because` ∵）：字体里有字形，就直接登记进 SwiftMath 的符号表（`extraSymbols`）。
/// 测试：`spike/latex-compat-test.swift`（替换结果 + 换完能不能渲染）。
enum LatexCompat {
    static func rewrite(_ latex: String) -> String {
        _ = extraSymbols   // 先于第一次排版登记（`rewrite` 在每次交给 SwiftMath 之前都会调）
        guard latex.contains("\\") else { return latex }
        let u = Array(piecewise(latex).unicodeScalars)
        var out = String.UnicodeScalarView()
        func emit(_ s: String) { out.append(contentsOf: s.unicodeScalars) }
        func isLetter(_ s: Unicode.Scalar) -> Bool { s.isASCII && s.properties.isAlphabetic }
        func skipSpaces(_ k: inout Int) { while k < u.count, u[k] == " " { k += 1 } }
        /// `{…}` 从 `k` 起（可先有空格）：返回里面的内容并把 `k` 挪到 `}` 之后；没有就原样不动、返回 nil。
        func group(_ k: inout Int) -> String? {
            var p = k
            skipSpaces(&p)
            guard p < u.count, u[p] == "{" else { return nil }
            var depth = 0, q = p
            while q < u.count {
                if u[q] == "{" { depth += 1 } else if u[q] == "}" { depth -= 1; if depth == 0 { break } }
                q += 1
            }
            guard q < u.count else { return nil }
            k = q + 1
            return String(String.UnicodeScalarView(u[(p + 1)..<q]))
        }

        var i = 0
        while i < u.count {
            guard u[i] == "\\" else { out.append(u[i]); i += 1; continue }
            var j = i + 1
            while j < u.count, isLetter(u[j]) { j += 1 }
            if j == i + 1 {   // `\\` `\,` `\{`：反斜杠带一个非字母，整体照抄
                out.append(u[i])
                if j < u.count { out.append(u[j]) }
                i = j + 1
                continue
            }
            let name = String(String.UnicodeScalarView(u[(i + 1)..<j]))
            var k = j   // 命令名之后
            switch name {
            case _ where bigSizes.contains(name):
                // 只改括号大小：去掉，括号照常大小。`\bigl.`（不画的那一侧）连点一起去掉
                var p = k
                skipSpaces(&p)
                if p < u.count, u[p] == "." { k = p + 1 }
            case "dfrac", "tfrac", "cfrac": emit("\\frac")
            case "dbinom", "tbinom": emit("\\binom")
            case "dots": emit("\\ldots")
            case "leqslant": emit("\\leq")
            case "geqslant": emit("\\geq")
            // `\lt` / `\gt`（MathJax / KaTeX 认，SwiftMath 不认；用户 2026-11-17 `\frac{\tan x}{x} \lt \frac{4}{\pi}` 整条显示源码）
            case "lt": emit("<")
            case "gt": emit(">")
            case "lvert", "rvert": emit("|")
            case "lVert", "rVert": emit("\\|")
            case "middle": break   // `\middle|` → `|`
            case "operatorname":
                if k < u.count, u[k] == "*" { k += 1 }
                emit("\\mathrm")
            case "iint": emit("\\int\\!\\!\\int")
            case "iiint": emit("\\int\\!\\!\\int\\!\\!\\int")
            case "pmod":
                if let arg = group(&k) { emit("\\;(\\mathrm{mod}\\;\(arg))") } else { emit("\\pmod") }
            case "bmod": emit("\\;\\mathrm{mod}\\;")
            case "not":
                var p = k
                skipSpaces(&p)
                if p < u.count, u[p] == "=" {
                    emit("\\neq ")   // 后面可能紧跟字母，空格把命令名隔开
                    k = p + 1
                } else if p + 3 <= u.count, u[p] == "\\", u[p + 1] == "i", u[p + 2] == "n",
                          p + 3 == u.count || !isLetter(u[p + 3]) {
                    emit("\\notin")
                    k = p + 3
                } else {
                    emit("\\not")
                }
            case "implies": emit("\\Longrightarrow")
            case "impliedby": emit("\\Longleftarrow")
            case "boldsymbol": emit("\\bm")
            case "mathscr": emit("\\mathcal")
            case "varnothing": emit("\\emptyset")
            case "tag":
                let starred = k < u.count && u[k] == "*"
                var p = starred ? k + 1 : k
                if let arg = group(&p) {
                    emit(starred ? "\\qquad \(arg)" : "\\qquad(\(arg))")
                    k = p
                } else {
                    emit("\\tag")
                }
            default:
                emit("\\" + name)
            }
            i = k
        }
        return String(out)
    }

    // MARK: - 补符号

    /// SwiftMath 符号表里没有、字体（Latin Modern Math）里有字形的符号，登记一次（Swift 的 `static let` 保证只跑一次、线程安全）。
    ///
    /// 起因（用户 2026-12-02）：`\left(\because\,(\ln x)'=\frac{1}{x}\right)` 整条显示成源码。`∵` `∴` 没有同义命令可换，
    /// 公式里直接写字符也不行（SwiftMath 解析时丢掉非 ASCII 字符），所以不走上面的换写法，而是用 SwiftMath 的公开接口补进符号表。
    /// 类型同 amssymb：两个都是关系符（`\mathrel`，左右留关系符的间距）。
    /// 以前把这两个归为「只能近似」、写进给 Agent 的禁用名单——其实字体里有字形，显示与 LaTeX 一致，2026-12-02 起从名单里删掉。
    /// （`MTMathAtom(type:value:)` 不公开，所以拿 `=` 的原子——公开工厂出的关系符——改字。）
    static let extraSymbols: Void = {
        for (name, glyph) in [("because", "\u{2235}"), ("therefore", "\u{2234}")] {   // ∵ ∴
            guard let atom = MTMathAtomFactory.atom(forCharacter: "=") else { continue }
            atom.type = .relation
            atom.nucleus = glyph
            MTMathAtomFactory.add(latexSymbol: name, value: atom)
        }
    }()

    // MARK: - 分段函数

    /// 分段函数 `\left\{\begin{aligned} &0, && n=0 \\ &1, && n>0 \end{aligned}\right.` → `\begin{cases} 0, & n=0 \\ 1, & n>0 \end{cases}`。
    ///
    /// 起因（用户 2026-10-27，习题题干）：Agent 照 MCP 说明用 `\left\{\begin{aligned}…\end{aligned}\right.` 写分段函数，
    /// 又按 LaTeX 的惯用法用 `&&` 把条件对齐成第二列——`aligned` 一行四格（空、值、空、条件），而 SwiftMath 的 `aligned`
    /// **只认两列**，整条渲染失败、显示源码。SwiftMath 认两列的 `cases`（左大括号 + 两列左对齐，和 LaTeX 的 `cases` 一样；
    /// 2026-09-16 实测「`cases` 不认」用的是一列的样例，报的是「只能两列」）。所以：`aligned` 每两格（右对齐 + 左对齐那一对）
    /// 并成一格，并完正好两列的换成 `cases`——显示与原意一致：值一列、条件一列，各自左对齐。
    /// 只动这一种：两列以内的本来就能渲染不动；并完还多于两列、没有外面那对 `\left\{ … \right.`、格子里还套着环境的都不动。
    static func piecewise(_ latex: String) -> String {
        let beginTag = #"\begin{aligned}"#, endTag = #"\end{aligned}"#
        guard latex.contains(beginTag) else { return latex }
        var s = latex
        var from = s.startIndex
        while let begin = s.range(of: beginTag, range: from..<s.endIndex) {
            from = begin.upperBound
            guard let end = s.range(of: endTag, range: begin.upperBound..<s.endIndex) else { break }
            // 前面紧挨着（可隔空白）`\left\{` / `\left\lbrace`，后面紧挨着 `\right.`
            let head = s[..<begin.lowerBound]
            var lead = head.endIndex
            while lead > head.startIndex, head[head.index(before: lead)].isWhitespace { lead = head.index(before: lead) }
            guard let left = [#"\left\{"#, #"\left\lbrace"#].lazy.compactMap({ open -> String.Index? in
                head[..<lead].hasSuffix(open) ? head.index(lead, offsetBy: -open.count) : nil
            }).first else { continue }
            var tail = end.upperBound
            while tail < s.endIndex, s[tail].isWhitespace { tail = s.index(after: tail) }
            let close = #"\right."#
            guard s[tail...].hasPrefix(close) else { continue }
            let after = s.index(tail, offsetBy: close.count)
            guard let body = casesBody(String(s[begin.upperBound..<end.lowerBound])) else { continue }
            let replacement = #"\begin{cases}"# + body + #"\end{cases}"#
            let offset = s.distance(from: s.startIndex, to: left) + replacement.count
            s.replaceSubrange(left..<after, with: replacement)
            from = s.index(s.startIndex, offsetBy: offset)
        }
        return s
    }

    /// `aligned` 的内容 → `cases` 的内容；不该换（两列以内 / 并完多于两列 / 套着环境）返回 nil。
    private static func casesBody(_ body: String) -> String? {
        guard !body.contains(#"\begin{"#) else { return nil }
        var rows = split(body, rows: true).map { split($0, rows: false) }
        while let last = rows.last, last.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.removeLast() }
        guard (rows.map(\.count).max() ?? 0) > 2 else { return nil }
        let merged = rows.map { row in
            stride(from: 0, to: row.count, by: 2).map { k in
                (row[k ..< min(k + 2, row.count)]).map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }.joined(separator: " ")
            }
        }
        guard (merged.map(\.count).max() ?? 0) <= 2 else { return nil }
        return " " + merged.map { $0.count == 2 ? "\($0[0]) & \($0[1])" : "\($0.first ?? "") &" }
            .joined(separator: #" \\ "#) + " "
    }

    /// 按最外层（不在 `{…}` 里）的 `\\` 拆行（连同可选的 `[行距]`）或按 `&` 拆格；`\&` `\\` `\{` 这类转义整体跳过。
    private static func split(_ s: String, rows: Bool) -> [String] {
        let c = Array(s)
        var parts: [String] = [], cur = "", depth = 0, i = 0
        while i < c.count {
            let ch = c[i]
            if ch == "\\", i + 1 < c.count {
                if rows, c[i + 1] == "\\", depth == 0 {
                    parts.append(cur); cur = ""
                    i += 2
                    var p = i
                    while p < c.count, c[p] == " " { p += 1 }
                    if p < c.count, c[p] == "[", let q = c[p...].firstIndex(of: "]") { i = q + 1 }
                    continue
                }
                cur.append(ch); cur.append(c[i + 1])
                i += 2
                continue
            }
            if ch == "{" { depth += 1 } else if ch == "}" { depth -= 1 }
            if !rows, ch == "&", depth == 0 { parts.append(cur); cur = ""; i += 1; continue }
            cur.append(ch)
            i += 1
        }
        parts.append(cur)
        return parts
    }

    /// 改括号大小的那一组：`\big` `\Big` `\bigg` `\Bigg`，各带 l / r / m 三种。`\bigcup` 这类大运算符不在里面。
    private static let bigSizes: Set<String> = {
        var s = Set<String>()
        for base in ["big", "Big", "bigg", "Bigg"] {
            s.insert(base)
            for side in ["l", "r", "m"] { s.insert(base + side) }
        }
        return s
    }()
}
