import CoreGraphics
import Foundation
import Testing
@testable import UniCore

/// 页图缓存键（清理方案第 78 项 / T15）：字符串形式逐字等于原来拼的那一串（磁盘缓存按它命名，升级后照样命中）；
/// 按字段比、同参异色 / 亮色版、贴片判别不再靠字母反推。
@Suite struct RenderKeyTests {
    // 原来 `PageRenderEngine.baseKey` / `tileKey` 的写法，留在这里当对照
    private func oldBase(_ doc: String, _ page: Int, _ w: Int, _ night: Bool, _ e: String?) -> String {
        "\(doc)#\(page)\(e.map { "#e" + $0 } ?? "")#w\(w)#n\(night ? 1 : 0)"
    }
    private func oldTile(_ doc: String, _ page: Int, _ r: CGRect, _ s: CGFloat, _ night: Bool, _ e: String?) -> String {
        String(format: "%@#%d%@#t%.3f_%.3f_%.3f_%.3f#s%.2f#n%d", doc, page, e.map { "#e" + $0 } ?? "",
               r.minX, r.minY, r.width, r.height, s, night ? 1 : 0)
    }

    @Test func stringIsTheOldFormat() {
        for doc in ["ab12cd", "ab12cd~a1700000000"] { for e in [nil, "0f3a"] as [String?] { for night in [false, true] {
            #expect(RenderKey.base(doc: doc, page: 7, pixelWidth: 1840, night: night, enhance: e).string == oldBase(doc, 7, 1840, night, e))
            for (r, s) in [(CGRect(x: 0.125, y: 0.5, width: 0.25, height: 0.0625), 2.0), (CGRect(x: 0, y: 0.3333, width: 1, height: 0.6667), 1.5)] {
                #expect(RenderKey.tile(doc: doc, page: 3, normRect: r, scale: s, night: night, enhance: e).string == oldTile(doc, 3, r, s, night, e))
            }
        } } }
    }

    @Test func fieldsInsteadOfLetters() {
        let b = RenderKey.base(doc: "d", page: 1, pixelWidth: 900, night: true)
        let t = RenderKey.tile(doc: "d", page: 1, normRect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), scale: 2, night: false)
        #expect(!b.isTile && t.isTile && b.baseWidth == 900 && t.baseWidth == nil)
        #expect(b.flippedNight == .base(doc: "d", page: 1, pixelWidth: 900, night: false) && b.flippedNight.flippedNight == b)
        #expect(b.light == b.flippedNight && t.light == t)
        // 同一个贴片：量化精度以内算同一个键（同原来字符串的 %.3f）
        let t2 = RenderKey.tile(doc: "d", page: 1, normRect: CGRect(x: 0.0001, y: 0, width: 0.5, height: 0.5), scale: 2.0001, night: false)
        #expect(t == t2 && t.hashValue == t2.hashValue)
        #expect(t != RenderKey.tile(doc: "d", page: 1, normRect: CGRect(x: 0.01, y: 0, width: 0.5, height: 0.5), scale: 2, night: false))
        // 文档身份里有什么字母都不会被当成贴片（原来靠 `#t` 认）
        #expect(!RenderKey.base(doc: "x#t1", page: 0, pixelWidth: 10, night: false).isTile)
    }
}
