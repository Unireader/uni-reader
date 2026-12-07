import CryptoKit
import Foundation

/// 笔记里 ```grapher / ```anim 块的折叠状态（`GRAPHER-BLOCK-PLAN.md §8`，用户 2026-12-07 定：默认展开、记住状态、不改正文）。
///
/// 只记**收起的**块（默认展开，没记就是展开）。块不存字符偏移（打字会挪），按「语言 + 块的文字」认：
/// grapher 块去掉 `view:` 与 `param` 行再认——这两行是读者点「保存视角」写回的，存一下视角不该把块又展开。
/// 同样文字的两块（哪怕在两篇笔记里）算同一块，一起收起展开。
/// 状态是这台机器上的界面状态：放 UserDefaults，不进工作区库、不同步；最多记 `limit` 块，超了丢最早收起的。
public struct FencedBlockFold {
    public static let storageKey = "noteBlocks.collapsed"

    private let defaults: UserDefaults
    private let key: String
    private let limit: Int

    public init(defaults: UserDefaults = .standard, key: String = FencedBlockFold.storageKey, limit: Int = 2000) {
        self.defaults = defaults
        self.key = key
        self.limit = max(1, limit)
    }

    /// 认块用的键：语言（小写）+ 规整后的文字（每行去首尾空白、去空行；grapher 再去 `view:` / `param` 行）的 SHA-256。
    public static func identity(language: String, source: String) -> String {
        let lang = language.lowercased()
        var lines = source.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if lang == "grapher" {
            lines.removeAll { $0.hasPrefix("view:") || $0.hasPrefix("param ") || $0 == "param" }
        }
        let text = lang + "\n" + lines.joined(separator: "\n")
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public func isCollapsed(language: String, source: String) -> Bool {
        stored.contains(Self.identity(language: language, source: source))
    }

    public func setCollapsed(_ collapsed: Bool, language: String, source: String) {
        let id = Self.identity(language: language, source: source)
        var list = stored.filter { $0 != id }
        if collapsed {
            list.append(id)
            if list.count > limit { list.removeFirst(list.count - limit) }
        }
        defaults.set(list, forKey: key)
    }

    private var stored: [String] { defaults.stringArray(forKey: key) ?? [] }
}
