import AppKit
import Combine
import XCTest
@testable import UniReader

/// 缩略图解好了发出的是哪张图（清理方案 P0-29）：订阅者只认自己那张——原来只发「版本变了」，任何一张好了所有图片气泡都整体重排。
final class ImageThumbSignalTests: XCTestCase {
    private var files: [URL] = []
    override func tearDown() { for f in files { try? FileManager.default.removeItem(at: f) }; super.tearDown() }

    private func png(_ name: String) throws -> URL {
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("\(name)-\(UUID().uuidString).png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 30, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        files.append(url)
        return url
    }

    @MainActor func testTheSignalNamesTheImageThatWasDecoded() throws {
        let a = try png("a"), b = try png("b")
        var got: [String] = []
        let sub = ImageThumbCache.shared.loaded.sink { got.append($0) }
        defer { sub.cancel() }
        XCTAssertNil(ImageThumbCache.shared.image(url: a, maxPixel: 200), "第一次：后台去解，先返回 nil")
        let deadline = Date().addingTimeInterval(5)
        while !got.contains(a.path), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(got, [a.path], "发出的是 a 的路径，b 没动")
        XCTAssertFalse(got.contains(b.path))
        XCTAssertNotNil(ImageThumbCache.shared.image(url: a, maxPixel: 200), "解好之后同步取得到")
    }
}
