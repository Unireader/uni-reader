import ACPModel
import Combine
import Foundation
import ImageIO
import UniCore
import UniformTypeIdentifiers
import UniStore

/// 从磁盘读一张图片，转成发给 Agent 的样子（纯 ImageIO，可在任何线程调）。
///
/// 一律按 EXIF 方向摆正、长边压到 `PageSnip.maxLongEdge`（2000 像素）——手机照片原图动辄十几 MB，
/// 按 base64 塞进一条 JSON 消息既慢又没必要，模型那边也会再压。带透明的存 PNG（JPEG 会把透明画成黑底），
/// 其余存 JPEG。HEIC / TIFF 等格式也就此转成 Agent 一定认识的格式。
enum AgentImageFile {
    static func load(_ url: URL) -> AgentImage? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return image(src, name: url.lastPathComponent,
                     note: "an image file the user attached (\"\(url.lastPathComponent)\").")
    }

    /// 剪贴板里的位图（⌘V 贴的截图 / 从预览复制的图）：走同一条摆正 + 压长边的路子转成 JPEG / PNG，
    /// 截图原生的 TIFF 是未压缩的，直接 base64 塞进消息能有几十 MB。
    static func bitmap(_ data: Data) -> AgentImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let name = L("Pasted Image")
        return image(src, name: name, note: "an image the user pasted from the clipboard.")
    }

    private static func image(_ src: CGImageSource, name: String, note: String) -> AgentImage? {
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(PageSnip.maxLongEdge),
        ] as CFDictionary)
        else { return nil }
        let alpha: Bool
        switch cg.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: alpha = false
        default: alpha = true
        }
        let type: UTType = alpha ? .png : .jpeg
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, cg, alpha ? nil : [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { return nil }
        return AgentImage(data: out as Data, mimeType: type.preferredMIMEType ?? (alpha ? "image/png" : "image/jpeg"),
                          caption: name, note: note)
    }
}

extension ISO8601DateFormatter {
    /// Agent 给的 `updatedAt` 带毫秒（`2026-09-18T10:07:12.606Z`）。
    static let agent: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}
