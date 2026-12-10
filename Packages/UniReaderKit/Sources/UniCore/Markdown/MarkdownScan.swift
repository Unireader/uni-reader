import Foundation

/// Markdown 正文的逐行分块：哪些行是开头的 frontmatter、哪些是围栏代码块、其余是正文。
///
/// 清理方案 T11 / AL B10、AM B.4：原来至少 6 套各自的规则（链接扫描的保护区、Inspector 目录、MCP `read_markdown` 的大纲、
/// 批注气泡的宽度估算与块级折算、日程说明的链接显示、Agent 回复的「复制代码」），关围栏比不比长度、认不认 `~~~`、
/// frontmatter 没收尾算不算，各不一样，同一篇笔记能给出不同的结果。现在都在这一份上面过滤。
///
/// 规则（以原 `MarkdownLink.fenceInfo` 为准，同 CommonMark）：
///  · frontmatter：**第一行**正好是 `---`，到下一个单独成行的 `---` / `...` 为止；没有收尾就不算 frontmatter；
///  · 围栏：行首最多 3 个空格，连续 ≥ 3 个 `` ` `` 或 `~`；反引号围栏的信息串里不能再有反引号；
///    收尾栏要同种字符、不短于开头、后面不带信息串；没有收尾就一直到文末。
///
/// 🔴 只读扫描，不改正文（红线 ⑨）。🔴 `SearchText` 的切块是与安卓对齐的跨端契约，**不走这里**（`SEMANTIC-SYNC-PLAN.md`）。
/// 只依赖 Foundation。
public enum MarkdownScan {
    /// 一行。`range` 不含换行（也不含行尾的 `\r`），`enclosing` 含换行；都是 UTF-16 位置（同 `NSString`）。
    public struct Line: Equatable {
        public let index: Int
        public let text: String
        public let range: NSRange
        let enclosing: NSRange
    }

    /// 一行是什么。
    public enum Kind: Equatable {
        case frontmatter
        /// 围栏本身那一行（开头或收尾）。
        case fenceMarker
        /// 围栏代码块里面的行。
        case fenceBody
        case text
    }

    /// 一个围栏代码块。
    public struct Fence: Equatable {
        let openLine: Int
        /// nil = 没有收尾栏（一直到文末）。
        let closeLine: Int?
        /// 开头栏后面的信息串（原样去掉首尾空白）。
        public let info: String
        /// 整块：开头那行行首 → 收尾那行（含换行）；没收尾到文末。
        public let range: NSRange
        /// 两道栏之间：开头那行的下一行行首 → 收尾那行行首（没收尾到文末）。
        public let content: NSRange
        /// 语言：信息串的第一个词，小写。
        public var language: String { info.split(whereSeparator: \.isWhitespace).first.map { $0.lowercased() } ?? "" }
        public var closed: Bool { closeLine != nil }
    }

    /// 按 `\n` 切行（行尾的 `\r` 去掉）。空文本是一个空行。
    /// 🔴 按 UTF-16 找换行：Swift 的 `String` 把 `\r\n` 当成一个字符，`split(separator: "\n")` 切不开 Windows 换行。
    public static func lines(_ text: String) -> [Line] {
        let ns = text as NSString
        let total = ns.length
        var out: [Line] = []
        var start = 0
        func add(_ end: Int, newline: Bool) {
            var len = end - start
            if len > 0, ns.character(at: end - 1) == 0x0D { len -= 1 }
            let r = NSRange(location: start, length: len)
            out.append(Line(index: out.count, text: ns.substring(with: r), range: r,
                            enclosing: NSRange(location: start, length: end - start + (newline ? 1 : 0))))
        }
        var i = 0
        while i < total {
            if ns.character(at: i) == 0x0A { add(i, newline: true); start = i + 1 }
            i += 1
        }
        add(total, newline: false)
        return out
    }

    /// 位置 → 第几行（UTF-16 位置，二分）。链接扫描给每处链接标行号用（AL B8：原来两份）。
    struct LineStarts {
        private let starts: [Int]
        let length: Int
        init(_ text: String) {
            var s = [0]
            for (i, u) in text.utf16.enumerated() where u == 10 { s.append(i + 1) }
            starts = s
            length = (text as NSString).length
        }
        /// 第几行，0 起。
        func index(at loc: Int) -> Int {
            var lo = 0, hi = starts.count - 1
            while lo < hi { let mid = (lo + hi + 1) / 2; if starts[mid] <= loc { lo = mid } else { hi = mid - 1 } }
            return lo
        }
        /// 第 `i` 行（0 起，含换行）。
        func range(ofLine i: Int) -> NSRange {
            let a = starts[i], b = i + 1 < starts.count ? starts[i + 1] : length
            return NSRange(location: a, length: b - a)
        }
    }

    /// 每一行是什么，和围栏代码块的清单（一遍扫完）。
    public static func scan(_ text: String) -> (lines: [Line], kinds: [Kind], fences: [Fence]) {
        let ls = lines(text)
        var kinds = [Kind](repeating: .text, count: ls.count)
        var fences: [Fence] = []
        var start = 0
        if let end = frontmatterEnd(ls) {
            for i in 0...end { kinds[i] = .frontmatter }
            start = end + 1
        }
        let total = (text as NSString).length
        var open: (line: Int, char: Character, len: Int, info: String)?
        var i = start
        while i < ls.count {
            let l = ls[i]
            if let o = open {
                if let f = fenceInfo(l.text), f.char == o.char, f.len >= o.len, f.info.isEmpty {
                    kinds[i] = .fenceMarker
                    let first = ls[o.line]
                    let contentStart = NSMaxRange(first.enclosing)
                    fences.append(Fence(openLine: o.line, closeLine: i, info: o.info,
                                        range: NSRange(location: first.range.location, length: NSMaxRange(l.enclosing) - first.range.location),
                                        content: NSRange(location: contentStart, length: max(0, l.range.location - contentStart))))
                    open = nil
                } else {
                    kinds[i] = .fenceBody
                }
            } else if let f = fenceInfo(l.text) {
                kinds[i] = .fenceMarker
                open = (i, f.char, f.len, f.info)
            }
            i += 1
        }
        if let o = open {
            let first = ls[o.line]
            let contentStart = min(NSMaxRange(first.enclosing), total)
            fences.append(Fence(openLine: o.line, closeLine: nil, info: o.info,
                                range: NSRange(location: first.range.location, length: total - first.range.location),
                                content: NSRange(location: contentStart, length: total - contentStart)))
        }
        return (ls, kinds, fences)
    }

    /// 围栏代码块（含没收尾的那个）。
    public static func fences(_ text: String) -> [Fence] { scan(text).fences }

    /// frontmatter 的字符区间（含收尾那行的换行）；没有 = nil。
    public static func frontmatter(_ text: String) -> NSRange? {
        let ls = lines(text)
        return frontmatterEnd(ls).map { NSRange(location: 0, length: NSMaxRange(ls[$0].enclosing)) }
    }

    /// frontmatter 收尾那行的行号。
    static func frontmatterEnd(_ ls: [Line]) -> Int? {
        guard let first = ls.first, first.text == "---", ls.count > 1 else { return nil }
        for l in ls.dropFirst() {
            let t = l.text.trimmingCharacters(in: .whitespaces)
            if t == "---" || t == "..." { return l.index }
        }
        return nil
    }

    /// 这一行是不是围栏。返回（栏字符, 长度, 信息串）。
    static func fenceInfo(_ line: String) -> (char: Character, len: Int, info: String)? {
        var s = Substring(line)
        var indent = 0
        while let c = s.first, c == " ", indent < 3 { s = s.dropFirst(); indent += 1 }
        guard let c = s.first, c == "`" || c == "~" else { return nil }
        let len = s.prefix { $0 == c }.count
        guard len >= 3 else { return nil }
        let info = s.dropFirst(len).trimmingCharacters(in: .whitespacesAndNewlines)
        if c == "`", info.contains("`") { return nil }   // 行内代码里的反引号串，不是栏
        return (c, len, info)
    }
}
