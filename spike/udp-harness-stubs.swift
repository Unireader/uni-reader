// udp-client-test.js 的 LANServer 依赖桩（仅 harness 编译用，勿进 App target）：
// 真实 Pairing/NetInfo 依赖 AppKit/Bundle 资源，spike 里换成确定性最小实现。
import CryptoKit
import Foundation

enum Pairing {
    static func makeToken() -> String { "testtoken" }   // 确定性 token，node 端写死同款
    // 真实实现存 UserDefaults（面板可「重置配对码」）；harness 里要的是确定性，不落盘。
    static func persistentToken() -> String { makeToken() }
    static func resetToken() -> String { makeToken() }
    /// Bonjour TXT `tk`：与真实现同一算法（`Pairing.fingerprint`，跨端向量见界面测试 `PairingFingerprintTests`）。
    static func fingerprint(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
    }
}

final class NetWatch {
    static let shared = NetWatch()
    func host(preferring preferred: String? = nil) -> String { "127.0.0.1" }
}

/// 页图编码参数的最小替身：LANServer 解析 `/page.png` 的 query 要用到这个类型；UDP 测试不出页图（真的 `PageRenderer`
/// 连着 PageBitmap / ScanAlign / PDFKit 一串，单文件编不进来）。
enum PageRenderer {
    enum Format {
        case jpeg(quality: CGFloat)
        case png
        var contentType: String {
            switch self {
            case .jpeg: return "image/jpeg"
            case .png: return "image/png"
            }
        }
    }
    static let defaultJPEGQuality: CGFloat = 0.85
}

