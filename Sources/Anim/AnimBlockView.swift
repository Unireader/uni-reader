import AppKit
import UniCore
import UniAnim

/// 编辑区里盖在 ```anim 静态图上的实时视图（`ANIM-BLOCK-PLAN.md §1`）：画布 + 底下一行控制条（上一步 / 播放 / 下一步 / 进度 / 步号 / 编辑文字）。
///
/// 尺寸与静态图完全一样（`AnimBlockMetrics`），盖上去看不出接缝。点画布 = 下一步（按住 ⌥ = 上一步），点过之后 ← → 空格可用；
/// 滚轮交还给笔记。步与步之间补间（`AnimPainter.transition`），拖进度条直接跳、不补间。走步与播放在 `AnimPlayer`。
@MainActor
final class AnimBlockView: NSView {
    var onEditSource: (() -> Void)? {
        didSet { editButton.isHidden = onEditSource == nil }
    }

    /// 播放状态与每一步的画面（与 iOS 共用）。
    private let player: AnimPlayer
    private var palette: AnimPalette
    var step: Int { player.step }
    private var link: CADisplayLink?

    private let canvas = AnimCanvasView()
    private let controls = NSStackView()
    private let prevButton = NSButton()
    private let playButton = NSButton()
    private let nextButton = NSButton()
    private let slider = NSSlider()
    private let stepLabel = NSTextField(labelWithString: "")
    private let editButton = NSButton()

    static var hold: Double { AnimPlayer.hold }

    init(source: String) {
        player = AnimPlayer(source: source)
        self.palette = AnimPalette(dark: false)
        super.init(frame: NSRect(x: 0, y: 0, width: 480, height: 240))
        palette = AnimPalette(dark: isDark)
        canvas.owner = self
        addSubview(canvas)
        buildControls()
        player.onRedraw = { [weak self] in self?.canvas.needsDisplay = true }
        player.onState = { [weak self] in self?.refreshControls() }
        player.onTicking = { [weak self] on in if on { self?.startLink() } else { self?.stopLink() } }
        refreshControls()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        palette = AnimPalette(dark: isDark)
        canvas.needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { player.leave() }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        player.setWidth(width)
        let canvasHeight = player.metrics?.canvasHeight ?? max(bounds.height - AnimBlockMetrics.controlsHeight, 0)
        canvas.frame = NSRect(x: 0, y: 0, width: width, height: canvasHeight)
        controls.frame = NSRect(x: 0, y: canvasHeight, width: width, height: AnimBlockMetrics.controlsHeight)
    }

    // MARK: 画

    fileprivate func drawCanvas() { player.draw(palette: palette) }

    // MARK: 走步

    func go(to k: Int, animated: Bool) { player.go(to: k, animated: animated) }

    @objc private func prevTapped() { player.walk(by: -1) }
    @objc private func nextTapped() { player.walk(by: 1) }
    @objc private func playTapped() { player.togglePlay() }
    @objc private func sliderMoved() { player.scrub(to: Int(slider.doubleValue.rounded())) }

    @objc private func editTapped() {
        player.pause()
        onEditSource?()
    }

    // MARK: 逐帧

    private func startLink() {
        guard link == nil, window != nil else { return }
        let l = displayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick() { advance(now: CACurrentMediaTime()) }

    func advance(now: CFTimeInterval) { player.advance(now: now) }

    // MARK: 鼠标与键盘

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        guard canvas.frame.contains(p) else { return }
        player.walk(by: event.modifierFlags.contains(.option) ? -1 : 1)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: prevTapped()                 // ←
        case 124: nextTapped()                 // →
        case 49: playTapped()                  // 空格
        case 53: window?.makeFirstResponder(nil)   // Esc
        default: super.keyDown(with: event)
        }
    }

    // MARK: 控制条

    private func buildControls() {
        configure(prevButton, symbol: "backward.frame.fill", tip: L("Previous step"), action: #selector(prevTapped))
        configure(playButton, symbol: "play.fill", tip: L("Play"), action: #selector(playTapped))
        configure(nextButton, symbol: "forward.frame.fill", tip: L("Next step"), action: #selector(nextTapped))
        configure(editButton, symbol: "chevron.left.forwardslash.chevron.right", tip: L("Edit the text"), action: #selector(editTapped))
        editButton.isHidden = true
        slider.target = self
        slider.action = #selector(sliderMoved)
        slider.isContinuous = true
        slider.controlSize = .small
        slider.minValue = 0
        stepLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        stepLabel.textColor = .labelColor
        stepLabel.alignment = .right
        stepLabel.setContentHuggingPriority(.required, for: .horizontal)
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 4
        controls.edgeInsets = NSEdgeInsets(top: 0, left: AnimMetrics.pad - 4, bottom: 0, right: AnimMetrics.pad - 4)
        controls.setViews([prevButton, playButton, nextButton, slider, stepLabel, editButton], in: .leading)
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addSubview(controls)
    }

    private func configure(_ button: NSButton, symbol: String, tip: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = .labelColor
        button.toolTip = tip
        button.target = self
        button.action = action
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        button.heightAnchor.constraint(equalToConstant: 22).isActive = true
    }

    private func refreshControls() {
        let last = player.lastStep, playing = player.playing
        slider.maxValue = Double(max(last, 1))
        slider.numberOfTickMarks = last >= 1 && last <= 30 ? last + 1 : 0
        slider.allowsTickMarkValuesOnly = slider.numberOfTickMarks > 0
        slider.doubleValue = Double(step)
        slider.isEnabled = last > 0
        prevButton.isEnabled = step > 0
        nextButton.isEnabled = step < last
        playButton.isEnabled = last > 0
        let symbol = playing ? "pause.fill" : "play.fill"
        let tip = playing ? L("Pause") : L("Play")
        playButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        playButton.toolTip = tip
        stepLabel.stringValue = "\(step) / \(last)"
    }
}

/// 画布：只负责把 `AnimBlockView` 当前的帧画出来（点击交给外层）。
private final class AnimCanvasView: NSView {
    weak var owner: AnimBlockView?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        MainActor.assumeIsolated { owner?.drawCanvas() }
    }
}
