import Foundation
import UniCore

/// 语义搜索的设置（设置 › Agent › 搜索，`SEARCH-PLAN.md §7`）。单独一个文件：`Embedding.swift` 不碰 MLX，
/// `Packages/UniReaderKit/Tests/UniCoreTests/SearchTests.swift` 直接编它。
enum SemanticSearchSettings {
    static let enabledKey = "searchSemanticEnabled"
    static let providerKey = "searchEmbeddingProvider"   // `Provider.rawValue`（老的 "system" 当 local）

    /// 向量从哪来（AM D.9：原来是散在设置页和这里的裸字符串）。🔴 `rawValue` 存在偏好里，只加不改。
    enum Provider: String, CaseIterable {
        case local, openai
        static let `default` = Provider.local
    }
    static let urlKey = "searchEmbeddingURL"
    static let modelKey = "searchEmbeddingModel"
    static let keychainAccount = "searchEmbeddingKey"
    static let defaultURL = "https://api.siliconflow.cn/v1"
    static let defaultModel = "BAAI/bge-m3"

    /// 本机模型常驻内存（不按闲置卸载）；默认关。
    static let keepModelLoadedKey = "searchModelKeepLoaded"
    /// 本机模型闲置多少分钟卸掉（常驻关着时用）；没设 = 2 分钟。
    static let modelIdleMinutesKey = "searchModelIdleMinutes"
    static let defaultIdleMinutes = 2
    static let idleMinuteChoices = [1, 2, 5, 10, 30, 60]

    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    static var keepModelLoaded: Bool { UserDefaults.standard.bool(forKey: keepModelLoadedKey) }
    static var modelIdleMinutes: Int {
        let m = UserDefaults.standard.integer(forKey: modelIdleMinutesKey)
        return m > 0 ? m : defaultIdleMinutes
    }
    static var provider: Provider { Provider(rawValue: UserDefaults.standard.string(forKey: providerKey) ?? "") ?? .default }

    /// 在线接口的密钥（本体在钥匙串；设置页经这里读写，AM B.9：原来视图里直接写钥匙串）。空串 = 删掉。
    static var apiKey: String {
        get {
#if DEBUG
            if let k = selfTestAPIKey { return k }
#endif
            return Keychain.read(keychainAccount) ?? ""
        }
        set {
#if DEBUG
            if selfTestAPIKey != nil { selfTestAPIKey = newValue; return }
#endif
            let t = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { Keychain.delete(keychainAccount) } else { Keychain.write(keychainAccount, t) }
        }
    }

#if DEBUG
    /// 自测用：不为 nil 时密钥只用这里的（不碰钥匙串——自测副本的钥匙串是用户真的那个，里面的密钥不能发给自测起的假接口）。
    nonisolated(unsafe) static var selfTestAPIKey: String?
#endif

    /// 开着却用不了的原因（本机模型还没下载）；能用 / 关着 = nil。MCP 回话与设置页说明用。
    static var unavailableReason: String? {
        guard enabled, provider == .local, !LocalEmbeddingModel.isInstalled else { return nil }
        return "the search model has not been downloaded yet (UniReader Settings › Agent › Search)"
    }

    /// 当前设置对应的模型；关着 / 没配好（本机模型没下载）= nil。
    static func current() -> EmbeddingProvider? {
        guard enabled else { return nil }
        if provider == .openai {
            let d = UserDefaults.standard
            let url = (d.string(forKey: urlKey)?.trimmingCharacters(in: .whitespaces)).flatMap { $0.isEmpty ? nil : $0 } ?? defaultURL
            let model = (d.string(forKey: modelKey)?.trimmingCharacters(in: .whitespaces)).flatMap { $0.isEmpty ? nil : $0 } ?? defaultModel
            return OpenAIEmbedding(baseURL: url, model: model, apiKey: apiKey)
        }
        return LocalEmbeddingModel.isInstalled ? LocalEmbedding.shared : nil
    }
}
