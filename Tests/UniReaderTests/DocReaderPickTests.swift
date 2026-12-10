import XCTest
@testable import UniReader

/// 一页给 Agent 看哪份文字（`DocReader.pick`）：`read_pages` 的 auto 与搜索索引同一条规则（清理方案 T8 / MS G7）。
final class DocReaderPickTests: XCTestCase {
    func testOCRFirstButNotWhenItOnlyCaughtAFewChars() {
        XCTAssertEqual(DocReader.pick(ocr: "第一章 函数与极限", native: "native text")?.source, "ocr", "OCR 认出了东西：用 OCR")
        XCTAssertEqual(DocReader.pick(ocr: "页眉", native: "PDF 自带的整页文字")?.source, "native", "OCR 只有几个字：用 PDF 自带文字（同索引）")
        XCTAssertEqual(DocReader.pick(ocr: "页眉", native: "")?.text, "页眉", "PDF 没文字：退回 OCR 那几个字")
        XCTAssertEqual(DocReader.pick(ocr: nil, native: "abc")?.source, "native")
        XCTAssertNil(DocReader.pick(ocr: nil, native: ""))
        XCTAssertNil(DocReader.pick(ocr: "", native: ""))
    }
}
