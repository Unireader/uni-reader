import UIKit

// 和 Mac 共用的几个绘图文件（`Sources/Reader/PageMarksLayer.swift` 等）里写的是 AppKit 的颜色 / 字体名。
// 两边的用法一致，只有名字和个别构造方法不同，在这里对上，共用文件就不必每一处都分平台写。

typealias NSColor = UIColor
typealias NSFont = UIFont

extension UIColor {
    convenience init(srgbRed r: CGFloat, green g: CGFloat, blue b: CGFloat, alpha a: CGFloat) {
        self.init(red: r, green: g, blue: b, alpha: a)   // iOS 的 RGB 颜色本来就是（扩展）sRGB
    }
}

extension UIColor {
    static var labelColor: UIColor { .label }
    static var secondaryLabelColor: UIColor { .secondaryLabel }
    /// 强调色（选区铺色用）。
    static var controlAccentColor: UIColor { .tintColor }
    /// 页与页之间的底色。
    static var windowBackgroundColor: UIColor { .secondarySystemBackground }
}
