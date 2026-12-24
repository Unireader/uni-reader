import Combine
import MarkdownEngineNative
import UIKit
import UniCore

/// 看一篇 Markdown 笔记（只读；编辑等引擎的 iOS 编辑视图，docs/IOS-PLAN.md §5）。
@MainActor
final class MarkdownNoteViewController: UIViewController {
    let ref: NoteRef
    private let workspace: WorkspaceManager
    private let scroll = UIScrollView()
    private(set) var body: MarkdownStaticView!
    private var bag = Set<AnyCancellable>()

    init(workspace: WorkspaceManager, ref: NoteRef) {
        self.workspace = workspace
        self.ref = ref
        super.init(nibName: nil, bundle: nil)
        title = workspace.note(ref: ref)?.title ?? ref.title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        body = NoteText.makeView(workspace, compact: false, baseURL: workspace.noteFileURL(ref)?.deletingLastPathComponent()) { [weak self] t in
            (self?.splitViewController as? WorkspaceSplitController)?.open(t)
        }
        body.engine.propertiesCollapsed = true   // 开头的属性栏先收着，点三角展开
        body.resolveEmbed = { [weak workspace] name in workspace.flatMap { ws in ws.wiki.note(for: name).flatMap(ws.noteBody) } }
        scroll.alwaysBounceVertical = true
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        body.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(body)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor),
            body.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            body.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -40),
        ])
        setContentScrollView(scroll)
        reload()
        workspace.noteWasOpened(ref)
        // 同步拉来了新内容 / 笔记增删改名：重读这一篇，双链与嵌入重问
        workspace.$noteTrees.map { _ in }.merge(with: workspace.events.compactMap { e in
            switch e {
            case .notesChangedOnDisk, .noteSavedInApp: return ()
            default: return nil
            }
        }).dropFirst().receive(on: DispatchQueue.main).sink { [weak self] in self?.reload() }.store(in: &bag)
        workspace.wiki.changes.receive(on: DispatchQueue.main).sink { [weak self] in self?.body.reloadWiki() }.store(in: &bag)
    }

    private func reload() {
        guard let text = workspace.noteBody(ref) else {
            var c = UIContentUnavailableConfiguration.empty()
            c.image = UIImage(systemName: "doc.questionmark")
            c.text = L("Can’t open this note")
            contentUnavailableConfiguration = c
            return
        }
        contentUnavailableConfiguration = nil
        if text != body.markdown { body.markdown = text }
        if text.contains("![[") { body.reloadEmbeds() }
    }
}
