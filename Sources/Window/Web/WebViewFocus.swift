import AppKit
import WebKit

/// 第一响应者是不是落在一个 `WKWebView` 里（网页课件、网页 AI 都是）。
///
/// 阅读区那套**单键**工具快捷键（`e` 橡皮 / `1`~`9` 选笔 / `n b v l i t`）原来只判 `firstResponder is NSText`
/// 就放行——**WKWebView 不是 NSText**，于是在内置 AI 面板里打字会被抢走（用户 2026-08-26 报）。
/// 凡是「阅读区要不要吃掉这个键」的判断，都得把 webview 这条算进去。
/// （原名 `aiWebInputHasFocus`，在阅读区的 `ReaderSupportTypes.swift` 里，清理方案 §2.3 第 10 条挪到这里改名。）
func webViewHasFocus() -> Bool {
    var view = NSApp.keyWindow?.firstResponder as? NSView
    while let current = view {
        if current is WKWebView { return true }
        view = current.superview
    }
    return false
}
