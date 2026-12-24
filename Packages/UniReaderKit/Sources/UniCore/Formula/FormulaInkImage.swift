import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 把选中的笔迹画成给模型看的图（`HANDWRITING-MATH-PLAN.md §9.2`）：白底黑笔、线宽统一（不带笔的颜色与粗细）、
/// 四周留边、长边 `maxSide` 像素。交给 Agent 和交给视觉接口用的是同一张。
public enum FormulaInkImage {
    /// 出图的长边（像素）。再大对识别没有帮助，只会让请求变大。
    public static let maxSide: CGFloat = 1024
    /// 四周留的边（像素）。
    public static let padding: CGFloat = 40
    /// 内容最多放大几倍：只选了一个点或很小一块时别糊成一团。
    static let maxUpscale: CGFloat = 8

    /// 页内笔迹（点是页内 0~1 归一化）：按那一页的尺寸换成实际比例再画。没有可画的点 = nil。
    public static func png(strokes: [InkStroke], pageSize: CGSize) -> Data? {
        guard pageSize.width > 0, pageSize.height > 0 else { return nil }
        return png(polylines: strokes.map { s in
            s.points.map { CGPoint(x: $0.dx * pageSize.width, y: $0.dy * pageSize.height) }
        })
    }

    /// 几条折线（同一个坐标系、y 向下，单位随意）画成 PNG。没有点 = nil。
    public static func png(polylines: [[CGPoint]]) -> Data? {
        let lines = polylines.filter { !$0.isEmpty }
        guard let first = lines.first?.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for l in lines {
            for p in l {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
        }
        let bw = maxX - minX, bh = maxY - minY
        let room = maxSide - 2 * padding
        // 内容的长边撑到 room；内容太小（一个点 / 一小划）时放大有上限
        let long = max(bw, bh)
        let scale = long > 0 ? min(room / long, maxUpscale) : maxUpscale
        let width = Int((bw * scale + 2 * padding).rounded(.up)), height = Int((bh * scale + 2 * padding).rounded(.up))
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // 位图原点在左下，笔迹的 y 向下：翻过来
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        let lineWidth = max(3, maxSide / 256)
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        func place(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - minX) * scale + padding, y: (p.y - minY) * scale + padding) }
        for l in lines {
            if l.count == 1 {   // 一个点（句点、小数点）：画成圆点
                let c = place(l[0])
                ctx.fillEllipse(in: CGRect(x: c.x - lineWidth / 2, y: c.y - lineWidth / 2, width: lineWidth, height: lineWidth))
                continue
            }
            ctx.beginPath()
            ctx.move(to: place(l[0]))
            for p in l.dropFirst() { ctx.addLine(to: place(p)) }
            ctx.strokePath()
        }
        guard let image = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, image, nil)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }
}
