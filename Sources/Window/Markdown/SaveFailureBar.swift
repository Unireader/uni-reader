import AppKit
import UniCore

/// 笔记没存上时贴在窗格顶上的一条（清理方案 P0-7）：「这篇笔记没存上：原因」+「重试」。
/// 底用系统的标题栏材质（同 Agent 面板的提示条），字一律 `labelColor`（红线④）。没存上的正文一直留在编辑器里，
/// 重试成功或之后再存成功就收起。
@MainActor
final class SaveFailureBar: NSVisualEffectView {
    var onRetry: () -> Void = {}
    private let label = NSTextField(wrappingLabelWithString: "")
    private let row = NSStackView()

    init() {
        super.init(frame: .zero)
        let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .labelColor
        label.font = .preferredFont(forTextStyle: .callout)
        label.textColor = .labelColor
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let retry = ClosureButton { [weak self] in self?.onRetry() }
        retry.title = L("Retry")
        retry.bezelStyle = .push
        retry.controlSize = .small
        for v in [icon, label, retry] { row.addArrangedSubview(v) }
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        material = .headerView
        blendingMode = .withinWindow
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: line.topAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    var message: String { label.stringValue }

    func show(_ error: Error) {
        label.stringValue = String(format: L("This note hasn’t been saved: %@"), error.localizedDescription)
    }

    /// 按宽度算出的高度（原因长了会折行）。
    func height(forWidth width: CGFloat) -> CGFloat {
        label.preferredMaxLayoutWidth = max(80, width - 12 * 2 - 8 * 2 - 20 - 70)
        return ceil(row.fittingSize.height) + 1
    }
}
