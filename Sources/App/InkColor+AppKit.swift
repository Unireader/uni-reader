import AppKit
import UniCore

extension InkColor {
    /// 画到屏幕上用的颜色（sRGB，同页图的色彩空间）。
    var nsColor: NSColor { NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a) }
}
