#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件（docs/IOS-PLAN.md §3）
#endif

/// 阅读区 / 参考窗 / 草稿纸共用的纸色与空隙色（清理方案第 78 项 / T15，原来三处各写一份同样的数）。
/// 夜间模式下空隙不能用系统底色（会露出一块亮的），纸是深灰（页图本身由渲染引擎反色）。
enum ReaderPalette {
    /// 页图还没出来时纸的颜色。
    static func paper(night: Bool) -> CGColor { night ? CGColor(gray: 0.10, alpha: 1) : CGColor(gray: 1, alpha: 1) }
    /// 页与页之间 / 未实化区域 / 草稿纸顶条的底色。
    static func void(night: Bool) -> NSColor { night ? NSColor(white: 0.06, alpha: 1) : .windowBackgroundColor }
}
