import QuartzCore
import UIKit
import UniCore

/// 只有子视图接触摸，自己透过去。
class PassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// 盖在滚动视图上的一层：框选的虚线与手柄、选字手柄、图钉。都是固定屏幕尺寸的东西，不挡页面的手势。
/// 框选四层和 Mac 的 `ReaderOverlayView` 同名同样式（`ReaderView.styleLasso`），画法在共用的 `ReaderView+Lasso`。
final class ReaderOverlayView: PassthroughView {
    let lassoPath = QuietShapeLayer()
    let lassoHalo = QuietShapeLayer()
    let lassoBox = QuietShapeLayer()
    let lassoHandles = QuietShapeLayer()
    let selectionHandles = SelectionHandlesView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        ReaderView.styleLasso(path: lassoPath, halo: lassoHalo, box: lassoBox, handles: lassoHandles)
        for l in [lassoHalo, lassoBox, lassoHandles, lassoPath] {
            l.isHidden = true
            layer.addSublayer(l)
        }
        selectionHandles.frame = bounds
        selectionHandles.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(selectionHandles)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    static func set(_ l: CAShapeLayer, _ path: CGPath?) {
        if let path { l.path = path; l.isHidden = false } else { l.isHidden = true; l.path = nil }
    }
}
