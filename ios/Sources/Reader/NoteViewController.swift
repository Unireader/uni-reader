import Combine
import MarkdownEngineNative
import UIKit
import UniCore

/// 一条文字批注：引用的原文 + 可见即所得的正文（引擎包的编辑区，批注的小尺度标题）。
///
/// 看和改是同一个界面（用户 2026-12-27 定：不要先看、再点一次「编辑」）：点图钉弹出来就是能写的，点文字才起键盘，
/// 收起面板 / 退到后台时存（整段算一步撤销）。新批注一出来就等着写，点「存储」才落下，写了字不会被往下一划弄丢。
@MainActor
final class NoteEditorViewController: UIViewController {
    private let target: NoteEditorTarget
    private let session: DocSession
    private let workspace: WorkspaceManager?
    private let open: (LinkTarget) -> Void
    private let quote = UILabel()
    private(set) var editor: MarkdownEditorView!
    private var links: NoteLinkList?
    private var bag = Set<AnyCancellable>()
    /// 会话里那条眼下的正文（改已有的批注时）。
    private var savedText = ""
    /// 这条已经没了（删除、在别处删的）：收起时不再存。
    private var gone = false

    /// - open: 点了指向本工作区里的链接（这时本面板已经收起）。
    init(target: NoteEditorTarget, session: DocSession, workspace: WorkspaceManager?, open: @escaping (LinkTarget) -> Void = { _ in }) {
        self.target = target
        self.session = session
        self.workspace = workspace
        self.open = open
        super.init(nibName: nil, bundle: nil)
        title = target.editedNote == nil ? L("Add Note") : L("Note")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    private var isNew: Bool { target.editedNote == nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground   // 半屏面板默认是半透明的，书页的字会透上来
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: isNew ? .cancel : .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        quote.text = target.quote.trimmingCharacters(in: .whitespacesAndNewlines)
        quote.font = .preferredFont(forTextStyle: .footnote)
        quote.adjustsFontForContentSizeCategory = true
        quote.numberOfLines = 3
        quote.isHidden = quote.text?.isEmpty ?? true
        savedText = target.initialText
        let scroll: UIScrollView
        (editor, scroll) = NoteText.makeEditor(workspace, text: savedText, compact: true) { [weak self] t in self?.follow(t) }
        editor.placeholder = L("Note")
        layout(scroll)
        if let workspace { links = NoteLinkList(workspace: workspace, ownKey: "", editor: editor, in: view) }
        editor.onTextChange = { [weak self] text in
            guard let self else { return }
            if self.isNew { self.isModalInPresentation = !text.isEmpty }
            self.links?.textChanged()
        }
        editor.onSelectionChange = { [weak self] in self?.links?.selectionChanged() }
        workspace?.wiki.changes.receive(on: DispatchQueue.main).sink { [weak self] in self?.editor.reloadWiki() }.store(in: &bag)
        if let n = target.editedNote { watch(n.id) } else {
            navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .save, primaryAction: UIAction { [weak self] _ in self?.save() })
        }
    }

    private func layout(_ scroll: UIScrollView) {
        let stack = UIStackView(arrangedSubviews: [quote, scroll])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -8),
        ])
    }

    /// 已有的批注：「更多」里的删除、跟着别处的改动、退到后台时存。
    private func watch(_ id: UUID) {
        let delete = UIAction(title: L("Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            guard let self else { return }
            self.gone = true
            self.session.inkEdit("Delete", kind: .delete) { self.session.textNotes.removeAll { $0.id == id } }
            self.dismiss(animated: true)
        }
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: L("More"), image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [delete]))
        session.$textNotes.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reload() }.store(in: &bag)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification).sink { [weak self] _ in self?.save() }.store(in: &bag)
    }

    /// 别处改了：这边没动过就换上，动过以这边为准；在别处删掉了就收起。
    private func reload() {
        guard !gone else { return }
        guard let n = session.textNotes.first(where: { $0.id == target.id }) else {
            gone = true
            dismiss(animated: true)
            return
        }
        guard n.text != savedText else { return }
        if editor.text == savedText { editor.setText(n.text) }
        savedText = n.text
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if isNew, !editor.isFirstResponder { editor.becomeFirstResponder() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        links?.close()
        if !isNew { save() }
    }

    /// 新批注写到一半点链接不跳走（字还没存）。
    private func follow(_ t: LinkTarget) {
        guard !isNew else { return }
        let open = open
        dismiss(animated: true) { open(t) }
    }

    func save() {
        guard !gone else { return }
        editor.unmarkText()   // 拼音还没选字就点了存：组着的那几个字母照原样留下
        let body = editor.text
        switch target {
        case .new(let d):
            // 点批注没写字 = 空图钉，丢掉；选区批注允许不写字（纯标记）。规则同 Mac `ReaderView.commitNote`
            if !d.quote.isEmpty || !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                session.inkEdit("Note", kind: .note) {
                    session.textNotes.append(TextNote(page: d.page, anchor: d.anchor, quote: d.quote, text: body, rects: d.rects,
                                                      color: d.color, style: d.style, typeId: target.initialTypeId, display: target.initialDisplay))
                    if let hid = d.replacesHighlight { session.highlights.removeAll { $0.id == hid } }
                }
            }
            dismiss(animated: true)
        case .edit(let n):
            guard body != savedText, let i = session.textNotes.firstIndex(where: { $0.id == n.id }) else { return }
            savedText = body
            session.inkEdit("Note", kind: .note) {
                session.textNotes[i].text = body
                session.textNotes[i].updatedAt = .now
            }
        }
    }
}
