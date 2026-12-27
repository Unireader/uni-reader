import MarkdownEngineNative
import UIKit
import UniCore

/// 从底下升起的一块编辑区：写主观题的作答、写题目笔记。只升半屏时上面的题照样能看、能滚。
/// 停手 0.8 秒、收起、退到后台都会把写着的交出去（`onChange`），点右上角才算写完（`onDone`）。
final class MarkdownSheet: UIViewController {
    private(set) var editor: MarkdownEditorView!
    private var links: NoteLinkList!
    private let workspace: WorkspaceManager
    private let initial: String
    private let hint: String
    private let doneTitle: String
    /// 什么都没写时不让点右上角（作答）。
    private let needsText: Bool
    private let onChange: (String) -> Void
    private let onDone: (String) -> Bool
    private var finished = false
    private lazy var autosave = AutosaveScheduler(delay: 0.8) { [weak self] in
        guard let self, !self.finished else { return }
        self.onChange(self.editor.text)
    }

    /// `onDone` 返回 false = 没做成（已经提示过了），留着不收。
    init(title: String, text: String, hint: String, done: String, needsText: Bool, workspace: WorkspaceManager,
         onChange: @escaping (String) -> Void, onDone: @escaping (String) -> Bool) {
        self.workspace = workspace
        initial = text
        self.hint = hint
        doneTitle = done
        self.needsText = needsText
        self.onChange = onChange
        self.onDone = onDone
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    func present(from vc: UIViewController) {
        let nav = UINavigationController(rootViewController: self)
        if let s = nav.sheetPresentationController {
            s.detents = [.medium(), .large()]
            s.largestUndimmedDetentIdentifier = .medium
            s.prefersGrabberVisible = true
            s.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        vc.present(nav, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let scroll: UIScrollView
        // 写的时候点链接不跳走
        (editor, scroll) = NoteText.makeEditor(workspace, text: initial, compact: true) { _ in }
        editor.placeholder = hint
        editor.onTextChange = { [weak self] _ in
            self?.autosave.touch()
            self?.refreshDone()
            self?.links?.textChanged()
        }
        editor.onSelectionChange = { [weak self] in self?.links?.selectionChanged() }
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scroll)
        links = NoteLinkList(workspace: workspace, ownKey: "", editor: editor, in: view)
        setContentScrollView(scroll)
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: doneTitle, primaryAction: UIAction { [weak self] _ in self?.finish() })
        navigationItem.rightBarButtonItem?.style = .prominent
        refreshDone()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !editor.isFirstResponder else { return }
        editor.select(NSRange(location: (editor.text as NSString).length, length: 0))
        editor.becomeFirstResponder()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if finished { autosave.cancel() } else { autosave.flush() }
    }

    private func refreshDone() {
        navigationItem.rightBarButtonItem?.isEnabled = !needsText || !editor.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func finish() {
        editor.unmarkText()   // 拼音还没选字就点了：组着的字母照原样留下
        guard onDone(editor.text) else { return }
        finished = true
        autosave.cancel()
        dismiss(animated: true)
    }
}
