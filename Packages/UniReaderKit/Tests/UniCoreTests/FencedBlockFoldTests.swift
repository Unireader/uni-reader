import Foundation
import Testing
@testable import UniCore

/// ```grapher / ```anim 块的折叠状态（`FencedBlockFold`）：默认展开、记住收起的、存视角不丢状态、有上限。
@Suite struct FencedBlockFoldTests {
    private func fresh(limit: Int = 2000) -> (FencedBlockFold, UserDefaults) {
        let name = "FencedBlockFoldTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return (FencedBlockFold(defaults: d, limit: limit), d)
    }

    @Test func expandedUntilCollapsedAndRemembered() {
        let (fold, d) = fresh()
        let src = "plane\npolar C: 1 - cos(theta)"
        #expect(!fold.isCollapsed(language: "grapher", source: src), "默认展开")
        fold.setCollapsed(true, language: "grapher", source: src)
        #expect(fold.isCollapsed(language: "grapher", source: src))
        #expect(FencedBlockFold(defaults: d).isCollapsed(language: "grapher", source: src), "换个实例（重开笔记）还记得")
        fold.setCollapsed(false, language: "grapher", source: src)
        #expect(!fold.isCollapsed(language: "grapher", source: src), "展开后不再记")
        #expect((d.stringArray(forKey: FencedBlockFold.storageKey) ?? []).isEmpty, "只记收起的")
    }

    @Test func savingTheViewKeepsTheState() {
        let (fold, _) = fresh()
        let before = "space\nparam s = 0.8 [-2, 2]\nview: azimuth=30 elevation=30\nsurface S: x^2+y^2"
        let after = "space\nparam s = 1.25 [-2, 2]\nview: azimuth=-25 elevation=11.7\nsurface S: x^2+y^2"
        fold.setCollapsed(true, language: "grapher", source: before)
        #expect(fold.isCollapsed(language: "grapher", source: after), "「保存视角」只改 view: / param 行，状态不丢")
        #expect(!fold.isCollapsed(language: "grapher", source: "space\nsurface S: x^2-y^2"), "图层变了算另一块")
        #expect(fold.isCollapsed(language: "GRAPHER", source: "  space\n\nsurface S: x^2+y^2  \n"), "大小写、首尾空白、空行不算变")
    }

    @Test func languagesAreSeparate() {
        let (fold, _) = fresh()
        fold.setCollapsed(true, language: "anim", source: "array A = 3 1 2\nparam x")
        #expect(!fold.isCollapsed(language: "grapher", source: "array A = 3 1 2\nparam x"), "同样文字不同语言是两块")
        #expect(fold.isCollapsed(language: "anim", source: "array A = 3 1 2\nparam x"), "anim 块的 param 行照常算进文字")
        #expect(!fold.isCollapsed(language: "anim", source: "array A = 3 1 2"), "anim 不去 param 行")
    }

    @Test func oldestCollapsedIsDroppedOverTheLimit() {
        let (fold, _) = fresh(limit: 3)
        for i in 0..<4 { fold.setCollapsed(true, language: "anim", source: "block \(i)") }
        #expect(!fold.isCollapsed(language: "anim", source: "block 0"), "超了丢最早收起的")
        #expect((1..<4).allSatisfy { fold.isCollapsed(language: "anim", source: "block \($0)") })
        fold.setCollapsed(true, language: "anim", source: "block 1")
        fold.setCollapsed(true, language: "anim", source: "block 4")
        #expect(fold.isCollapsed(language: "anim", source: "block 1"), "再收起一次算最新的")
        #expect(!fold.isCollapsed(language: "anim", source: "block 2"))
    }
}
