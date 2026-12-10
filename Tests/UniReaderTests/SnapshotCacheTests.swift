import CoreGraphics
import XCTest
@testable import UniReader

/// 自定义块静态图缓存的骨架（`SnapshotCache`，清理方案 T16 / AM B.3）。
final class SnapshotCacheTests: XCTestCase {
    private func image() -> CGImage {
        let ctx = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    func testHitSkipsDrawingAndFailureIsNotCached() {
        let cache = SnapshotCache<String>(limit: 3)
        var made = 0
        let img = image()
        func get(_ k: String, fail: Bool = false) -> SnapshotPicture? {
            cache.picture(k) { made += 1; return fail ? nil : SnapshotPicture(image: img, height: 10) }
        }
        XCTAssertEqual(get("a")?.height, 10)
        XCTAssertEqual(get("a")?.height, 10)
        XCTAssertEqual(made, 1, "命中不重画")
        XCTAssertNil(get("b", fail: true))
        XCTAssertNil(get("b", fail: true))
        XCTAssertEqual(made, 3, "出图失败不缓存，下次再试")
        XCTAssertEqual(cache.count, 1)
        _ = get("c"); _ = get("d")
        XCTAssertEqual(cache.count, 3)
        _ = get("e")
        XCTAssertEqual(cache.count, 1, "满了整个清空再放这一张")
    }

    func testScale() {
        XCTAssertEqual(SnapshotCache<Int>.scale(0.5), 1)
        XCTAssertEqual(SnapshotCache<Int>.scale(2), 2)
        XCTAssertEqual(SnapshotCache<Int>.scale(1.6), 2)
    }
}
