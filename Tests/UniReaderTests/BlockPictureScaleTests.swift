import AppKit
import XCTest
@testable import UniReader
import UniCore
import UniAnim

/// 笔记里 ```anim / ```grapher 的静态图按显示它的那扇窗口的倍率出（清理方案 P0-38）：原来取 `NSScreen.main`，
/// 窗口在倍率不同的外接屏上时，图要么糊（主屏 1x、窗口在 2x 屏）要么白费内存（反过来）。
/// 倍率由宿主视图给（`NoteCustomBlocks.make(…, host:)` 取它所在窗口的 `backingScaleFactor`）。
final class BlockPictureScaleTests: XCTestCase {
    @MainActor func testAnimSnapshotFollowsTheHostScale() throws {
        let source = try XCTUnwrap(AnimText.examples.first, "写法说明里有示例")
        let size = CGSize(width: 320, height: 160)
        for s in [1.0, 2.0, 3.0] {
            let provider = AnimBlockProvider(withControls: false, scale: { CGFloat(s) })
            let img = try XCTUnwrap(provider.snapshot(source: source, size: size, appearance: NSAppearance(named: .aqua)!), "画出来了（\(s)x）")
            XCTAssertEqual(img.width, Int(size.width * CGFloat(s)), "按宿主给的 \(s) 倍出图")
        }
    }
}
