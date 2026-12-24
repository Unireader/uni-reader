import UIKit
import UniCore

/// 页面上的一枚图钉（文字批注 / 图片笔记 / 书签）。扁平的一个小圆，大小固定、不随缩放变。
final class PinButton: UIButton {
    static let side: CGFloat = 24

    convenience init(symbol: String, color: UIColor, label: String, action: @escaping (PinButton) -> Void) {
        self.init(type: .system)
        bounds = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        apply(symbol: symbol, color: color, label: label)
        addAction(UIAction { [weak self] _ in if let self { action(self) } }, for: .touchUpInside)
    }

    func apply(symbol: String, color: UIColor, label: String) {
        guard currentSymbol != symbol || backgroundColor != color || accessibilityLabel != label else { return }
        currentSymbol = symbol
        setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)), for: .normal)
        tintColor = .black   // 图钉底色都是浅色，与深浅模式无关
        backgroundColor = color
        layer.cornerRadius = Self.side / 2
        accessibilityLabel = label
    }
    private var currentSymbol = ""

    /// 看起来 24 点，按得到的范围放大到 44 点。
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: (Self.side - 44) / 2, dy: (Self.side - 44) / 2).contains(point)
    }
}

extension ReaderView {
    /// 按当前几何摆盖在页面上的东西：图钉、选字手柄、框选。
    func layoutOverlay() {
        guard didSetup else { return }
        layoutPins()
        updateSelectionHandles()
        updateLassoOverlay()
    }

    /// 图钉只有已建图层的页才有；增删只在内容变了时发生，滚动时只挪位置。
    private func layoutPins() {
        var alive = Set<UUID>()
        func place(_ id: UUID, page: Int, symbol: String, color: UIColor, label: String,
                   open: @escaping (UUID, UIView) -> Void, at: (CGSize) -> CGPoint) {
            let r = displayPageRect(page), c = at(r.size)
            alive.insert(id)
            let b: PinButton
            if let old = pins[id] {
                old.apply(symbol: symbol, color: color, label: label)
                b = old
            } else {
                b = PinButton(symbol: symbol, color: color, label: label) { open(id, $0) }
                pins[id] = b
                overlay.addSubview(b)
            }
            b.center = CGPoint(x: r.minX + c.x, y: r.minY + c.y)
        }
        for n in session.textNotes where realized.contains(n.page) {
            let t = NoteType.resolve(n.typeId, in: session.noteTypes)
            place(n.id, page: n.page, symbol: NoteType.icon(t.iconName),
                  color: n.typeId == nil ? ReaderMarkColors.noteMarker : t.nsColor, label: L("Note"),
                  open: { [weak self] in self?.onOpenNote($0, $1) }) { PinGeometry.note(n, size: $0) }
        }
        for n in session.imageNotes where realized.contains(n.page) {
            place(n.id, page: n.page, symbol: "photo", color: ReaderMarkColors.imageMarker, label: L("Image Note"),
                  open: { [weak self] in self?.onOpenImage($0, $1) }) { PinGeometry.image(n, size: $0) }
        }
        for p in session.scratchPads where realized.contains(p.anchorPage) {
            place(p.id, page: p.anchorPage, symbol: "square.and.pencil", color: ReaderMarkColors.scratchMarker, label: L("Scratchpads"),
                  open: { [weak self] id, _ in self?.onOpenPad(id) }) { CGPoint(x: p.anchorX * $0.width, y: p.anchorY * $0.height) }
        }
        // 回顾点：页左缘，同一处几枚往下错开
        var slots: [String: Int] = [:]
        for m in session.reviewMarks where realized.contains(m.page) {
            let key = PinGeometry.reviewSlotKey(page: m.page, frac: m.frac), slot = slots[key, default: 0]
            slots[key] = slot + 1
            place(m.id, page: m.page, symbol: "arrow.trianglehead.clockwise", color: ReaderMarkColors.reviewMarker, label: "\(m.tag) · \(String(format: L("Period %d"), m.period))",
                  open: { [weak self] in self?.onOpenReview($0, $1) }) {
                PinGeometry.review(frac: m.frac, slot: slot, pin: CGSize(width: PinButton.side, height: PinButton.side), size: $0)
            }
        }
        for (id, b) in pins where !alive.contains(id) {
            b.removeFromSuperview()
            pins[id] = nil
        }
    }
}
