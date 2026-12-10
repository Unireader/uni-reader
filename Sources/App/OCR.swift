import Foundation
import UniCore
import UniStore

/// 落进 `ocr_page.payload` 的 JSON 形态（跨平台契约）：原始页点尺寸 + 归一化文本框数组。
/// 结果按 `(content_hash, page, provider)` 缓存进工作区 SQLite（`ocr_page` 表，跨平台、换机复用）；
/// 引擎选择与识别入口在 `OCRBackend`（`OCRBackend.swift`）。
struct OCRPagePayload: Codable, Equatable {
    var w: Double            // 原始页点宽
    var h: Double            // 原始页点高
    var runs: [TextRun]      // 归一化 0~1，左上原点
}

extension OCRPagePayload {
    /// 一本书在库里缓存的全部 OCR 页（某个引擎的）：读库 + 解 JSON，页号 → 行（AL B2：原来三处各写一遍）。
    /// 解不开的页跳过。一本 340 页的书约 3MB，调用方各自缓存（`DocReader.ocrBook`、`TextSearch` 一份语料读一次）。
    static func decodeAll(store: LibraryStore, contentHash: String, provider: String) -> [Int: [TextRun]] {
        guard !contentHash.isEmpty, let raw = try? store.allOCRPayloads(contentHash: contentHash, provider: provider) else { return [:] }
        let dec = JSONDecoder()
        var pages: [Int: [TextRun]] = [:]
        for (page, data) in raw {
            if let payload = try? dec.decode(OCRPagePayload.self, from: data) { pages[page] = payload.runs }
        }
        return pages
    }
}
