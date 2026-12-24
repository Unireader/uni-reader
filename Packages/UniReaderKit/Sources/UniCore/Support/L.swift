import Foundation

/// 轻量本地化 helper —— UI 文案一律走它，禁止硬编码字符串字面量。
/// key 用英文原文本身，翻译放在各 `*.lproj/Localizable.strings`。
/// iOS 版先查它自己那张表（`ios/Sources/Resources/*.lproj/iOS.strings`：iOS 独有的文字，和共用代码里「这台 Mac」的几句换法）。
@inline(__always)
public func L(_ key: String) -> String {
#if os(iOS)
    let own = Bundle.main.localizedString(forKey: key, value: "\u{0}", table: "iOS")
    if own != "\u{0}" { return own }
#endif
    return NSLocalizedString(key, comment: "")
}
