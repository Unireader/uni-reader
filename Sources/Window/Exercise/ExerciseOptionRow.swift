import AppKit
import UniCore

/// 一个选项：单选钮 / 复选框（标题就是 A、B…）+ 选项正文（引擎渲染）+ 判完的对错标记。
/// 点整行都算点选（正文区域吞掉点击，不做划选）；判完之后正文可以划选、高亮。
@MainActor
final class ExerciseOptionRow: NSView {
    enum Mark { case none, correct, wrong }

    let key: String
    private let button: NSButton
    /// 选项正文（练习页给它挂高亮与右键菜单）。
    let body: StaticMarkdownView
    private let markView = NSImageView()
    var onToggle: () -> Void = {}
    var onHeightChange: () -> Void = {}

    var isSelected = false { didSet { button.state = isSelected ? .on : .off } }
    var isLocked = false { didSet { button.isEnabled = !isLocked } }
    var mark: Mark = .none {
        didSet {
            switch mark {
            case .none: markView.image = nil
            case .correct:
                markView.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: L("Correct"))
                markView.contentTintColor = .systemGreen
            case .wrong:
                markView.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L("Wrong"))
                markView.contentTintColor = .systemRed
            }
        }
    }

    init(key: String, text: String, multiple: Bool) {
        self.key = key
        button = multiple ? NSButton(checkboxWithTitle: key, target: nil, action: nil)
                          : NSButton(radioButtonWithTitle: key, target: nil, action: nil)
        body = StaticMarkdownView(text: text, fontSize: 15)
        super.init(frame: .zero)
        button.target = self
        button.action = #selector(clicked)
        button.font = .systemFont(ofSize: 15, weight: .semibold)
        markView.symbolConfiguration = .init(pointSize: 16, weight: .regular)
        body.onHeightChange = { [weak self] in self?.onHeightChange() }
        for v in [button, body, markView] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override var isFlipped: Bool { true }

    private static let buttonW: CGFloat = 44
    private static let markW: CGFloat = 26

    /// 按给定宽度当场量（正文先量后摆，不等按旧宽排完再回调重排）。
    func height(forWidth w: CGFloat) -> CGFloat {
        max(24, body.height(forWidth: Self.bodyWidth(w))) + 6
    }

    private static func bodyWidth(_ w: CGFloat) -> CGFloat { max(0, w - buttonW - markW) }

    override func layout() {
        super.layout()
        button.sizeToFit()
        button.frame = NSRect(x: 0, y: 3, width: Self.buttonW, height: max(18, button.frame.height))
        let bw = Self.bodyWidth(bounds.width)
        body.frame = NSRect(x: Self.buttonW, y: 3, width: bw, height: body.height(forWidth: bw))
        markView.frame = NSRect(x: bounds.width - Self.markW + 4, y: 3, width: 20, height: 20)
    }

    /// 单选钮自己接点击；其余地方（正文、空白）都归这一行。
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        guard bounds.contains(p) else { return nil }
        if button.frame.contains(p) { return button }
        // 判完了（锁住）：正文可以划选、右键高亮（`EXERCISE-PLAN.md §32`）；没判时整行都是点选
        if isLocked, body.frame.contains(p) { return super.hitTest(point) ?? self }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        guard !isLocked else { return }
        onToggle()
    }

    @objc private func clicked() {
        // 单选钮 / 复选框已经自己翻了状态；状态以上层为准，交给上层重刷
        button.state = isSelected ? .on : .off
        onToggle()
    }
}
