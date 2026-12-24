#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件（docs/IOS-PLAN.md §3）
#endif
import Combine

/// 夜间模式：全 App 一个偏好（各阅读区 / 参考窗 / 草稿纸自己听 `NightMode.changes` 换图）。
/// 键、读、切换、跟随系统都在这里（清理方案 T9 / WC B2：原来 `"nightMode"` 字面量 11 处、切换写了两份）。
@MainActor
enum NightMode {
    static let key = "nightMode"
    /// 「跟随系统深色模式」开关。
    static let autoKey = "autoNightMode"

    nonisolated static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    static func toggle() { UserDefaults.standard.set(!isOn, forKey: key) }

    /// 开着「跟随系统」时按 App 当前外观对齐一次（外观变了 / 激活时调）。
    static func followSystemIfAsked() {
        let d = UserDefaults.standard
        guard d.bool(forKey: autoKey) else { return }
#if os(macOS)
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
#else
        let dark = UITraitCollection.current.userInterfaceStyle == .dark
#endif
        if d.bool(forKey: key) != dark { d.set(dark, forKey: key) }
    }

    /// 开关变了（菜单、工具栏、跟随系统、设置窗写的都算）。
    static var changes: AnyPublisher<Void, Never> { Prefs.changes(key) }
}
