import UIKit
import UniCore

// 笔与橡皮的调整面板。改动当场生效，没有「保存」。

/// 一行：左边名字、中间滑杆、右边读数。
private final class SliderCell: UITableViewCell {
    init(title: String, value: Double, range: ClosedRange<Double>, text: @escaping (Double) -> String, change: @escaping (Double) -> Void) {
        super.init(style: .default, reuseIdentifier: nil)
        selectionStyle = .none
        let name = UILabel(), read = UILabel(), slider = UISlider()
        name.text = title
        name.font = .preferredFont(forTextStyle: .body)
        read.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        read.text = text(value)
        read.textAlignment = .right
        slider.minimumValue = Float(range.lowerBound)
        slider.maximumValue = Float(range.upperBound)
        slider.value = Float(value)
        slider.accessibilityLabel = title
        slider.addAction(UIAction { [weak slider, weak read] _ in
            guard let slider else { return }
            read?.text = text(Double(slider.value))
            change(Double(slider.value))
        }, for: .valueChanged)
        name.setContentHuggingPriority(.required, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [name, slider, read])
        stack.spacing = 12
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let m = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            read.widthAnchor.constraint(equalToConstant: 48),
            stack.leadingAnchor.constraint(equalTo: m.leadingAnchor), stack.trailingAnchor.constraint(equalTo: m.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor), stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            stack.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }
}

/// 一行放一个控件（分段控件）。
private func controlCell(_ v: UIView) -> UITableViewCell {
    let c = UITableViewCell()
    c.selectionStyle = .none
    v.translatesAutoresizingMaskIntoConstraints = false
    c.contentView.addSubview(v)
    let m = c.contentView.layoutMarginsGuide
    NSLayoutConstraint.activate([
        v.leadingAnchor.constraint(equalTo: m.leadingAnchor), v.trailingAnchor.constraint(equalTo: m.trailingAnchor),
        v.topAnchor.constraint(equalTo: c.contentView.topAnchor, constant: 8), v.bottomAnchor.constraint(equalTo: c.contentView.bottomAnchor, constant: -8),
    ])
    return c
}

/// 固定几行的小面板。iPad 上是气泡，手机上是底部面板。
@MainActor
class ToolPanelController: UITableViewController {
    var cells: [UITableViewCell] = [] { didSet { tableView.reloadData() } }

    init(title: String) {
        super.init(style: .insetGrouped)
        self.title = title
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        preferredContentSize = CGSize(width: 340, height: 280)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { cells.count }
    override func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell { cells[ip.row] }
}

/// 一支笔：颜色（带透明度）、粗细、笔头。
final class PenEditorViewController: ToolPanelController {
    private var pen: PenPreset { didSet { onChange(pen) } }
    private let onChange: (PenPreset) -> Void
    private let onDelete: (() -> Void)?
    private let deleteCell = UITableViewCell()

    init(pen: PenPreset, onChange: @escaping (PenPreset) -> Void, onDelete: (() -> Void)?) {
        self.pen = pen
        self.onChange = onChange
        self.onDelete = onDelete
        super.init(title: L("Pen"))

        let color = UITableViewCell()
        color.selectionStyle = .none
        var c = color.defaultContentConfiguration()
        c.text = L("Color")
        color.contentConfiguration = c
        let well = UIColorWell(frame: CGRect(x: 0, y: 0, width: 36, height: 36))
        well.supportsAlpha = true
        well.selectedColor = pen.color.nsColor
        well.accessibilityLabel = L("Color")
        well.addAction(UIAction { [weak self, weak well] _ in
            guard let ui = well?.selectedColor, let ink = InkColor(ui) else { return }
            self?.pen.color = ink
        }, for: .valueChanged)
        color.accessoryView = well

        let width = SliderCell(title: L("Width"), value: pen.width, range: 2...40, text: { "\(Int($0))" }) { [weak self] in
            self?.pen.width = ($0 * 100).rounded() / 100   // 收到两位小数，免得存进库里一长串
        }

        let kinds = UISegmentedControl(items: PenBrushType.allCases.map { t -> Any in
            let img = UIImage(systemName: t.systemImage) ?? UIImage()
            img.accessibilityLabel = t.label
            return img
        })
        kinds.selectedSegmentIndex = PenBrushType.allCases.firstIndex(of: pen.type) ?? 0
        kinds.addAction(UIAction { [weak self, weak kinds] _ in
            guard let i = kinds?.selectedSegmentIndex, PenBrushType.allCases.indices.contains(i) else { return }
            self?.pen.type = PenBrushType.allCases[i]
        }, for: .valueChanged)

        cells = [color, width, controlCell(kinds)]
        if onDelete != nil {
            var d = deleteCell.defaultContentConfiguration()
            d.text = L("Delete")
            d.textProperties.color = .systemRed
            deleteCell.contentConfiguration = d
            cells.append(deleteCell)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        t.deselectRow(at: ip, animated: true)
        guard cells[ip.row] === deleteCell else { return }
        dismiss(animated: true)
        onDelete?()
    }
}

/// 橡皮：整笔 / 局部、大小（直径占页宽的百分比，同 Mac 的读数）。
final class EraserEditorViewController: ToolPanelController {
    init() {
        super.init(title: L("Eraser"))
        let modes = UISegmentedControl(items: EraserMode.allCases.map(\.label))
        modes.selectedSegmentIndex = EraserMode.allCases.firstIndex(of: InkPrefs.eraserMode) ?? 0
        modes.addAction(UIAction { [weak modes] _ in
            guard let i = modes?.selectedSegmentIndex, EraserMode.allCases.indices.contains(i) else { return }
            InkPrefs.eraserMode = EraserMode.allCases[i]
        }, for: .valueChanged)
        cells = [
            controlCell(modes),
            SliderCell(title: L("Width"), value: InkPrefs.eraserRadius, range: InkPrefs.eraserRange,
                       text: { "\(Int(($0 * 200).rounded()))%" }) { InkPrefs.eraserRadius = $0 },
        ]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }
}

extension InkColor {
    /// 系统选色器给的颜色 → sRGB 墨色（广色域的收进 sRGB，和 Mac 一样）。
    init?(_ c: UIColor) {
        guard let s = CGColorSpace(name: CGColorSpace.sRGB),
              let v = c.cgColor.converted(to: s, intent: .relativeColorimetric, options: nil)?.components, v.count == 4 else { return nil }
        func b(_ x: CGFloat) -> Double { (min(1, max(0, Double(x))) * 255).rounded() }
        self.init(r: b(v[0]), g: b(v[1]), b: b(v[2]), a: Double(v[3]))
    }
}
