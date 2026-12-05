import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// 内容哈希：整段内容的 SHA-256，小写十六进制。PDF 的内容指纹、图片 / 网页文件按内容寻址、笔记文件同步、服务器核对上传，
/// 全是这一个口径，只此一份（清理方案 P0-37；原来 App、服务器、网页文件、笔记同步各写了一份一模一样的）。
public enum ContentHash {
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 文件的 SHA-256：分块读，大文件不占内存。在后台队列调。
    public static func sha256Hex(fileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
