import Foundation

/// 工具条上几个按钮对 Markdown 原文做的改动（iOS 键盘上方那一排）：给正文与选区，算出「把哪一段换成什么、换完选中哪里」。
/// 只算不改；位置都是 UTF-16（`NSRange`，同编辑区）。
public struct MarkdownFormat: Equatable {
    public var range: NSRange
    public var replacement: String
    public var selection: NSRange

    public init(range: NSRange, replacement: String, selection: NSRange) {
        self.range = range; self.replacement = replacement; self.selection = selection
    }

    /// 选中的字两边加上标记；已经有了就去掉（标记在选区里边或紧挨着选区都认）。没选字 = 插一对，光标停中间。
    public static func wrap(_ text: String, _ sel: NSRange, open: String, close: String) -> MarkdownFormat {
        let ns = text as NSString, o = (open as NSString).length, c = (close as NSString).length
        let picked = ns.substring(with: sel)
        if sel.length >= o + c, picked.hasPrefix(open), picked.hasSuffix(close) {
            let inner = (picked as NSString).substring(with: NSRange(location: o, length: sel.length - o - c))
            return .init(range: sel, replacement: inner, selection: NSRange(location: sel.location, length: sel.length - o - c))
        }
        if sel.location >= o, NSMaxRange(sel) + c <= ns.length,
           ns.substring(with: NSRange(location: sel.location - o, length: o)) == open,
           ns.substring(with: NSRange(location: NSMaxRange(sel), length: c)) == close {
            return .init(range: NSRange(location: sel.location - o, length: sel.length + o + c), replacement: picked,
                         selection: NSRange(location: sel.location - o, length: sel.length))
        }
        return .init(range: sel, replacement: open + picked + close, selection: NSRange(location: sel.location + o, length: sel.length))
    }

    /// 行首的样子：标题、列表、待办。
    public enum Line: Equatable { case heading, bullet, task }

    /// 选区碰到的每一行换行首：全都已经是这样了就去掉，否则都改成这样（原来是别的列表就换掉那个标记）。缩进留着，空行跳过。
    /// 标题一级一级往下轮：正文 → # → ## → ### → 正文。
    public static func toggleLines(_ text: String, _ sel: NSRange, _ kind: Line) -> MarkdownFormat {
        let ns = text as NSString
        var r = ns.lineRange(for: sel)
        // 行尾的换行符不动：替换的是行的内容
        while r.length > 0, [10, 13].contains(ns.character(at: NSMaxRange(r) - 1)) { r.length -= 1 }
        let lines = ns.substring(with: r).components(separatedBy: "\n")
        let single = lines.count == 1
        func split(_ l: String) -> (indent: String, mark: String, body: String) {
            let indent = String(l.prefix { $0 == " " || $0 == "\t" }), rest = String(l.dropFirst(indent.count))
            guard let m = rest.range(of: #"^(#{1,6} |([-*+]|\d{1,9}[.)]) (\[[ xX]\] )?)"#, options: .regularExpression) else { return (indent, "", rest) }
            return (indent, String(rest[m]), String(rest[m.upperBound...]))
        }
        let parts = lines.map(split)
        func isTask(_ m: String) -> Bool { m.hasSuffix("] ") }
        func has(_ m: String) -> Bool {
            switch kind {
            case .heading: return m.hasPrefix("#")
            case .task: return isTask(m)
            case .bullet: return !m.isEmpty && !m.hasPrefix("#") && !isTask(m)
            }
        }
        let used = parts.filter { single || !($0.mark + $0.body).isEmpty }
        let on = !used.isEmpty && used.allSatisfy { has($0.mark) }
        let level = used.first?.mark.prefix { $0 == "#" }.count ?? 0
        let mark: String
        switch kind {
        case .heading: mark = !on ? "# " : level < 3 ? String(repeating: "#", count: level + 1) + " " : ""
        case .bullet: mark = on ? "" : "- "
        case .task: mark = on ? "" : "- [ ] "
        }
        let out = parts.map { p -> String in
            if !single, (p.mark + p.body).isEmpty { return p.indent }
            return (kind == .heading ? "" : p.indent) + mark + p.body
        }.joined(separator: "\n")
        let n = (out as NSString).length
        // 一行：光标留在原来那个字旁边；几行：整段选着，好接着点
        guard single else { return .init(range: r, replacement: out, selection: NSRange(location: r.location, length: n)) }
        let p = parts[0], oldHead = ((p.indent + p.mark) as NSString).length, newHead = n - (p.body as NSString).length
        func moved(_ i: Int) -> Int { r.location + newHead + max(0, i - r.location - oldHead) }
        let a = moved(sel.location), b = moved(NSMaxRange(sel))
        return .init(range: r, replacement: out, selection: NSRange(location: min(a, r.location + n), length: max(0, min(b, r.location + n) - min(a, r.location + n))))
    }
}
