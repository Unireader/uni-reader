import CoreGraphics
import PDFKit
import XCTest
@testable import UniReader
import UniCore

/// Mac 阅读区磁盘页图缓存的两条纪律（2026-09-02 加）：
/// ① 键的亮 / 夜换算（磁盘只存亮色那一版，读回来当场反色）；贴片键一律不落盘；
/// ② 🔴 `PageBitmap.decode` 必须把图**重绘进自己的 mmap 缓冲**——直接用 ImageIO 那张的话，像素归 CoreGraphics 管、
///    释放不还给系统，且不进 `liveImages` 的账（2026-08-29 内存排查的病根）。判据：解出来的图计进 liveImages，释放后退回去。
/// （由 `spike/page-disk-cache-test.swift` 迁来，2026-12-06，清理方案第 49 项：原来第 ② 组要从命令行给一个 PDF，
///  不给就跳过；现在测试里现造一页。原来带的 `PadLog` 替身也不要了。）
final class PageDiskCacheTests: XCTestCase {
    func testKeysLightAndNight() {
        // 键是 `RenderKey` 结构体（清理方案第 78 项）；磁盘缓存的文件名按 `string`，格式同原来
        let base0 = PageRenderEngine.baseKey(doc: "abc123", page: 7, pixelWidth: 1600, night: false)
        let base1 = PageRenderEngine.baseKey(doc: "abc123", page: 7, pixelWidth: 1600, night: true)
        XCTAssertTrue(base0.string.hasSuffix("#n0") && base1.string.hasSuffix("#n1"), "键带夜间标志")
        XCTAssertEqual(base0.flippedNight, base1, "异色同参键互换")
        XCTAssertEqual(base1.light, base0, "夜间键 → 亮色键（磁盘只按它存）")
        XCTAssertEqual(base0.light, base0, "亮色键取自身")
        XCTAssertEqual(base1.light.string, "abc123#7#w1600#n0", "磁盘文件名用的那一串同原来")
        let tile = PageRenderEngine.tileKey(doc: "abc123", page: 7, normRect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
                                            scale: 2, night: false)
        XCTAssertTrue(tile.isTile && !base0.isTile, "贴片键可判别（贴片不落盘）")
    }

    func testDecodedImagesLiveInOurOwnBuffers() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("page-disk-cache-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var box = CGRect(x: 0, y: 0, width: 400, height: 560)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 40, y: 40, width: 200, height: 300))
        ctx.endPDFPage()
        ctx.closePDF()
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))

        let before = PageBitmap.liveImages
        let rendered = try XCTUnwrap(PageBitmap.render(page: page, pixelWidth: 800, align: nil), "渲染失败")
        XCTAssertEqual(PageBitmap.liveImages.count, before.count + 1, "渲染出的图计进 liveImages")
        let jpeg = try XCTUnwrap(PageRenderer.encode(rendered, format: .jpeg(quality: 0.85)), "编码失败")
        XCTAssertTrue(jpeg.count > 0 && jpeg.count < rendered.bytesPerRow * rendered.height / 4,
                      "JPEG 比原始位图小一个量级（\(jpeg.count / 1024)KB ← \(rendered.bytesPerRow * rendered.height / 1024)KB）")
        try {
            let mid = PageBitmap.liveImages.count
            let back = try XCTUnwrap(PageBitmap.decode(jpeg), "解码失败")
            XCTAssertTrue(back.width == rendered.width && back.height == rendered.height, "解回来尺寸一致")
            XCTAssertTrue(back.bitsPerPixel == 32 && back.bytesPerRow % 64 == 0,
                          "解回来仍是 BGRX / 行宽 64 对齐（与渲染出的图同一格式，才能混在一个缓存里）")
            XCTAssertEqual(PageBitmap.liveImages.count, mid + 1, "🔴 解码出的图计进 liveImages（走的是我们自己的 mmap 缓冲，不是 ImageIO 那张）")
        }()
        // 作用域结束 → CGImage 释放 → provider 回调 munmap + noteFree
        XCTAssertEqual(PageBitmap.liveImages.count, before.count + 1, "解码图释放后退出 liveImages")
        withExtendedLifetime(rendered) {}
    }
}
