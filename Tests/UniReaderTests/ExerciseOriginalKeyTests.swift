import XCTest
@testable import UniReader

/// 看原题的缓存键要带上扫描页对齐（清理方案 P0-13）：原来键只有「页 + 框」，开关对齐之后练习页的原题图还是旧的
/// （注释说「对齐变了页图本来就跟着换」——那只对阅读区按 `displayKey` 的缓存成立）。
final class ExerciseOriginalKeyTests: XCTestCase {
    private let a = PageAlign(rot: 0.012, dx: 3, dy: -2, sw: 600, sh: 800, w: 590)
    private let b = PageAlign(rot: -0.004, dx: 1, dy: 0, sw: 600, sh: 800, w: 590)

    private func key(_ align: PageAlign?, region: [Double]? = [0.1, 0.2, 0.5, 0.3]) -> String {
        ExerciseImageSource(path: "/书/王道.pdf", slices: [ExerciseSlice(page: 11, region: region, align: align),
                                                         ExerciseSlice(page: 12, region: nil, align: align)]).cacheKey
    }

    func testAlignmentIsPartOfTheKey() {
        XCTAssertNotEqual(key(nil), key(a), "开了对齐：键变")
        XCTAssertNotEqual(key(a), key(b), "对齐参数重测过：键变")
        XCTAssertEqual(key(a), key(a), "同样的参数：键不变（缓存还能命中）")
        XCTAssertNotEqual(key(a), key(a, region: [0.1, 0.2, 0.5, 0.4]), "框变了：键变（原来就有）")
    }

    /// 原题图严格按框裁（`EXERCISE-PLAN.md §30.1` 清单 203，原写「待用户实测」）：框正好圈住页上一块黑色矩形，出的图宽高比 = 框的宽高比、
    /// 四角都是黑的——以前四周各放 1.5% 页宽，图会多出一圈白边。
    func testOriginalCropIsExactlyTheRegion() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("p.pdf")
        var box = CGRect(x: 0, y: 0, width: 600, height: 800)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(box)
        // 框 (0.25, 0.25, 0.5, 0.25)，左上原点 → PDF 坐标（左下原点）里 y = 800 − (0.25 + 0.25) × 800
        ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(x: 150, y: 400, width: 300, height: 200))
        ctx.endPDFPage(); ctx.closePDF()

        let src = ExerciseImageSource(path: url.path, slices: [ExerciseSlice(page: 0, region: [0.25, 0.25, 0.5, 0.25], align: nil)])
        let out = try XCTUnwrap(ExerciseOriginal.jpegSized(src, pixelWidth: 600))
        XCTAssertEqual(Double(out.width) / Double(out.height), 1.5, accuracy: 0.02, "宽高比 = 框的 300 : 200（多一圈边会变成约 1.42）")
        let rep = try XCTUnwrap(NSBitmapImageRep(data: out.data))
        for (x, y) in [(2, 2), (rep.pixelsWide - 3, 2), (2, rep.pixelsHigh - 3), (rep.pixelsWide - 3, rep.pixelsHigh - 3)] {
            let c = try XCTUnwrap(rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceGray))
            XCTAssertLessThan(c.whiteComponent, 0.25, "角上 (\(x), \(y)) 是框里的黑色，不是框外的白边")
        }
    }
}
