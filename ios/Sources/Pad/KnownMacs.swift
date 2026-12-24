import Foundation
import UniCore

/// 连过的 Mac：地址与名字存偏好，配对码存钥匙串。Mac 换了地址时按公告里的配对码指纹认（`PROTOCOL.md §8`）。
@MainActor
enum KnownMacs {
    struct Mac: Codable, Equatable { var host: String; var port: UInt16; var name: String; var id: String }

    private static let key = "iosKnownMacs"
    private static func account(_ id: String) -> String { "padPairing." + id }

    static var all: [Mac] {
        get { (UserDefaults.standard.data(forKey: key)).flatMap { try? JSONDecoder().decode([Mac].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    static func token(_ m: Mac) -> String? { Keychain.read(account(m.id)) }

    /// 同一个配对码 = 同一台（地址、名字更新）；最近连的排最前。
    static func remember(_ t: PadPairing.Target, name: String) {
        let id = PadPairing.fingerprint(t.token)
        all = [Mac(host: t.host, port: t.port, name: name, id: id)] + all.filter { $0.id != id && $0.host != t.host }
        Keychain.write(account(id), t.token)
    }

    static func forget(_ m: Mac) {
        all = all.filter { $0.id != m.id }
        Keychain.delete(account(m.id))
    }
}
