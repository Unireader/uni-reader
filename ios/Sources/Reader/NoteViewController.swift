import Combine
import MarkdownEngineNative
import UIKit
import UniCore

/// 看一条文字批注：引用的原文 + 排好版的正文，右上角「编辑」改原文。
@MainActor
final class NoteViewController: UIViewController {
    private let id: UUID
    private let session: DocSession
    private let workspace: WorkspaceManager?
    private let open: (LinkTarget) -> Void
    private let quote = UILabel()
    private(set) var body: MarkdownStaticView!
    private var bag = Set<AnyCancellable>()

    /// - open: 点了指向本工作区里的链接（这时本面板已经收起）。
    init(id: UUID, session: DocSession, workspace: WorkspaceManager?, open: @escaping (LinkTarget) -> Void) {
        self.id = id
        self.session = session
        self.workspace = workspace
        self.open = open
        super.init(nibName: nil, bundle: nil)
        title = L("Note")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    private var note: TextNote? { session.textNotes.first { $0.id == id } }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground   // 半屏面板默认是半透明的，书页的字会透上来
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: L("Edit"), image: UIImage(systemName: "pencil"), primaryAction: UIAction { [weak self] _ in self?.edit() })
        body = NoteText.makeView(workspace, compact: true) { [weak self] t in
            guard let self else { return }
            let open = self.open
            self.dismiss(animated: true) { open(t) }
        }
        quote.font = .preferredFont(forTextStyle: .footnote)
        quote.adjustsFontForContentSizeCategory = true
        quote.numberOfLines = 3
        let scroll = UIScrollView(frame: view.bounds)
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.alwaysBounceVertical = true
        let stack = UIStackView(arrangedSubviews: [quote, body])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
        ])
        setContentScrollView(scroll)
        session.$textNotes.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reload() }.store(in: &bag)
        workspace?.wiki.changes.receive(on: DispatchQueue.main).sink { [weak self] in self?.body.reloadWiki() }.store(in: &bag)
        reload()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(true, animated: animated)   // 编辑页底部有「删除」，返回时收起
    }

    private func reload() {
        guard let n = note else { dismiss(animated: true); return }   // 在别的设备上删掉了
        quote.text = n.quote.trimmingCharacters(in: .whitespacesAndNewlines)
        quote.isHidden = quote.text?.isEmpty ?? true
        if body.markdown != n.text { body.markdown = n.text }
    }

    private func edit() {
        guard let n = note else { return }
        navigationController?.pushViewController(NoteEditorViewController(target: .edit(n), session: session, workspace: workspace), animated: true)
    }
}
