import AppKit
import PDFKit
import XCTest
@testable import UniReader
import UniCore

/// 旋转页出图回归（`PageBitmap.render` / `renderTile`）：PDF 页带 `/Rotate` 0 / 90 / 180 / 270 时，整页图与贴片的方向要和
/// 系统缩略图（`PDFPage.thumbnail`，PDFKit 自己处理旋转）一致。合成一页四角四种颜色（左下红、右下绿、左上蓝、右上黄），比四角。
/// （由探针 `spike/render-rotation-test.swift` 改成，2026-12-06，清理方案第 49 项：原来比的是两种候选画法，结论「draw 自带旋转 +
/// 显示尺寸换边 + 贴片平移」已落进 `PageBitmap`；现在直接测真出图。对应 `TODO.md` 遗留「旋转页没用真实旋转 PDF 验证」的出图那一半。）
final class RotatedPageRenderTests: XCTestCase {
    private func makePage(rotation: Int) throws -> PDFPage {
        try XCTUnwrap(makeDoc(rotation: rotation).page(at: 0))
    }

    private func makeDoc(rotation: Int) throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 300)
        let ctx = try XCTUnwrap(CGContext(consumer: try XCTUnwrap(CGDataConsumer(data: data as CFMutableData)), mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(box)
        let s: CGFloat = 100
        func fill(_ r: CGRect, _ c: CGColor) { ctx.setFillColor(c); ctx.fill(r) }
        fill(CGRect(x: 0, y: 0, width: s, height: s), CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        fill(CGRect(x: 400 - s, y: 0, width: s, height: s), CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        fill(CGRect(x: 0, y: 300 - s, width: s, height: s), CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        fill(CGRect(x: 400 - s, y: 300 - s, width: s, height: s), CGColor(red: 1, green: 1, blue: 0, alpha: 1))
        ctx.endPDFPage(); ctx.closePDF()
        let doc = try XCTUnwrap(PDFDocument(data: data as Data))
        try XCTUnwrap(doc.page(at: 0)).rotation = rotation
        return doc
    }

    /// 图四角（内缩 12%）的颜色名：[左上, 右上, 左下, 右下]（位图视觉方位）。
    private func corners(_ img: CGImage) -> [String] {
        let w = img.width, h = img.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        func name(_ x: Int, _ y: Int) -> String {
            let i = (y * w + x) * 4
            let (r, g, b) = (buf[i], buf[i + 1], buf[i + 2])
            func hi(_ v: UInt8) -> Bool { v > 180 }
            func lo(_ v: UInt8) -> Bool { v < 80 }
            if hi(r) && lo(g) && lo(b) { return "红" }
            if lo(r) && hi(g) && lo(b) { return "绿" }
            if lo(r) && lo(g) && hi(b) { return "蓝" }
            if hi(r) && hi(g) && lo(b) { return "黄" }
            if hi(r) && hi(g) && hi(b) { return "白" }
            return "?(\(r),\(g),\(b))"
        }
        let dx = Int(Double(w) * 0.12), dy = Int(Double(h) * 0.12)
        return [name(dx, dy), name(w - dx, dy), name(dx, h - dy), name(w - dx, h - dy)]
    }

    func testRotatedPagesRenderTheSameWayAsPDFKit() throws {
        for rot in [0, 90, 180, 270] {
            let page = try makePage(rotation: rot)
            let disp = PageBitmap.displaySize(page, align: nil)
            XCTAssertEqual(rot % 180 == 0, disp.width > disp.height, "rot=\(rot)：显示尺寸按旋转换边（\(disp)）")
            let thumb = page.thumbnail(of: CGSize(width: 200, height: (disp.height * 200 / disp.width).rounded()), for: .mediaBox)
            let expect = corners(try XCTUnwrap(thumb.cgImage(forProposedRect: nil, context: nil, hints: nil)))
            XCTAssertFalse(expect.contains { $0.hasPrefix("?") }, "rot=\(rot)：基准取色认得出（\(expect)）")

            let full = try XCTUnwrap(PageBitmap.render(page: page, pixelWidth: 200, align: nil))
            XCTAssertEqual(corners(full), expect, "rot=\(rot)：整页图四角与 PDFKit 缩略图一致")

            let tl = try XCTUnwrap(PageBitmap.renderTile(page: page, subRect: CGRect(x: 0, y: 0, width: disp.width / 2, height: disp.height / 2),
                                                         scale: 1, align: nil))
            let br = try XCTUnwrap(PageBitmap.renderTile(page: page, subRect: CGRect(x: disp.width / 2, y: disp.height / 2,
                                                                                    width: disp.width / 2, height: disp.height / 2),
                                                         scale: 1, align: nil))
            XCTAssertEqual(corners(tl)[0], expect[0], "rot=\(rot)：左上 1/4 贴片的左上角 = 整页左上角")
            XCTAssertEqual(corners(br)[3], expect[3], "rot=\(rot)：右下 1/4 贴片的右下角 = 整页右下角")
        }
    }

    /// P0-25：平板 `layout`、长按判定、粘贴折算用的页尺寸（`DocSession.pageSize` / `pageAspect`）按旋转换边。
    /// 原来 `AppModel` 里三处手写 `bounds(for: effectiveBox)`，旋转 90° 的页在平板上宽高对调。
    @MainActor func testSessionPageSizeFollowsRotation() throws {
        for rot in [0, 90, 180, 270] {
            let s = DocSession()
            s.pdf = try makeDoc(rotation: rot)
            let size = try XCTUnwrap(s.pageSize(0))
            XCTAssertEqual(size, rot % 180 == 0 ? CGSize(width: 400, height: 300) : CGSize(width: 300, height: 400), "rot=\(rot)")
            XCTAssertEqual(s.pageAspect(0), Double(size.height / size.width), accuracy: 1e-9)
            XCTAssertNil(s.pageSize(1), "没有这一页")
            XCTAssertEqual(s.pageAspect(1), PageAspect.fallback, "拿不到按 A4")
        }
    }
}
