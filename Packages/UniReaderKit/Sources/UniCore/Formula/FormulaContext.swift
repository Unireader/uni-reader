import CoreGraphics
import Foundation

/// 识别手写式子时带给模型的上下文：框选所在那一页的文字（`HANDWRITING-MATH-PLAN.md §9.5`）。
/// 模型认潦草的记号很靠上下文——同样 10 段带上题干，按内容算对的从 5 段到 8 段（§9.4）。
///
/// 整页放得下就整页；放不下，取离框选最近那一行前后连着的几行（手写多半就写在它演算的那段文字旁边）。
public enum FormulaContext {
    /// 最多带多少字。`FormulaVision.request` 也按这个数截。
    public static let budget = 2000

    /// `runs` = 这一页的文字块（位置是页内归一化的，左上原点），`near` = 框选的范围（同一套坐标）。
    /// 按阅读顺序分行（`OCRLines`）；一个字都没有 = 空串。
    public static func pageText(_ runs: [TextRun], near: CGRect, budget: Int = FormulaContext.budget) -> String {
        let lines: [(text: String, rect: CGRect)] = OCRLines.lines(runs).compactMap { line in
            let text = OCRLines.text(line).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : (text, line.reduce(CGRect.null) { $0.union($1.rect) })
        }
        guard !lines.isEmpty, budget > 0 else { return "" }
        if lines.reduce(lines.count - 1, { $0 + $1.text.count }) <= budget {
            return lines.map(\.text).joined(separator: "\n")
        }
        // 放不下：从最近的那一行起，上下轮流各添一行，哪边添不下了就只添另一边，都添不下为止
        let nearest = lines.indices.min { distance(lines[$0].rect, near) < distance(lines[$1].rect, near) } ?? 0
        var lo = nearest, hi = nearest
        var used = lines[nearest].text.count
        guard used < budget else { return String(lines[nearest].text.prefix(budget)) }
        var upward = true
        while true {
            let fitsUp = lo > 0 && used + 1 + lines[lo - 1].text.count <= budget
            let fitsDown = hi < lines.count - 1 && used + 1 + lines[hi + 1].text.count <= budget
            guard fitsUp || fitsDown else { break }
            if fitsUp && (upward || !fitsDown) {
                lo -= 1
                used += 1 + lines[lo].text.count
            } else {
                hi += 1
                used += 1 + lines[hi].text.count
            }
            upward.toggle()
        }
        return lines[lo...hi].map(\.text).joined(separator: "\n")
    }

    /// 一行文字离框选有多远：先比两个框之间的空隙（挨着或压着 = 0），空隙一样再比中心的距离。
    private static func distance(_ line: CGRect, _ sel: CGRect) -> Distance {
        let dx = max(0, line.minX - sel.maxX, sel.minX - line.maxX)
        let dy = max(0, line.minY - sel.maxY, sel.minY - line.maxY)
        return Distance(gap: hypot(dx, dy), centers: hypot(line.midX - sel.midX, line.midY - sel.midY))
    }

    private struct Distance: Comparable {
        var gap: CGFloat, centers: CGFloat
        static func < (a: Distance, b: Distance) -> Bool { a.gap != b.gap ? a.gap < b.gap : a.centers < b.centers }
    }
}
