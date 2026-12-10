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

    /// 跨页题的原题图上下拼（`EXERCISE-PLAN.md` 清单 110，原写「待用户实测」）：两页各框一块同样宽的，按同一个倍率渲（字一样大）、
    /// 第一块在上、中间一条浅灰分隔、总高 = 两块高 + 分隔。第 1 页框里是黑块、第 2 页框里是中灰块，靠颜色认上下。
    func testCrossPageOriginalStacksTwoSlicesAtTheSameScale() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stack-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("p.pdf")
        var box = CGRect(x: 0, y: 0, width: 600, height: 800)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for gray in [0.0, 0.5] {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(box)
            ctx.setFillColor(CGColor(gray: gray, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
            ctx.endPDFPage()
        }
        ctx.closePDF()
        // 第 1 页框 600×200（宽 1、高 0.25），第 2 页框 600×100（宽 1、高 0.125）：同宽 → 同倍率
        let src = ExerciseImageSource(path: url.path, slices: [ExerciseSlice(page: 0, region: [0, 0.5, 1, 0.25], align: nil),
                                                              ExerciseSlice(page: 1, region: [0, 0, 1, 0.125], align: nil)])
        let out = try XCTUnwrap(ExerciseOriginal.jpegSized(src, pixelWidth: 600))
        XCTAssertEqual(out.width, 600)
        XCTAssertEqual(out.height, 200 + 100 + 8, accuracy: 2, "总高 = 两块按同一倍率的高 + 8 像素分隔（\(out.height)）")
        let rep = try XCTUnwrap(NSBitmapImageRep(data: out.data))
        func gray(_ y: Int) -> CGFloat { rep.colorAt(x: 300, y: y)?.usingColorSpace(.deviceGray)?.whiteComponent ?? -1 }
        XCTAssertLessThan(gray(100), 0.15, "上面是第 1 页那块（黑）")
        XCTAssertEqual(gray(204), 0.85, accuracy: 0.06, "中间一条浅灰分隔")
        let lower = gray(260)   // PDF 里 50% 灰经色彩空间换算后读回来不是正好 0.5，只要明显介于黑白之间
        XCTAssertTrue(lower > 0.3 && lower < 0.75, "下面是第 2 页那块（中灰，读回 \(lower)）")
    }
}
