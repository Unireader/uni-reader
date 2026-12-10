import CoreGraphics
import Foundation

/// 一张页图在渲染缓存里的键（清理方案第 78 项 / T15，AL D5）：原来是拼起来的字符串，靠 `#t` / `#w…#n` / 尾巴的 `0`/`1`
/// 反推是贴片还是整页、是不是夜间、宽多少。现在是结构体，按字段比；`string` 仍是原来那一串（磁盘缓存的文件名按它，格式不变，
/// 升级后磁盘缓存照样命中）。
///
/// - `doc`：显示身份（`displayKey`：内容哈希，开着扫描页对齐时带 `~a<戳>`）。
/// - `enhance`：扫描页增强的参数签名（没开 = nil）。
/// - 贴片的归一化矩形与像素倍率存的是原来那串里 `%.3f` / `%.2f` 格式化出来的那几段（同一个贴片的判定与原来逐字一致）。
public struct RenderKey: Hashable, Sendable, CustomStringConvertible {
    public enum Kind: Hashable, Sendable {
        /// 整页基图，宽多少像素。
        case base(width: Int)
        /// 贴片：归一化矩形 `x_y_w_h`（各 `%.3f`）与像素倍率（`%.2f`）。
        case tile(rect: String, scale: String)
    }

    public let doc: String
    public let page: Int
    public let enhance: String?
    public let kind: Kind
    public let night: Bool

    public init(doc: String, page: Int, enhance: String? = nil, kind: Kind, night: Bool) {
        self.doc = doc; self.page = page; self.enhance = enhance; self.kind = kind; self.night = night
    }

    /// 整页基图。
    public static func base(doc: String, page: Int, pixelWidth: Int, night: Bool, enhance: String? = nil) -> RenderKey {
        RenderKey(doc: doc, page: page, enhance: enhance, kind: .base(width: pixelWidth), night: night)
    }

    /// 贴片：`normRect` 是页内归一化矩形，`scale` 是像素 / 点。
    public static func tile(doc: String, page: Int, normRect: CGRect, scale: CGFloat, night: Bool, enhance: String? = nil) -> RenderKey {
        let rect = String(format: "%.3f_%.3f_%.3f_%.3f", normRect.minX, normRect.minY, normRect.width, normRect.height)
        return RenderKey(doc: doc, page: page, enhance: enhance, kind: .tile(rect: rect, scale: String(format: "%.2f", scale)), night: night)
    }

    public var isTile: Bool { if case .tile = kind { return true } else { return false } }

    /// 整页基图的像素宽（贴片 = nil）。
    public var baseWidth: Int? { if case .base(let w) = kind { return w } else { return nil } }

    /// 同参异色（夜间反色是纯像素、自逆：缓存里有另一种颜色的那张就直接反转）。
    public var flippedNight: RenderKey { RenderKey(doc: doc, page: page, enhance: enhance, kind: kind, night: !night) }

    /// 亮色那一版（磁盘缓存只存它）。
    public var light: RenderKey { night ? flippedNight : self }

    /// 原来的字符串形式：整页 `<doc>#<页>[#e<签名>]#w<宽>#n<0/1>`、贴片 `<doc>#<页>[#e<签名>]#t<x>_<y>_<w>_<h>#s<倍率>#n<0/1>`。
    public var string: String {
        let e = enhance.map { "#e" + $0 } ?? ""
        let n = night ? 1 : 0
        switch kind {
        case .base(let w):
            return "\(doc)#\(page)\(e)#w\(w)#n\(n)"
        case .tile(let rect, let s):
            return "\(doc)#\(page)\(e)#t\(rect)#s\(s)#n\(n)"
        }
    }

    public var description: String { string }
}
