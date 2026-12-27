import MarkdownEngineNative
import UIKit
import UniAnim
import UniCore

/// 笔记里的 ```anim 分步演示：编辑区里是能播放的视图，只读处（批注、习题……）画第 0 步的静态图。
/// 语法、套件、布局、绘制、播放都和 Mac 同一份（`UniAnim`、`Sources/Anim`），这里只有按钮和点按。
@MainActor
final class AnimBlockProvider: MDCustomBlockProvider {
    /// 编辑区带控制条；只读处不带。
    private let withControls: Bool

    static func install(engine: MDEngine, live: Bool) -> MDCustomBlocks {
        let b = MDCustomBlocks(engine: engine)
        b.register(AnimText.language, AnimBlockProvider(withControls: live))
        return b
    }

    private init(withControls: Bool) { self.withControls = withControls }

    func height(source: String, width: CGFloat) -> CGFloat {
        AnimBlockMetrics(run: AnimEngine.run(source), width: width.rounded(.down)).height(withControls: withControls)
    }

    func makeView(source: String, width: CGFloat, context: MDCustomBlockContext) -> UIView {
        let v = AnimBlockView(source: source)
        v.onEditSource = { context.editSource() }
        return v
    }

    func snapshot(source: String, size: CGSize, appearance: UITraitCollection) -> CGImage? {
        AnimImageCache.picture(text: source, width: size.width.rounded(.down), dark: appearance.userInterfaceStyle == .dark, controls: withControls,
                               scale: max(2, appearance.displayScale))?.image
    }
}

/// 画布 + 底下一行：上一步 / 播放 / 下一步 / 进度 / 步号 / 编辑文字。点画布 = 下一步。
@MainActor
final class AnimBlockView: UIView {
    var onEditSource: () -> Void = {}
    let player: AnimPlayer
    private let canvas: Canvas
    private let backButton = UIButton(configuration: .plain()), playButton = UIButton(configuration: .plain()), nextButton = UIButton(configuration: .plain()),
                editButton = UIButton(configuration: .plain())
    private let slider = UISlider(), label = UILabel()
    private lazy var controls = UIStackView(arrangedSubviews: [backButton, playButton, nextButton, slider, label, editButton])
    private var link: CADisplayLink?

    init(source: String) {
        player = AnimPlayer(source: source)
        canvas = Canvas(player: player)
        super.init(frame: .zero)
        backgroundColor = .clear
        addSubview(canvas)
        addSubview(controls)
        canvas.addAction(UIAction { [weak self] _ in self?.player.walk(by: 1) }, for: .touchUpInside)
        func set(_ b: UIButton, _ symbol: String, _ name: String, _ f: @escaping (AnimBlockView) -> Void) {
            b.configuration?.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline))
            b.configuration?.contentInsets = .zero
            b.configuration?.baseForegroundColor = .label
            b.accessibilityLabel = name
            b.widthAnchor.constraint(equalToConstant: 40).isActive = true
            b.addAction(UIAction { [weak self] _ in if let self { f(self) } }, for: .primaryActionTriggered)
        }
        set(backButton, "backward.frame.fill", L("Previous step")) { $0.player.walk(by: -1) }
        set(playButton, "play.fill", L("Play")) { $0.player.togglePlay() }
        set(nextButton, "forward.frame.fill", L("Next step")) { $0.player.walk(by: 1) }
        set(editButton, "chevron.left.forwardslash.chevron.right", L("Edit the text")) {
            $0.player.pause()
            $0.onEditSource()
        }
        slider.addAction(UIAction { [weak self] _ in if let self { self.player.scrub(to: Int(self.slider.value.rounded())) } }, for: .valueChanged)
        slider.accessibilityLabel = L("Step")
        label.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        controls.spacing = 4
        controls.setCustomSpacing(10, after: nextButton)
        controls.setCustomSpacing(10, after: slider)
        player.onRedraw = { [weak self] in self?.canvas.setNeedsDisplay() }
        player.onState = { [weak self] in self?.refresh() }
        player.onTicking = { [weak self] on in self?.tick(on) }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (v: AnimBlockView, _: UITraitCollection) in v.canvas.setNeedsDisplay() }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func layoutSubviews() {
        super.layoutSubviews()
        player.setWidth(bounds.width.rounded(.down))
        let h = min(bounds.height, player.metrics?.canvasHeight ?? 0)
        canvas.frame = CGRect(x: 0, y: 0, width: bounds.width, height: h)
        controls.frame = CGRect(x: 0, y: h, width: bounds.width, height: AnimBlockMetrics.controlsHeight)
        canvas.setNeedsDisplay()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { player.leave() }
    }

    private func refresh() {
        let last = player.lastStep, step = player.step
        slider.maximumValue = Float(max(last, 1))
        if !slider.isTracking { slider.value = Float(step) }
        slider.isEnabled = last > 0
        backButton.isEnabled = step > 0
        nextButton.isEnabled = step < last
        playButton.isEnabled = last > 0
        playButton.configuration?.image = UIImage(systemName: player.playing ? "pause.fill" : "play.fill", withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline))
        playButton.accessibilityLabel = player.playing ? L("Pause") : L("Play")
        label.text = "\(step) / \(last)"
        canvas.accessibilityLabel = L("Step") + " \(step) / \(last)"
    }

    private func tick(_ on: Bool) {
        guard on != (link != nil), !on || window != nil else { return }
        link?.invalidate()
        link = nil
        guard on else { return }
        let l = CADisplayLink(target: Ticker { [weak self] in self?.player.advance(now: CACurrentMediaTime()) }, selector: #selector(Ticker.fire))
        l.add(to: .main, forMode: .common)
        link = l
    }

    /// 刷新回调不直接抓着视图（`CADisplayLink` 强引用目标）。
    private final class Ticker: NSObject {
        private let f: () -> Void
        init(_ f: @escaping () -> Void) { self.f = f }
        @objc func fire() { f() }
    }

    /// 画布是个按钮（`UIControl`）：点它不会同时让编辑区把光标放进来。
    private final class Canvas: UIControl {
        private let player: AnimPlayer
        init(player: AnimPlayer) {
            self.player = player
            super.init(frame: .zero)
            backgroundColor = .clear
            isAccessibilityElement = true
            accessibilityTraits = .button
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }
        override func draw(_ rect: CGRect) { player.draw(palette: AnimPalette(dark: traitCollection.userInterfaceStyle == .dark)) }
    }
}
