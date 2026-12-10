import AppKit
import UniCore

/// Agent 面板里的权限请求卡片（2026-12-05 从 `AgentChatNSView` 拆出，清理方案第 51 项）：标题（请求什么，会折行）+
/// 详情（等宽、最多 5 行）+ 选项按钮（「允许一次」是强调样式，不挂回车，免得打字时顺手批掉）。
/// 面板按 frame 摆它：先 `fit(width:)` 定下宽度，再取 `fittingSize` 的高度。测试 `Tests/UniReaderTests/AgentPermissionCardsTests.swift`。
///
/// 🔴 别再写 `box.contentView = stack`（2026-09-26 用户报「元素全挤在一行」）：那样 box 的内容视图走
/// autoresizing，里面的约束传不到 box 的高度上，`fittingSize` 只算出标题那一行高，详情和按钮全叠在上面。
/// 现在是内容视图用约束钉在 box 四边、stack 钉在内容视图里；标题也不用 box 自带的（只有一行、长路径被截断），改成可折行的标签。
@MainActor
final class AgentPermissionCardsView: NSStackView {
    /// 一张卡片要显示的东西（`AgentPermissionAsk` 里给人看的那几项）。
    struct Request {
        let id: UUID
        let title: String
        let detail: String
        let options: [AgentPermissionAsk.Option]
    }

    /// 点了某张卡片上的某个选项。
    var onAnswer: ((_ request: UUID, _ option: String) -> Void)?

    /// 「值变了才重建」：流式回复每来一个碎片面板就刷新一次，而卡片跟碎片无关。
    private var shownIDs: [UUID] = []
    /// 要跟着宽度改的东西：会折行的文字（换行宽度）与按钮行（放不下就竖排）。
    private var labels: [NSTextField] = []
    private var buttonRows: [(row: NSStackView, spacer: NSView)] = []
    /// 按 frame 摆的，取 `fittingSize` 前先用它把宽度定下来，否则卡片按文字一整行的宽度算高。
    private lazy var widthConstraint = widthAnchor.constraint(equalToConstant: 0)

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 8
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    var isEmpty: Bool { arrangedSubviews.isEmpty }

    func update(_ requests: [Request]) {
        let ids = requests.map(\.id)
        guard ids != shownIDs else { return }
        shownIDs = ids
        for v in arrangedSubviews { removeArrangedSubview(v); v.removeFromSuperview() }
        labels = []
        buttonRows = []
        widthConstraint.isActive = !requests.isEmpty
        for request in requests { addCard(request) }
    }

    private func addCard(_ request: Request) {
        let box = NSBox()
        box.titlePosition = .noTitle
        let title = NSTextField(wrappingLabelWithString: String(format: L("Allow “%@”?"), request.title))
        title.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .semibold)
        title.textColor = .labelColor
        var rows: [NSView] = [title]
        var cardLabels = [title]
        if !request.detail.isEmpty {
            let d = NSTextField(wrappingLabelWithString: request.detail)
            d.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            d.maximumNumberOfLines = 5
            d.isSelectable = true
            d.textColor = .labelColor
            rows.append(d)
            cardLabels.append(d)
        }
        let spacer = NSView()
        var buttons: [NSView] = [spacer]
        for o in request.options.reversed() {
            let b = ClosureButton { [weak self] in self?.onAnswer?(request.id, o.id) }
            b.title = o.name
            b.bezelStyle = .push
            if o.kind == "allow_once" { b.bezelColor = .controlAccentColor }
            buttons.append(b)
        }
        let br = NSStackView(views: buttons)
        br.spacing = 6
        rows.append(br)
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        box.contentView = content
        content.translatesAutoresizingMaskIntoConstraints = false   // 装进 box 之后再关，box 会重设它
        // 🔴 先进 stack 再激活约束（两端要有共同祖先，见 `PITFALLS.md` P-AGENT-03）
        addArrangedSubview(box)
        var cs: [NSLayoutConstraint] = [
            content.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 5),
            content.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -5),
            content.topAnchor.constraint(equalTo: box.topAnchor, constant: 5),
            content.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -5),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            box.widthAnchor.constraint(equalTo: widthAnchor),
            br.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ]
        cs += cardLabels.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) }
        // 不许压扁：卡片高度不够时宁可整块变高，也不能让标题 / 详情被压成 0 高
        for l in cardLabels { l.setContentCompressionResistancePriority(.required, for: .vertical) }
        NSLayoutConstraint.activate(cs)
        labels += cardLabels
        buttonRows.append((br, spacer))
    }

    /// 按宽度定下折行宽度与按钮排法：按钮一行放得下就靠右横排，放不下就竖排、各占满一行
    /// （选项名是 Agent 给的，长短不定；Inspector 最窄 300pt 时卡片里只剩约 250pt）。
    func fit(width: CGFloat) {
        // 先改 frame 宽再改约束：frame 也会折成约束，两者一先一后就是一次约束冲突
        frame.size.width = width
        widthConstraint.constant = width
        let inner = width - 10 - 16   // box 内容边距 5×2 + stack 边距 8×2
        for l in labels where l.preferredMaxLayoutWidth != inner { l.preferredMaxLayoutWidth = inner }
        for (row, spacer) in buttonRows {
            let buttons = row.arrangedSubviews.filter { $0 !== spacer }
            let need = buttons.reduce(0) { $0 + $1.fittingSize.width } + row.spacing * CGFloat(max(0, buttons.count - 1))
            let orientation: NSUserInterfaceLayoutOrientation = need <= inner ? .horizontal : .vertical
            guard row.orientation != orientation else { continue }
            row.orientation = orientation
            row.alignment = orientation == .vertical ? .width : .centerY
            spacer.isHidden = orientation == .vertical
        }
    }
}
