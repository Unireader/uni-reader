import UIKit
import UniCore

/// 出错提示与简单输入框（Mac 上同名的一份在 `Sources/Window/Alerts.swift`）。
@MainActor
enum Alerts {
    /// 一次操作没做成：把原因告诉用户。
    static func report(_ error: Error, title: String? = nil, in vc: UIViewController?) {
        if error is CancellationError { return }
        let a = UIAlertController(title: title ?? L("Something Went Wrong"), message: error.localizedDescription, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: L("OK"), style: .default))
        top(vc)?.present(a, animated: true)
    }

    /// 说一句话。
    static func tell(_ text: String, in vc: UIViewController?) {
        let a = UIAlertController(title: text, message: nil, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: L("OK"), style: .default))
        top(vc)?.present(a, animated: true)
    }

    /// 问一句话。点取消不回调。
    static func ask(_ title: String, message: String? = nil, text: String = "", placeholder: String = "",
                    keyboard: UIKeyboardType = .default, ok: String, in vc: UIViewController?, done: @escaping (String) -> Void) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        a.addTextField { f in
            f.text = text
            f.placeholder = placeholder
            f.keyboardType = keyboard
            f.clearButtonMode = .whileEditing
        }
        a.addAction(UIAlertAction(title: L("Cancel"), style: .cancel))
        a.addAction(UIAlertAction(title: ok, style: .default) { [weak a] _ in
            done((a?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        })
        top(vc)?.present(a, animated: true)
    }

    /// 要用户确认才做的事。
    static func confirm(_ title: String, message: String? = nil, ok: String, destructive: Bool = true, in vc: UIViewController?, done: @escaping () -> Void) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: L("Cancel"), style: .cancel))
        a.addAction(UIAlertAction(title: ok, style: destructive ? .destructive : .default) { _ in done() })
        top(vc)?.present(a, animated: true)
    }

    /// 已经弹着面板时从最上面那层弹。
    private static func top(_ vc: UIViewController?) -> UIViewController? {
        var t = vc
        while let p = t?.presentedViewController, !p.isBeingDismissed { t = p }
        return t
    }
}
