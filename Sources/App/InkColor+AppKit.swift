#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件（docs/IOS-PLAN.md §3）
#endif
import UniCore

extension InkColor {
    /// 画到屏幕上用的颜色（sRGB，同页图的色彩空间）。
    var nsColor: NSColor { NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a) }
}

extension InkLayer {
    /// 图层色板 key → 颜色（复用 `NoteType.palette`；模型层只存 key，界面换算集中于此）。
    var nsColor: NSColor {
        let rgb = NoteType.paletteRGB(colorKey)
        return NSColor(srgbRed: rgb.r / 255, green: rgb.g / 255, blue: rgb.b / 255, alpha: 1)
    }
}
