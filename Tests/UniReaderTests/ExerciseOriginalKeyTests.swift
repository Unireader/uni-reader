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
}
