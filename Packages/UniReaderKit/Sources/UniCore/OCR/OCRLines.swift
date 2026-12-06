import CoreGraphics
import Foundation

/// OCR 文本块按阅读顺序分行，以及在其中定位一段引文（清理方案 §2.3 第 4 条：原来分行判据在 MCP 的
/// `MCPDocReader.joinRuns` 与 `MCPQuoteLocator.readingOrder` 各写一遍，全工作区搜索也得借 MCP 层的它们）。
public enum OCRLines {
    /// 按行分：先按 y 再按 x 排，垂直中心落在上一行高度一半以内算同一行；每行内按 x 排。
    public static func lines(_ runs: [TextRun]) -> [[TextRun]] {
        let sorted = runs.sorted { $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x }
        var lines: [[TextRun]] = []
        var lineCenter = 0.0, lineH = 0.0
        for r in sorted {
            let c = r.y + r.h / 2
            if let last = lines.last, !last.isEmpty, abs(c - lineCenter) <= max(lineH, r.h) * 0.5 {
                lines[lines.count - 1].append(r)
                lineH = max(lineH, r.h)
            } else {
                lines.append([r])
                lineCenter = c; lineH = r.h
            }
        }
        return lines.map { $0.sorted { $0.x < $1.x } }
    }

    /// 阅读顺序（逐行、行内从左到右）。
    public static func readingOrder(_ runs: [TextRun]) -> [TextRun] { lines(runs).flatMap { $0 } }

    /// 拼成可读文本：行内相邻块中文直接接、西文补空格（与 `String.flattenedQuote` 同一条判据），行间换行。
    public static func text(_ runs: [TextRun]) -> String {
        var out: [String] = []
        for line in lines(runs) {
            var s = ""
            for r in line {
                let t = r.text.trimmingCharacters(in: .whitespaces)
                if t.isEmpty { continue }
                if let a = s.last, let b = t.first, !(a.isCJKLike && b.isCJKLike) { s += " " }
                s += t
            }
            if !s.isEmpty { out.append(s) }
        }
        return out.joined(separator: "\n")
    }

    /// 在这些行里定位一段引文，给出**按字符裁剪**的行框（MCP `add_note` / `add_highlight` 的锚点）：首行 / 末行按字符裁剪，
    /// 中间行整行。找不到 → nil（**不猜**）。
    ///
    /// 为什么不能直接用整行的框（2026-09-13 用户报「Agent 建的笔记图钉跑到很右边」）：手动在 OCR 页选字时行框是按选中字符范围裁的
    /// （`OCRTextSelect.clip`），图钉落在选区**末端右侧**；整行框的末端就是行末，与手动操作对不上。
    ///
    /// 匹配口径：按阅读顺序拼起来，**去掉全部空白**后不区分大小写找——Agent 手里的引文来自 `read_pages`（行间 `\n`、西文行内空格）
    /// 或它自己抄的，空白怎么写都不该影响命中。
    public static func locate(quote: String, in runs: [TextRun]) -> [CGRect]? {
        let ordered = readingOrder(runs)
        // 扁平化：去空白、折叠大小写；记每个扁平字符来自（第几行，行内第几个字符）
        var flat: [Character] = []
        var origin: [(run: Int, char: Int)] = []
        for (ri, run) in ordered.enumerated() {
            for (ci, c) in run.text.enumerated() where !c.isWhitespace {
                flat.append(fold(c))
                origin.append((ri, ci))
            }
        }
        let needle = quote.filter { !$0.isWhitespace }.map(fold)
        guard !needle.isEmpty, needle.count <= flat.count, let start = find(needle, in: flat) else { return nil }
        let end = start + needle.count - 1   // 含
        let first = origin[start], last = origin[end]
        var out: [CGRect] = []
        for ri in first.run...last.run {
            let run = ordered[ri]
            let lo = ri == first.run ? first.char : 0
            let hi = ri == last.run ? last.char + 1 : run.text.count
            if let clipped = OCRTextSelect.clip(run: run, from: lo, to: hi) { out.append(clipped.rect) }
        }
        return out.isEmpty ? nil : out
    }

    /// 折叠大小写（只在结果仍是单个字符时才用小写形式，免得 `İ` 这类变成两个字符把下标对错）。
    /// 全文查找 `TextSearch.appendFolded` 是同口径的快路版本（按标量、不建临时字符串）。
    private static func fold(_ c: Character) -> Character {
        let l = String(c).lowercased()
        return l.count == 1 ? Character(l) : c
    }

    /// 朴素子串查找（行文本量小，够用）。
    private static func find(_ needle: [Character], in hay: [Character]) -> Int? {
        guard needle.count <= hay.count else { return nil }
        outer: for s in 0...(hay.count - needle.count) {
            for i in 0..<needle.count where hay[s + i] != needle[i] { continue outer }
            return s
        }
        return nil
    }
}
