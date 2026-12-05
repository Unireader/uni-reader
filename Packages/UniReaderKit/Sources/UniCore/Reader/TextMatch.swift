import CoreGraphics
import Foundation

/// 一处全文搜索命中（T2）。可能跨行换行（`rects` 多个，均归一化 0~1 左上原点，页局部）；
/// `frac` = 首行顶部 y，供 `emitAnchor` 精确跳转定位。
/// `snippet` = 命中连同前后几个字的一行摘要（搜索结果浮窗列表用），`snippetHit` = 命中本身在摘要里的位置（UTF-16）。
public struct TextMatch: Identifiable, Equatable {
    public let id = UUID()
    public var page: Int
    public var rects: [CGRect]
    public var frac: Double
    public var snippet = ""
    public var snippetHit = NSRange(location: 0, length: 0)

    public init(page: Int, rects: [CGRect], frac: Double, snippet: String = "", snippetHit: NSRange = NSRange(location: 0, length: 0)) {
        self.page = page; self.rects = rects; self.frac = frac; self.snippet = snippet; self.snippetHit = snippetHit
    }
}
