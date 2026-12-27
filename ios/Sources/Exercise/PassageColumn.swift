import UIKit

/// 宽屏上文章单独占左边一栏（阅读理解、完形填空）：自己滚，换同一篇的下一道题时停在原处。
final class PassageColumn: UIScrollView {
    private let stack = UIStackView()

    /// 够宽才并排：窄了两边都放不下几个字。
    static let minWidth: CGFloat = 720

    init() {
        super.init(frame: .zero)
        alwaysBounceVertical = true
        stack.axis = .vertical
        stack.spacing = 14
        for v in [self, stack] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor, constant: -28),
            stack.leadingAnchor.constraint(equalTo: frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: frameLayoutGuide.trailingAnchor, constant: -20),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    func take(_ views: [UIView]) { views.forEach(stack.addArrangedSubview) }

    func toTop() { contentOffset.y = -adjustedContentInset.top }
}
