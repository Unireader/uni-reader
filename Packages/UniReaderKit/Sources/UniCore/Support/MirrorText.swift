import Foundation
import UniStore

// 离线副本建 / 合并时给人看的话（清理方案 P0-46）：Store 层（与服务器共用）只交出走到哪一步、为什么建不成，
// 文字在这里用 `L()` 拼。包测试里 `L()` 返回英文原文；中文在 App 的 `zh-Hans.lproj`（与原来写死的中文一字不差）。

extension MirrorBuilder.Step {
    /// 建副本时进度条上方那一行。
    public var text: String {
        switch self {
        case .preparing: L("Preparing…")
        case .copyingLibrary: L("Copying the library…")
        case .copyingFiles: L("Copying files…")
        case .copyingImages: L("Copying images…")
        case .writingBaseline: L("Writing the sync baseline…")
        case .done: L("Done")
        }
    }
}

extension MirrorApply.Step {
    /// 合并时进度条上方那一行。
    public var text: String {
        switch self {
        case .backingUp: L("Backing up the library on the drive…")
        case .writingSource: L("Writing to the drive…")
        case .writingMirror: L("Writing to this Mac…")
        case .fillingFiles: L("Filling in files…")
        case .fillingOCR: L("Filling in text recognition results…")
        case .fillingImages: L("Filling in images…")
        case .resettingBaseline: L("Resetting the sync baseline…")
        case .done: L("Done")
        }
    }
}

extension MirrorBuilder.Failure: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .destinationExists(let name):
            String(format: L("There’s already “%@” at this location. Choose another name."), name)
        case .sourceIsMirror:
            L("This is already an offline copy; you can’t make a copy of it.")
        case .notEnoughSpace(let need, let free):
            String(format: L("Not enough space: %@ needed, %@ available."),
                   ByteCountFormatter.string(fromByteCount: need, countStyle: .file),
                   ByteCountFormatter.string(fromByteCount: free, countStyle: .file))
        }
    }
}
