import UIKit

/// 选区两端的手柄。手柄由系统画（`UITextSelectionDisplayInteraction`），选区底色照旧由页面标记层画。
///
/// 那个接口只认 `UITextInput`：这里只回答「选区有哪几行」，其余一律答空——它不是输入框，也不会成为第一响应者。
/// 只有落在手柄附近的触摸归它，别处透给滚动视图。
final class SelectionHandlesView: UIView {
    /// 选区每一行的框（本视图坐标，按阅读顺序）。空 = 没有选区，手柄收起。
    var lines: [CGRect] = [] {
        didSet {
            guard oldValue != lines else { return }
            if display.isActivated == lines.isEmpty { display.isActivated = !lines.isEmpty }
            display.setNeedsSelectionUpdate()
        }
    }
    /// 拖手柄：状态、是不是起点那一头、手指位置（本视图坐标）。
    var onDrag: (UIGestureRecognizer.State, _ start: Bool, CGPoint) -> Void = { _, _, _ in }

    private lazy var display = UITextSelectionDisplayInteraction(textInput: self, delegate: self)
    private var draggingStart = false
    weak var inputDelegate: UITextInputDelegate?
    lazy var tokenizer: UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)

    override init(frame: CGRect) {
        super.init(frame: frame)
        addInteraction(display)
        display.highlightView = NoHighlightView()
        // 按下就算抓住（拖动手势要先移动一小段才开始）
        let g = UILongPressGestureRecognizer(target: self, action: #selector(dragged))
        g.minimumPressDuration = 0
        addGestureRecognizer(g)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// 系统画出来的手柄（自测用）。
    var handleViews: [UIView] { display.handleViews }

    /// 离哪一头的手柄近（22 点以内）；都不近返回 nil。
    func handle(at p: CGPoint) -> (start: Bool, distance: CGFloat)? {
        guard let a = lines.first, let b = lines.last else { return nil }
        // 圆头在起点那行的上沿、终点那行的下沿，手指常按在圆头上或竖线上：到整条竖线（含圆头）的距离
        func d(_ x: CGFloat, _ y0: CGFloat, _ y1: CGFloat) -> CGFloat { hypot(p.x - x, p.y - min(max(p.y, y0), y1)) }
        let s = d(a.minX, a.minY - 10, a.maxY), e = d(b.maxX, b.minY, b.maxY + 10)
        guard min(s, e) <= 22 else { return nil }
        return s < e ? (true, s) : (false, e)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { handle(at: point) == nil ? nil : self }

    @objc private func dragged(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: self)
        if g.state == .began { draggingStart = handle(at: p)?.start ?? false }
        onDrag(g.state, draggingStart, p)
    }
}

extension SelectionHandlesView: UITextSelectionDisplayInteractionDelegate {}

/// 选区底色由页面标记层画，这里什么都不画。
private final class NoHighlightView: UIView, UITextSelectionHighlightView {
    var selectionRects: [UITextSelectionRect] = []
}

private final class Position: UITextPosition {
    let i: Int
    init(_ i: Int) { self.i = i }
}

private final class Range: UITextRange {
    let a: Position, b: Position
    init(_ a: Int, _ b: Int) { self.a = Position(a); self.b = Position(b) }
    override var start: UITextPosition { a }
    override var end: UITextPosition { b }
    override var isEmpty: Bool { a.i == b.i }
}

private final class LineRect: UITextSelectionRect {
    private let r: CGRect, first: Bool, last: Bool
    init(_ r: CGRect, first: Bool, last: Bool) { self.r = r; self.first = first; self.last = last }
    override var rect: CGRect { r }
    override var writingDirection: NSWritingDirection { .leftToRight }
    override var containsStart: Bool { first }
    override var containsEnd: Bool { last }
    override var isVertical: Bool { false }
}

/// 位置只有两个：0 = 选区起点，1 = 终点。
extension SelectionHandlesView: UITextInput {
    private func index(_ p: UITextPosition) -> Int { (p as? Position)?.i ?? 0 }

    var selectedTextRange: UITextRange? { get { Range(0, lines.isEmpty ? 0 : 1) } set {} }
    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        lines.enumerated().map { LineRect($1, first: $0 == 0, last: $0 == lines.count - 1) }
    }
    func firstRect(for range: UITextRange) -> CGRect { lines.first ?? .zero }
    func caretRect(for position: UITextPosition) -> CGRect {
        guard let a = lines.first, let b = lines.last else { return .zero }
        return index(position) == 0 ? CGRect(x: a.minX - 1, y: a.minY, width: 2, height: a.height)
            : CGRect(x: b.maxX - 1, y: b.minY, width: 2, height: b.height)
    }

    var beginningOfDocument: UITextPosition { Position(0) }
    var endOfDocument: UITextPosition { Position(1) }
    func textRange(from a: UITextPosition, to b: UITextPosition) -> UITextRange? { Range(index(a), index(b)) }
    func position(from p: UITextPosition, offset: Int) -> UITextPosition? {
        let i = index(p) + offset
        return (0...1).contains(i) ? Position(i) : nil
    }
    func position(from p: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        position(from: p, offset: direction == .left || direction == .up ? -offset : offset)
    }
    func compare(_ a: UITextPosition, to b: UITextPosition) -> ComparisonResult {
        index(a) == index(b) ? .orderedSame : index(a) < index(b) ? .orderedAscending : .orderedDescending
    }
    func offset(from a: UITextPosition, to b: UITextPosition) -> Int { index(b) - index(a) }
    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        direction == .left || direction == .up ? range.start : range.end
    }
    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? { nil }
    func closestPosition(to point: CGPoint) -> UITextPosition? { Position(handle(at: point)?.start == false ? 1 : 0) }
    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? { closestPosition(to: point) }
    func characterRange(at point: CGPoint) -> UITextRange? { nil }
    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection { .leftToRight }
    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    // 不是输入框：没有文字，也不接受输入
    var hasText: Bool { false }
    func insertText(_ text: String) {}
    func deleteBackward() {}
    func text(in range: UITextRange) -> String? { nil }
    func replace(_ range: UITextRange, withText text: String) {}
    var markedTextRange: UITextRange? { nil }
    var markedTextStyle: [NSAttributedString.Key: Any]? { get { nil } set {} }
    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {}
    func unmarkText() {}
}
