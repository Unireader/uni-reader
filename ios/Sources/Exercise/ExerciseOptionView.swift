import MarkdownEngineNative
import UIKit
import UniCore

/// 选择题的一个选项：左边字母圆圈（多选是方框），右边排好版的内容，点整行就选。
final class ExerciseOptionView: UIView {
    enum Mark { case none, correct, wrong }

    let key: String
    let body: MarkdownStaticView
    private let multiple: Bool
    private let badge = UIImageView()
    private let toggle: () -> Void

    init(option: ExerciseOption, multiple: Bool, body: MarkdownStaticView, toggle: @escaping () -> Void) {
        key = option.key
        self.multiple = multiple
        self.body = body
        self.toggle = toggle
        super.init(frame: .zero)
        body.markdown = option.text.trimmedEnd
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        badge.preferredSymbolConfiguration = .init(textStyle: .title2)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        for v in [badge, body] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            badge.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            badge.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -11),
            body.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 10),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            body.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            body.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        isAccessibilityElement = true
        accessibilityLabel = "\(key), \(option.text)"
        show(selected: false, locked: false, mark: .none)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    @objc private func tapped() { toggle() }
    override func accessibilityActivate() -> Bool { toggle(); return true }

    /// `locked` = 交过了，点了不动。
    func show(selected: Bool, locked: Bool, mark: Mark) {
        let shape = multiple ? "square" : "circle"
        switch mark {
        case .correct: badge.image = UIImage(systemName: "checkmark.\(shape).fill"); badge.tintColor = .systemGreen
        case .wrong: badge.image = UIImage(systemName: "xmark.\(shape).fill"); badge.tintColor = .systemRed
        case .none:
            let letter = "\(key.lowercased()).\(shape)" + (selected ? ".fill" : "")
            badge.image = UIImage(systemName: letter) ?? UIImage(systemName: shape + (selected ? ".fill" : ""))
            badge.tintColor = selected ? .tintColor : .label
        }
        backgroundColor = switch mark {
        case .correct: .systemGreen.withAlphaComponent(0.14)
        case .wrong: .systemRed.withAlphaComponent(0.14)
        case .none: selected ? .tintColor.withAlphaComponent(0.14) : .secondarySystemBackground
        }
        var traits: UIAccessibilityTraits = locked ? .staticText : .button
        if selected { traits.insert(.selected) }
        accessibilityTraits = traits
        accessibilityValue = switch mark {
        case .correct: L("Correct")
        case .wrong: L("Wrong")
        case .none: nil
        }
    }
}

extension String {
    /// 去掉结尾的空白：高亮按「去掉结尾空白的正文」数位置（同 Mac 的 `StaticMarkdownView`）。
    var trimmedEnd: String {
        var s = Substring(self)
        while let c = s.last, c.isWhitespace { s.removeLast() }
        return String(s)
    }
}
