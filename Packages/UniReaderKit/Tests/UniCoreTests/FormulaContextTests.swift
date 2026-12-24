import CoreGraphics
import Testing
@testable import UniCore

/// 识别手写式子时带的上下文（`FormulaContext`，`HANDWRITING-MATH-PLAN.md §9.5`）：整页放得下带整页；
/// 放不下带离框选最近的那一段，连着的、不超字数。
@Suite struct FormulaContextTests {
    /// 一页 `count` 行，每行一块，第 i 行在 y = 0.05 + i × 0.03，正文是「第 i 行」加 `pad` 个字。
    private func page(_ count: Int, pad: Int = 0) -> [TextRun] {
        (0..<count).map { TextRun(text: "第\($0)行" + String(repeating: "字", count: pad), x: 0.1, y: 0.05 + Double($0) * 0.03, w: 0.6, h: 0.02) }
    }

    private func lineNumbers(_ text: String) -> [Int] {
        text.split(separator: "\n").compactMap { line in Int(line.dropFirst().prefix { $0.isNumber }) }
    }

    @Test func aPageThatFitsGoesWholeInReadingOrder() {
        // 故意打乱，同一行拆成左右两块
        let runs = [
            TextRun(text: "设 A 为三阶矩阵，", x: 0.1, y: 0.10, w: 0.3, h: 0.02),
            TextRun(text: "求 A 的特征值。", x: 0.1, y: 0.14, w: 0.3, h: 0.02),
            TextRun(text: "例 3", x: 0.1, y: 0.05, w: 0.1, h: 0.02),
            TextRun(text: "且 |A| = 2，", x: 0.45, y: 0.10, w: 0.2, h: 0.02),
        ]
        #expect(FormulaContext.pageText(runs, near: CGRect(x: 0.7, y: 0.8, width: 0.1, height: 0.1))
            == "例 3\n设 A 为三阶矩阵，且 |A| = 2，\n求 A 的特征值。")
    }

    @Test func noTextMeansNoContext() {
        #expect(FormulaContext.pageText([], near: .zero) == "")
        #expect(FormulaContext.pageText([TextRun(text: "  ", x: 0, y: 0, w: 0.1, h: 0.02)], near: .zero) == "")
        #expect(FormulaContext.pageText(page(3), near: .zero, budget: 0) == "")
    }

    @Test func aPageThatDoesNotFitGivesTheLinesAroundTheSelection() {
        let runs = page(30, pad: 16)   // 每行约 20 字，30 行放不进 200 字
        // 框选在第 20 行右边的空白处
        let sel = CGRect(x: 0.75, y: 0.05 + 20 * 0.03, width: 0.15, height: 0.02)
        let text = FormulaContext.pageText(runs, near: sel, budget: 200)
        let got = lineNumbers(text)
        #expect(text.count <= 200)
        #expect(got.contains(20), "最近的那一行在里面")
        #expect(got == Array(got.first!...got.last!), "是连着的一段：\(got)")
        #expect(got.count >= 8 && !got.contains(0) && !got.contains(29), "两头远的没带：\(got)")
        #expect(abs((20 - got.first!) - (got.last! - 20)) <= 1, "上下差不多各一半：\(got)")
    }

    @Test func atTheEdgeOfThePageTheWindowGrowsTheOtherWay() {
        let runs = page(30, pad: 16)
        let top = FormulaContext.pageText(runs, near: CGRect(x: 0.2, y: 0.0, width: 0.2, height: 0.03), budget: 200)
        #expect(lineNumbers(top).first == 0 && lineNumbers(top).count >= 8, "框选在页顶：从第一行往下带（\(lineNumbers(top))）")
        let bottom = FormulaContext.pageText(runs, near: CGRect(x: 0.2, y: 0.97, width: 0.2, height: 0.03), budget: 200)
        #expect(lineNumbers(bottom).last == 29 && lineNumbers(bottom).count >= 8, "框选在页底：从最后一行往上带（\(lineNumbers(bottom))）")
        #expect(top.count <= 200 && bottom.count <= 200)
    }

    /// 手写压在好几行字上（空隙都是 0）：以中心最近的那一行为准。
    @Test func writingOverSeveralLinesCentersOnTheMiddleOne() {
        let runs = page(30, pad: 16)
        let sel = CGRect(x: 0.2, y: 0.05 + 9 * 0.03, width: 0.3, height: 3 * 0.03 - 0.01)   // 压着第 9、10、11 行
        let got = lineNumbers(FormulaContext.pageText(runs, near: sel, budget: 60))
        #expect(got.contains(10) && got.count <= 3, "只放得下两三行时留的是中间那行附近：\(got)")
    }

    @Test func aSingleLineLongerThanTheBudgetIsCut() {
        let runs = [TextRun(text: String(repeating: "长", count: 500), x: 0.1, y: 0.1, w: 0.8, h: 0.02),
                    TextRun(text: "别的行", x: 0.1, y: 0.5, w: 0.2, h: 0.02)]
        #expect(FormulaContext.pageText(runs, near: CGRect(x: 0.1, y: 0.12, width: 0.1, height: 0.02), budget: 100) == String(repeating: "长", count: 100))
    }
}
