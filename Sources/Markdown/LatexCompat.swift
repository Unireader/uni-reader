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
/// 2026-12-02 起（用户普查 301 工作区的笔记）还有：符号上叠字（`\xlongequal`、`\overset{L}{=}`，见 `stacked`）、
/// 一列的 `cases`（`singleColumnCases`）、`align` 环境、`\space`。
/// 测试：`spike/latex-compat-test.swift`（替换结果 + 换完能不能渲染）。
enum LatexCompat {
    static func rewrite(_ latex: String) -> String {
        _ = extraSymbols   // 先于第一次排版登记（`rewrite` 在每次交给 SwiftMath 之前都会调）
        guard latex.contains("\\") else { return latex }
        let u = Array(singleColumnCases(piecewise(latex)).unicodeScalars)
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
        /// 可选参数 `[…]`（`\xlongequal[下]{上}`）：同 `group`，括号以外的 `]` 才算结尾。
        func optionalArgument(_ k: inout Int) -> String? {
            var p = k
            skipSpaces(&p)
            guard p < u.count, u[p] == "[" else { return nil }
            var depth = 0, q = p + 1
            while q < u.count, !(u[q] == "]" && depth == 0) {
                if u[q] == "{" { depth += 1 } else if u[q] == "}" { depth -= 1 }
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
                if j < u.count, u[j] == ":" {   // 中等间距 `\:`（4mu）SwiftMath 写作 `\>`
                    emit("\\>")
                    i = j + 1
                    continue
                }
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
            // `\space`（MathJax 认的词间空格；用户笔记 `arctan\space x`）
            case "space": emit("\\ ")
            // `align` / `align*` / `gather*`（MathJax 认，SwiftMath 不认）：不编号时显示就是 `aligned` / `gather`
            case "begin", "end":
                var p = k
                if let env = group(&p), let alias = environmentAliases[env] {
                    emit("\\\(name){\(alias)}")
                    k = p
                } else {
                    emit("\\" + name)
                }
            // 符号上叠字：`\xlongequal[下]{上}`、`\xrightarrow`、`\xleftarrow`（用户 2026-12-02 定：叠在普通长度的符号上，符号不随字拉长）
            case _ where stretchyBases[name] != nil:
                var p = k
                let below = optionalArgument(&p)
                if let above = group(&p) {
                    emit(stacked(stretchyBases[name]!, above: above, below: below))
                    k = p
                } else {
                    emit("\\" + name)
                }
            // `\overset{上}{符号}` / `\stackrel` / `\underset{下}{符号}`：底下是单个关系符时与 LaTeX 一致（LaTeX 本来就不拉长）；
            // 底下是别的（字母、一串式子）照旧不认
            case "overset", "underset", "stackrel":
                var p = k
                if let label = group(&p), let base = group(&p), let key = stackKey(base) {
                    emit(name == "underset" ? stacked(key, above: nil, below: label) : stacked(key, above: label, below: nil))
                    k = p
                } else {
                    emit("\\" + name)
                }
            default:
                emit("\\" + name)
            }
            i = k
        }
        return String(out)
    }

    // MARK: - 补符号

    /// 往 SwiftMath 符号表里补的东西，登记一次（Swift 的 `static let` 保证只跑一次、线程安全；`rewrite` 每次都先碰它，
    /// 所以一定早于第一次排版，排版时不会有人同时在改表）。
    ///
    /// ① 缺的符号：起因（用户 2026-12-02）`\left(\because\,(\ln x)'=\frac{1}{x}\right)` 整条显示成源码。`∵` `∴` 没有同义命令可换，
    /// 公式里直接写字符也不行（SwiftMath 解析时丢掉非 ASCII 字符），所以用 SwiftMath 的公开接口补进符号表；字形都在公式字体
    /// （Latin Modern Math）里，显示与 LaTeX 一致。类型同 amssymb。SwiftMath 将来自带了就不覆盖。
    /// ② 叠字用的底座 + 看不见的关系符，见 `stacked`。
    ///
    /// 🔴 登记的原子的字（nucleus）**不能和已有的重复**：`add(latexSymbol:)` 顺带登记「字 → 命令名」的反查表，SwiftMath 每次排版
    /// （桥接层给 label 赋 `mathList` 时）都用它把公式转回源码；大运算符那一支查到的命令必须也是大运算符（强制转换，不对就崩溃）。
    /// 所以底座的字后面带一个零宽空格（`\u{200B}`，不显示）；看不见的关系符的字是空串（空串不进反查表）。
    /// 关系符**不能**用零宽空格：SwiftMath 把它与下一个原子之间的间距作为字距挂在这个字上，零宽空格上的字距 CoreText 不认，
    /// 间距就丢了（实测叠字右边贴住下一个字）；空串不往这一行里加字，间距直接加在排版位置上。
    /// 重音也补不了：转回源码时按重音表强制解包（`\mathring` 因此没做）。
    /// （`MTMathAtom(type:value:)` 不公开，所以拿公开工厂出的 `=` 原子改类型、改字。）
    static let extraSymbols: Void = {
        func atom(_ type: MTMathAtomType, _ nucleus: String) -> MTMathAtom? {
            guard let a = MTMathAtomFactory.atom(forCharacter: "=") else { return nil }
            a.type = type
            a.nucleus = nucleus
            return a
        }
        let symbols: [(name: String, type: MTMathAtomType, glyph: String)] = [
            ("because", .relation, "\u{2235}"), ("therefore", .relation, "\u{2234}"),                 // ∵ ∴
            ("nRightarrow", .relation, "\u{21CF}"), ("nLeftarrow", .relation, "\u{21CD}"),            // ⇏ ⇍
            ("nLeftrightarrow", .relation, "\u{21CE}"), ("nrightarrow", .relation, "\u{219B}"),       // ⇎ ↛
            ("nleftarrow", .relation, "\u{219A}"), ("nleftrightarrow", .relation, "\u{21AE}"),        // ↚ ↮
            ("nmid", .relation, "\u{2224}"), ("nparallel", .relation, "\u{2226}"),                    // ∤ ∦
            ("nexists", .ordinary, "\u{2204}"),                                                       // ∄
        ]
        for s in symbols where MTMathAtomFactory.atom(forLatexSymbol: s.name) == nil {
            if let a = atom(s.type, s.glyph) { MTMathAtomFactory.add(latexSymbol: s.name, value: a) }
        }
        for base in stackBases {
            let glyph = base.symbol.hasPrefix("\\")
                ? MTMathAtomFactory.atom(forLatexSymbol: String(base.symbol.dropFirst()))?.nucleus : base.symbol
            guard let glyph, !glyph.isEmpty else { continue }
            MTMathAtomFactory.add(latexSymbol: stackPrefix + base.key,
                                  value: MTMathAtomFactory.operatorWithName(glyph + "\u{200B}", limits: true))
        }
        if let pad = atom(.relation, "") { MTMathAtomFactory.add(latexSymbol: relationPad, value: pad) }
    }()

    // MARK: - 符号上叠字

    /// 符号上下叠字 → SwiftMath 认的写法：`\!\;\left.\displaystyle\<底座>^{上}_{下}\right.\!\!\!\>\<关系符> `。
    ///
    /// 起因（用户 2026-12-02）：笔记里换元写 `\xlongequal{u=\cos x}`、洛必达写 `\overset{L}{=}`，SwiftMath 都不认、整条显示源码。
    /// SwiftMath 能把字排在符号正上方的只有大运算符的上下限（`\sum` 那种），所以给每个底座符号登记一个「带上下限的大运算符」
    /// （`extraSymbols`），字作上下限。要点：
    /// - 上下限只在 display 样式下排在正上方 / 正下方，所以裹一层 `\left. … \right.`（不画括号）在里面切 `\displaystyle`：
    ///   这一层单独排版，样式不漏到外面；行内公式也一样叠在上方。字是 script 样式，与 LaTeX 一致。
    /// - 符号本身不随字拉长（`\xlongequal` / `\xrightarrow` 是近似，用户同意了）；`\overset{…}{=}` LaTeX 本来就不拉长，与原意一致。
    /// - 间距照关系符：这一层在 SwiftMath 眼里是 inner，左边自带 thin（3mu），`\!\;` 补到 5mu；右边紧跟一个看不见的关系符，
    ///   让后面的减号照 LaTeX 判成负号（跟在 inner 后面会被当成减法、和后面的积分号隔开一截），多出来的两个 thick（10mu）用
    ///   `\!\!\!\>` 扣回 5mu（SwiftMath 的中等间距是 `\>`，不认 `\:`）。
    static func stacked(_ key: String, above: String?, below: String?) -> String {
        func script(_ mark: String, _ s: String?) -> String {
            guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return "" }
            return "\(mark){\(rewrite(s))}"
        }
        return #"\!\;\left.\displaystyle\"# + stackPrefix + key + script("^", above) + script("_", below)
            + #"\right.\!\!\!\>\"# + relationPad + " "
    }

    /// 🔴 登记的原子改了（字、类型）而换完的源码不变时，**要换登记名**：桥接层的磁盘缓存（`~/Library/Caches/MarkdownEngineLatex`，
    /// App 与 spike 共用）按换完的源码当键，键不变就读到旧图（关系符从零宽空格改成空串时踩过，所以叫 `unireaderpad` 不叫 `unireaderrel`）。
    private static let stackPrefix = "unireaderstack", relationPad = "unireaderpad"

    /// 能叠字的底座：登记名后缀、源码里的写法、字（`\` 开头的取 SwiftMath 自己那个命令的字，显示与不叠字时一样）。
    private static let stackBases: [(key: String, sources: [String], symbol: String)] = [
        ("equals", ["="], "="), ("less", ["<", "\\lt"], "<"), ("greater", [">", "\\gt"], ">"),
        ("rightarrow", ["\\to", "\\rightarrow"], "\\rightarrow"), ("leftarrow", ["\\leftarrow", "\\gets"], "\\leftarrow"),
        ("longrightarrow", ["\\longrightarrow"], "\\longrightarrow"), ("longleftarrow", ["\\longleftarrow"], "\\longleftarrow"),
        ("Rightarrow", ["\\Rightarrow"], "\\Rightarrow"), ("Leftarrow", ["\\Leftarrow"], "\\Leftarrow"),
        ("Longrightarrow", ["\\Longrightarrow", "\\implies"], "\\Longrightarrow"),
        ("Leftrightarrow", ["\\Leftrightarrow"], "\\Leftrightarrow"),
        ("Longleftrightarrow", ["\\Longleftrightarrow", "\\iff"], "\\Longleftrightarrow"),
        ("sim", ["\\sim"], "\\sim"), ("approx", ["\\approx"], "\\approx"), ("equiv", ["\\equiv"], "\\equiv"),
        ("simeq", ["\\simeq"], "\\simeq"), ("cong", ["\\cong"], "\\cong"),
        ("le", ["\\le", "\\leq"], "\\leq"), ("ge", ["\\ge", "\\geq"], "\\geq"), ("ne", ["\\ne", "\\neq"], "\\neq"),
    ]
    /// 会随字拉长的那几个（这里只能叠在普通长度的符号上）→ 底座。
    private static let stretchyBases = ["xlongequal": "equals", "xrightarrow": "longrightarrow", "xleftarrow": "longleftarrow"]

    private static func stackKey(_ base: String) -> String? {
        let b = base.trimmingCharacters(in: .whitespaces)
        return stackBases.first { $0.sources.contains(b) }?.key
    }

    /// SwiftMath 不认、不编号时显示相同的环境。
    private static let environmentAliases = ["align": "aligned", "align*": "aligned", "gather*": "gather"]

    // MARK: - 一列的 cases

    /// 一列的 `cases`（方程组 `\begin{cases} x=… \\ y=… \end{cases}`）→ `\left\{\,\begin{aligned} &x=… \\ &y=… \end{aligned}\right.`。
    ///
    /// 起因（用户 2026-12-02 普查 301 工作区）：SwiftMath 的 `cases` **只认正好两列**，一列的（参数方程、方程组）整条显示源码，笔记里有 22 条。
    /// 换成左大括号 + 左对齐的各行，与 LaTeX 的一列 `cases` 一致；大括号后的 `\,` 同 SwiftMath 自己的 `cases`。
    /// 不用「每行补一个空的第二列」：SwiftMath 的表格在最后一列后面也加列间距，公式右边会多出 1em 空白。
    /// 只动这一种：已经有两列的（SwiftMath 认）、里面还套着环境的都不动；行距 `\\[4pt]` 照抄。
    static func singleColumnCases(_ latex: String) -> String {
        let beginTag = #"\begin{cases}"#, endTag = #"\end{cases}"#
        guard latex.contains(beginTag) else { return latex }
        var s = latex
        var from = s.startIndex
        while let begin = s.range(of: beginTag, range: from..<s.endIndex) {
            from = begin.upperBound
            guard let end = s.range(of: endTag, range: begin.upperBound..<s.endIndex) else { break }
            let body = String(s[begin.upperBound..<end.lowerBound])
            guard !body.contains(#"\begin{"#), let rows = leftAlignedRows(body) else { continue }
            let replacement = #"\left\{\,\begin{aligned}"# + rows + #"\end{aligned}\right."#
            let offset = s.distance(from: s.startIndex, to: begin.lowerBound) + replacement.count
            s.replaceSubrange(begin.lowerBound..<end.upperBound, with: replacement)
            from = s.index(s.startIndex, offsetBy: offset)
        }
        return s
    }

    /// 一列的各行前面加 `&`（`aligned` 的第二列左对齐）；已经有 `&`（两列）返回 nil。末尾多余的 `\\` 后面不补。
    private static func leftAlignedRows(_ body: String) -> String? {
        let c = Array(body)
        var out = "&", depth = 0, i = 0
        while i < c.count {
            let ch = c[i]
            if ch == "\\", i + 1 < c.count {
                if c[i + 1] == "\\", depth == 0 {
                    out += #"\\"#
                    i += 2
                    var p = i
                    while p < c.count, c[p] == " " { p += 1 }
                    if p < c.count, c[p] == "[", let q = c[p...].firstIndex(of: "]") {
                        out += String(c[i...q])
                        i = q + 1
                    }
                    if !String(c[i...]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out += " &" }
                    continue
                }
                out.append(ch)
                out.append(c[i + 1])
                i += 2
                continue
            }
            if ch == "{" { depth += 1 } else if ch == "}" { depth -= 1 }
            if ch == "&", depth == 0 { return nil }
            out.append(ch)
            i += 1
        }
        return out
    }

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
