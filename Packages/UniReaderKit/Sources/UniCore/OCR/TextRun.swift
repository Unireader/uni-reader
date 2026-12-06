import CoreGraphics
import Foundation

/// 页面文本层的统一「货币」：一段文本 + 归一化包围盒（0~1，左上原点，与 `PageLayout`/`InkStroke` 同约定）。
/// **文字选择 / 搜索 / 复制 都只消费它**，不关心文本来自原生 PDF 还是 OCR。
/// （2026-12-06 从 App 的 `PageText.swift` 挪进 `UniCore`，清理方案 §2.3 第 4 条；同文件里只有注释提到、
/// 没有实现的 `PageTextLayer` / `PageTextProvider` / `NativePDFTextProvider` 骨架删掉，决策 12。）
public struct TextRun: Equatable, Codable {
    public var text: String
    public var x: Double, y: Double, w: Double, h: Double   // 归一化 0~1，左上原点
    /// 行内**字符边界**：行框内比例 0~1，单调不减，`count == text.count + 1`，首 0 末 1。
    /// 来源是 OCR 的单字框（PP-OCRv6 `returnWordBox`，见 `OCRTextSelect.boundsFromWordBoxes`）。
    /// `nil` = 这一行没有实测字位（老缓存/原生文本层），选择回落 `OCRTextSelect` 的等宽权重近似。
    /// 可选字段，老 payload 缺这个键即解成 nil，无需迁移。
    public var chars: [Double]?
    public var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }

    public init(text: String, x: Double, y: Double, w: Double, h: Double, chars: [Double]? = nil) {
        self.text = text; self.x = x; self.y = y; self.w = w; self.h = h; self.chars = chars
    }
}
