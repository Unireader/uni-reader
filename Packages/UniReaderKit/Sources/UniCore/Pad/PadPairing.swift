import CryptoKit
import Foundation

/// 平板 / 手机与 Mac 配对（`PROTOCOL.md §8`）：配对码的指纹，和二维码里那条地址。
public enum PadPairing {
    /// Mac 默认的 HTTP 端口；WebSocket 是它加一（`LANServer.defaultPorts`），UDP 端口随 `authOK` 下发。
    public static let defaultPort: UInt16 = 8770

    /// 配对码的**指纹**：SHA-256(token 的 UTF-8) 十六进制前 8 位，随 Bonjour 广播。
    /// 平板拿它比对本机存的那份配对码还对不对，「已重置、要重扫」不必等连上被 authFail 才知道。
    /// 32 bit 反推不出 128 bit 的码，广播出去不等于公开配对码。跨端向量见 `PairingFingerprintTests`（安卓 `MacDiscoveryTest` 同两条）。
    public static func fingerprint(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    public struct Target: Equatable, Sendable {
        public var host: String
        public var port: UInt16
        public var token: String
        public init(host: String, port: UInt16 = PadPairing.defaultPort, token: String) {
            self.host = host; self.port = port; self.token = token
        }
    }

    /// 二维码 / 复制来的地址 `http://<Mac>:8770/?token=<配对码>` → 连哪台、用什么码。不是这种地址 = nil。
    public static func parse(_ text: String) -> Target? {
        guard let c = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), c.scheme == "http",
              let host = c.host, !host.isEmpty, (1...65534).contains(c.port ?? Int(defaultPort)),
              let token = c.queryItems?.first(where: { $0.name == "token" })?.value, !token.isEmpty else { return nil }
        return Target(host: host, port: UInt16(c.port ?? Int(defaultPort)), token: token)
    }
}
