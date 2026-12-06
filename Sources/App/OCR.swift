import Foundation
import UniCore

/// 落进 `ocr_page.payload` 的 JSON 形态（跨平台契约）：原始页点尺寸 + 归一化文本框数组。
/// 结果按 `(content_hash, page, provider)` 缓存进工作区 SQLite（`ocr_page` 表，跨平台、换机复用）；
/// 引擎选择与识别入口在 `OCRBackend`（`OCRBackend.swift`）。
struct OCRPagePayload: Codable, Equatable {
    var w: Double            // 原始页点宽
    var h: Double            // 原始页点高
    var runs: [TextRun]      // 归一化 0~1，左上原点
}
