import UIKit
import UniCore

/// 长按出来的选笔盘和它前面的进度环：都由 Mac 判定，这里照着画（`PROTOCOL.md §4.2` 的 `radial` / `pressRing`）。
/// 第 0 项在正上方，顺时针均分。
final class PadRadialView: UIView {
    private var items: [UIVisualEffectView] = []
    private let ring = CAShapeLayer()
    private static let radius: CGFloat = 92, side: CGFloat = 52

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        ring.fillColor = nil
        ring.lineWidth = 4
        ring.isHidden = true
        layer.addSublayer(ring)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    var isOpen: Bool { !items.isEmpty }

    /// `nil` = 收起。
    func showRing(at p: CGPoint?) {
        ring.removeAllAnimations()
        guard let p else { ring.isHidden = true; return }
        ring.isHidden = false
        ring.strokeColor = tintColor.resolvedColor(with: traitCollection).cgColor
        ring.path = UIBezierPath(arcCenter: p, radius: 26, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
        // 0.3 秒后才露出来（一般写字不会闪一下），1 秒填满：两端同一组常量
        ring.strokeEnd = 1
        let a = CAKeyframeAnimation(keyPath: "strokeEnd")
        a.values = [0, 0, 1]
        a.keyTimes = [0, 0.3, 1]
        a.duration = 1
        ring.add(a, forKey: "fill")
    }

    struct Item { var image: UIImage?; var label: String }

    func open(_ list: [Item], at center: CGPoint, highlight: Int) {
        showRing(at: nil)
        if items.count != list.count {
            items.forEach { $0.removeFromSuperview() }
            items = list.map { _ in
                let v = UIVisualEffectView(effect: UIGlassEffect())
                v.bounds.size = CGSize(width: Self.side, height: Self.side)
                v.cornerConfiguration = .capsule()
                let i = UIImageView(frame: v.bounds)
                i.contentMode = .center
                i.tintColor = .label
                v.contentView.addSubview(i)
                addSubview(v)
                return v
            }
        }
        // 靠边时整个盘往里挪一点，别画到屏幕外
        let r = Self.radius + Self.side / 2 + 8
        let c = CGPoint(x: min(max(center.x, r), max(r, bounds.width - r)), y: min(max(center.y, r), max(r, bounds.height - r)))
        for (i, v) in items.enumerated() {
            let a = -CGFloat.pi / 2 + 2 * .pi * CGFloat(i) / CGFloat(items.count)
            v.center = CGPoint(x: c.x + cos(a) * Self.radius, y: c.y + sin(a) * Self.radius)
            (v.contentView.subviews.first as? UIImageView)?.image = list[i].image
            let on = i == highlight, glass = UIGlassEffect()
            glass.tintColor = on ? tintColor : nil
            v.effect = glass
            v.transform = on ? CGAffineTransform(scaleX: 1.25, y: 1.25) : .identity
            v.accessibilityLabel = list[i].label
        }
    }

    func close() {
        showRing(at: nil)
        items.forEach { $0.removeFromSuperview() }
        items = []
    }
}
