import Foundation
import UniCore

/// 手写公式识别的设置（设置 › Agent ›「手写公式识别」，`HANDWRITING-MATH-PLAN.md §9`）：用户自己填的、支持图片输入的对话接口
/// （OpenAI 兼容的 `…/chat/completions`）。地址与模型名存偏好设置，密钥存钥匙串（同语义搜索的接口，`SemanticSearchSettings`）。
enum FormulaRecognitionSettings {
    static let urlKey = "formulaVisionURL"
    static let modelKey = "formulaVisionModel"
    static let keychainAccount = "formulaVisionKey"

    private static func trimmed(_ key: String) -> String {
        (UserDefaults.standard.string(forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 接口的密钥（本体在钥匙串；设置页经这里读写）。空串 = 删掉。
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
    /// 测试用：不为 nil 时密钥只用这里的（不碰钥匙串——测试副本的钥匙串是用户真的那个）。
    nonisolated(unsafe) static var selfTestAPIKey: String?
#endif

    /// 配好了的接口：地址和模型名都填了才算（密钥可以空——本机起的服务不要密钥）。没配好 = nil。
    static func client() -> FormulaVision? {
        let url = trimmed(urlKey), model = trimmed(modelKey)
        guard !url.isEmpty, !model.isEmpty else { return nil }
        return FormulaVision(baseURL: url, model: model, apiKey: apiKey)
    }

    /// 识别没做成时给用户看的一句话。
    static func message(for error: Error) -> String {
        switch error as? FormulaVision.Failure {
        case .badAddress?: return L("The service address isn’t a valid http(s) address.")
        case .http(let code, let said)?:
            return said.isEmpty ? String(format: L("The service answered with an error (%d)."), code)
                                : String(format: L("The service answered with an error (%d): %@"), code, said)
        case .unexpectedAnswer?: return L("The service’s answer couldn’t be read.")
        case .empty?: return L("The service gave no result.")
        case nil: return error.localizedDescription
        }
    }
}
