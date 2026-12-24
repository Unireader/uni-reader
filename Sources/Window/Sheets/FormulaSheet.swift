import AppKit
import UniCore

/// 手写公式识别的结果面板（`HANDWRITING-MATH-PLAN.md §9.2`）：上面是选中的那块笔迹，中间排好版的预览，下面是能改的 LaTeX；
/// 「复制」「插入为文字笔记」；插入后删不删笔迹每次由用户选（默认不删）。识别在面板开着时跑，失败当场说原因、能重试。
/// 以 sheet 弹出，尺寸由内容撑出来。
final class FormulaSheetController: NSViewController, NSTextViewDelegate {
    struct Config {
        /// 选中的笔迹画成的图（给用户对照着看）
        var image: Data
        /// 去识别（面板出现时调一次，「重试」再调）
        var recognize: () async throws -> String
        /// 插入为文字笔记：LaTeX、要不要删掉这些笔迹
        var onInsert: (String, Bool) -> Void
        var onCancel: () -> Void
    }

    enum State: Equatable { case working, done, failed(String) }
    private(set) var state: State = .working

    private let config: Config
    /// 正在跑的那次识别（测试等它跑完）。
    private(set) var recognition: Task<Void, Never>?
    /// 「复制」写到哪块剪贴板（测试换成自己的，不碰用户的）。
    var pasteboard: NSPasteboard = .general

    let editor = NSTextView()
    let preview = StaticMarkdownView(text: "", fontSize: 15)
    let statusLabel = NSTextField(labelWithString: "")
    let spinner = NSProgressIndicator()
    let deleteInk = NSButton(checkboxWithTitle: L("Delete the handwriting after inserting"), target: nil, action: nil)
    private(set) var retryButton: NSButton!
    private(set) var copyButton: NSButton!
    private(set) var insertButton: NSButton!
    private var previewHeight: NSLayoutConstraint!

    init(_ config: Config) {
        self.config = config
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// 现在框里的 LaTeX（去掉两头空白）。
    var latex: String { editor.string.trimmingCharacters(in: .whitespacesAndNewlines) }

    override func loadView() {
        let width: CGFloat = 460
        let title = NSTextField(labelWithString: L("Recognize as Formula"))
        title.font = .systemFont(ofSize: NSFont.systemFontSize + 2, weight: .semibold)

        let picture = NSImageView()
        picture.image = NSImage(data: config.image)
        picture.imageScaling = .scaleProportionallyDown
        picture.heightAnchor.constraint(equalToConstant: 110).isActive = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        statusLabel.textColor = .labelColor
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 3
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        retryButton = NSButton(title: L("Try Again"), target: self, action: #selector(retryTapped))
        retryButton.controlSize = .small
        let statusRow = NSStackView(views: [spinner, statusLabel, retryButton])
        statusRow.spacing = 6
        statusRow.alignment = .centerY

        previewHeight = preview.heightAnchor.constraint(equalToConstant: 44)
        previewHeight.isActive = true

        editor.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.allowsUndo = true
        editor.delegate = self
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainerInset = NSSize(width: 4, height: 6)
        let scroll = NSScrollView()
        scroll.documentView = editor
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(equalToConstant: 96).isActive = true

        let cancel = NSButton(title: L("Cancel"), target: self, action: #selector(cancelTapped))
        cancel.keyEquivalent = "\u{1b}"
        copyButton = NSButton(title: L("Copy"), target: self, action: #selector(copyTapped))
        insertButton = NSButton(title: L("Insert as Note"), target: self, action: #selector(insertTapped))
        insertButton.keyEquivalent = "\r"
        let buttons = NSStackView()
        buttons.setViews([cancel, copyButton, insertButton], in: .trailing)
        buttons.spacing = 8

        let stack = NSStackView(views: [title, picture, statusRow, preview, scroll, deleteInk, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let root = NSView()
        root.addSubview(stack)
        let inner = width - 40
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            root.widthAnchor.constraint(equalToConstant: width),
        ])
        for v in [picture, statusRow, preview, scroll, buttons] as [NSView] {
            v.widthAnchor.constraint(equalToConstant: inner).isActive = true
        }
        view = root
        apply(.working)
        root.setFrameSize(root.fittingSize)
        preferredContentSize = root.frame.size
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if recognition == nil { run() }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        recognition?.cancel()
    }

    /// 去识别一次（面板出现时、点「重试」时）。
    func run() {
        recognition?.cancel()
        apply(.working)
        let recognize = config.recognize
        recognition = Task { [weak self] in
            do {
                let text = try await recognize()
                guard !Task.isCancelled else { return }
                self?.finish(with: text)
            } catch {
                guard !Task.isCancelled else { return }
                self?.apply(.failed(FormulaRecognitionSettings.message(for: error)))
            }
        }
    }

    private func finish(with text: String) {
        editor.string = text
        apply(.done)
        refreshPreview()
        view.window?.makeFirstResponder(editor)
    }

    private func apply(_ s: State) {
        state = s
        switch s {
        case .working:
            spinner.startAnimation(nil)
            statusLabel.stringValue = L("Recognizing…")
            retryButton.isHidden = true
        case .done:
            spinner.stopAnimation(nil)
            statusLabel.stringValue = ""
            retryButton.isHidden = true
        case .failed(let why):
            spinner.stopAnimation(nil)
            statusLabel.stringValue = why
            retryButton.isHidden = false
        }
        refreshButtons()
    }

    /// 没有内容就不能复制 / 插入（识别失败后用户自己打一段也行）。
    private func refreshButtons() {
        let has = !latex.isEmpty
        copyButton.isEnabled = has
        insertButton.isEnabled = has
        deleteInk.isEnabled = has
    }

    private func refreshPreview() {
        let t = latex
        preview.update(text: t.isEmpty ? "" : "$$\n" + t + "\n$$")
        let h = max(44, min(220, preview.height(forWidth: preview.bounds.width > 0 ? preview.bounds.width : 420)))
        if abs(previewHeight.constant - h) > 0.5 {
            previewHeight.constant = h
            if let w = view.window, w.isSheet {
                view.layoutSubtreeIfNeeded()
                var f = w.frame
                f.size.height = view.fittingSize.height
                w.setFrame(f, display: true)
            }
        }
    }

    func textDidChange(_ notification: Notification) {
        refreshButtons()
        refreshPreview()
    }

    @objc private func retryTapped() { run() }
    @objc private func cancelTapped() { config.onCancel() }

    @objc private func copyTapped() {
        pasteboard.clearContents()
        pasteboard.setString(latex, forType: .string)
    }

    @objc private func insertTapped() {
        guard !latex.isEmpty else { return }
        config.onInsert(latex, deleteInk.state == .on)
    }
}
