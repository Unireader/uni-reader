import Combine
import MarkdownEngineNative
import UIKit
import UniCore

// 阅读界面弹出的几个面板：目录与书签、全文搜索、写批注、看图片笔记。

/// 目录 + 书签（按页合在一起显示，规则同 Mac：`TOCMerge`）。
@MainActor
final class ContentsViewController: UITableViewController {
    private enum Row {
        case chapter(TOCEntry, depth: Int)
        case bookmark(Bookmark, depth: Int)
    }

    private let session: DocSession
    private var rows: [Row] = []
    private var bag = Set<AnyCancellable>()

    init(session: DocSession) {
        self.session = session
        super.init(style: .plain)
        title = L("Contents")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        session.$toc.map { _ in }.merge(with: session.$bookmarks.map { _ in })
            .receive(on: DispatchQueue.main).sink { [weak self] in self?.reload() }.store(in: &bag)
    }

    private func reload() {
        var flat: [(entry: TOCEntry, depth: Int)] = []
        func walk(_ es: [TOCEntry], _ d: Int) { for e in es { flat.append((e, d)); walk(e.children, d + 1) } }
        walk(session.toc, 0)
        let marks = session.bookmarks
        let slots = TOCMerge.place(rows: flat.map { .init(depth: $0.depth, page: $0.entry.pageIndex) }, bookmarkPages: marks.map(\.page))
        rows = []
        var next = 0
        func put(before i: Int) {
            while next < slots.count, slots[next].insertBefore <= i { rows.append(.bookmark(marks[next], depth: slots[next].depth)); next += 1 }
        }
        for (i, f) in flat.enumerated() { put(before: i); rows.append(.chapter(f.entry, depth: f.depth)) }
        put(before: .max)
        var empty = UIContentUnavailableConfiguration.empty()
        empty.text = L("No table of contents")
        contentUnavailableConfiguration = rows.isEmpty ? empty : nil
        tableView.reloadData()
        // 打开时停在眼下这一章
        let cur = session.currentPageIndex
        if let i = rows.lastIndex(where: { if case .chapter(let e, _) = $0, let p = e.pageIndex { return p <= cur } else { return false } }) {
            tableView.scrollToRow(at: IndexPath(row: i, section: 0), at: .middle, animated: false)
        }
    }

    override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { rows.count }

    override func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = t.dequeueReusableCell(withIdentifier: "row", for: ip)
        var c = UIListContentConfiguration.valueCell()
        c.textProperties.numberOfLines = 2
        let page: Int?, depth: Int
        switch rows[ip.row] {
        case .chapter(let e, let d):
            c.text = e.label
            (page, depth) = (e.pageIndex, d)
        case .bookmark(let b, let d):
            c.text = b.title
            c.image = UIImage(systemName: "bookmark.fill")
            c.imageProperties.tintColor = ReaderMarkColors.bookmarkMarker
            (page, depth) = (b.page, d)
        }
        c.secondaryText = page.map { "\($0 + 1)" }
        c.secondaryTextProperties.color = .label
        c.directionalLayoutMargins.leading = 16 + CGFloat(min(depth, 6)) * 16
        cell.contentConfiguration = c
        return cell
    }

    override func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        switch rows[ip.row] {
        case .chapter(let e, _):
            guard let p = e.pageIndex else { t.deselectRow(at: ip, animated: true); return }
            session.jump(page: p, frac: e.frac, kind: .toc, label: e.label)
        case .bookmark(let b, _):
            session.jump(page: b.page, frac: b.frac, kind: .list, label: b.title)
        }
        dismiss(animated: true)
    }

    override func tableView(_ t: UITableView, trailingSwipeActionsConfigurationForRowAt ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard case .bookmark(let b, _) = rows[ip.row] else { return nil }
        return UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: L("Delete")) { [weak self] _, _, done in
            self?.session.deleteBookmark(id: b.id)
            done(true)
        }])
    }
}

/// 全文搜索（PDF 自带文字 + 库里已识别的文字，`TextSearch`，和 Mac 同一份）。
@MainActor
final class SearchViewController: UITableViewController, UISearchResultsUpdating {
    private let session: DocSession
    private let search = UISearchController(searchResultsController: nil)
    private var bag = Set<AnyCancellable>()

    init(session: DocSession) {
        self.session = session
        super.init(style: .plain)
        title = L("Search")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        tableView.keyboardDismissMode = .onDrag
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        search.hidesNavigationBarDuringPresentation = false
        search.searchBar.text = session.searchQuery
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.session.clearSearch()
            self?.dismiss(animated: true)
        })
        session.$searchMatches.map { _ in }.merge(with: session.$isSearching.map { _ in })
            .receive(on: DispatchQueue.main).sink { [weak self] in self?.refresh() }.store(in: &bag)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if session.searchQuery.isEmpty { search.searchBar.becomeFirstResponder() }
    }

    func updateSearchResults(for c: UISearchController) {
        let q = c.searchBar.text ?? ""
        guard q != session.searchQuery else { return }
        session.searchQuery = q
        session.scheduleSearch()
    }

    private func refresh() {
        tableView.reloadData()
        let none = session.searchMatches.isEmpty && !session.searchQuery.isEmpty
        contentUnavailableConfiguration = !none ? nil : session.isSearching ? UIContentUnavailableConfiguration.loading() : UIContentUnavailableConfiguration.search()
    }

    override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { session.searchMatches.count }

    override func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = t.dequeueReusableCell(withIdentifier: "row", for: ip)
        let m = session.searchMatches[ip.row]
        var c = UIListContentConfiguration.subtitleCell()
        let s = NSMutableAttributedString(string: m.snippet, attributes: [.font: UIFont.preferredFont(forTextStyle: .body)])
        if NSMaxRange(m.snippetHit) <= s.length {
            s.addAttribute(.backgroundColor, value: UIColor.systemYellow.withAlphaComponent(0.4), range: m.snippetHit)
        }
        c.attributedText = s
        c.textProperties.numberOfLines = 3
        c.secondaryText = String(format: L("Page %d"), m.page + 1)
        c.secondaryTextProperties.color = .label
        cell.contentConfiguration = c
        return cell
    }

    override func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        session.selectMatch(ip.row)
        // 半屏时留着面板接着挑；全屏时缩回半屏露出页面
        navigationController?.sheetPresentationController?.animateChanges {
            navigationController?.sheetPresentationController?.selectedDetentIdentifier = .medium
        }
        t.deselectRow(at: ip, animated: true)
    }
}

/// 写 / 改一条文字批注，可见即所得（引擎包的编辑区，批注的小尺度标题）。
@MainActor
final class NoteEditorViewController: UIViewController {
    private let target: NoteEditorTarget
    private let session: DocSession
    private let workspace: WorkspaceManager?
    private let quote = UILabel()
    private(set) var editor: MarkdownEditorView!

    init(target: NoteEditorTarget, session: DocSession, workspace: WorkspaceManager?) {
        self.target = target
        self.session = session
        self.workspace = workspace
        super.init(nibName: nil, bundle: nil)
        title = target.editedNote == nil ? L("Add Note") : L("Note")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.finish() })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .save, primaryAction: UIAction { [weak self] _ in self?.save() })
        quote.text = target.quote.trimmingCharacters(in: .whitespacesAndNewlines)
        quote.font = .preferredFont(forTextStyle: .footnote)
        quote.adjustsFontForContentSizeCategory = true
        quote.numberOfLines = 3
        quote.isHidden = quote.text?.isEmpty ?? true
        let scroll: UIScrollView
        // 编辑时点链接不跳走（字还没存）：把光标放过去
        (editor, scroll) = NoteText.makeEditor(workspace, text: target.initialText, compact: true) { _ in }
        editor.placeholder = L("Note")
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
        if let n = target.editedNote {
            setToolbarItems([.flexibleSpace(), UIBarButtonItem(title: L("Delete"), image: UIImage(systemName: "trash"), primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                self.session.inkEdit("Delete", kind: .delete) { self.session.textNotes.removeAll { $0.id == n.id } }
                self.dismiss(animated: true)
            })], animated: false)
            navigationController?.setToolbarHidden(false, animated: false)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !editor.isFirstResponder else { return }
        editor.select(NSRange(location: (editor.text as NSString).length, length: 0))
        editor.becomeFirstResponder()
    }

    /// 从批注面板推进来的退回去，单独弹出的收起。
    private func finish() {
        if let nav = navigationController, nav.viewControllers.count > 1 { nav.popViewController(animated: true) } else { dismiss(animated: true) }
    }

    func save() {
        editor.unmarkText()   // 拼音还没选字就点了存：组着的那几个字母照原样留下
        let body = editor.text
        switch target {
        case .new(let d):
            // 点批注没写字 = 空图钉，丢掉；选区批注允许不写字（纯标记）。规则同 Mac `ReaderView.commitNote`
            guard !d.quote.isEmpty || !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { break }
            session.inkEdit("Note", kind: .note) {
                session.textNotes.append(TextNote(page: d.page, anchor: d.anchor, quote: d.quote, text: body, rects: d.rects,
                                                  color: d.color, style: d.style, typeId: target.initialTypeId, display: target.initialDisplay))
                if let hid = d.replacesHighlight { session.highlights.removeAll { $0.id == hid } }
            }
        case .edit(let n):
            guard body != n.text, let i = session.textNotes.firstIndex(where: { $0.id == n.id }) else { break }
            session.inkEdit("Note", kind: .note) {
                session.textNotes[i].text = body
                session.textNotes[i].updatedAt = .now
            }
        }
        finish()
    }
}

/// 看一条图片笔记：图 + 说明。
@MainActor
final class ImageNoteViewController: UIViewController, UIScrollViewDelegate {
    private let note: ImageNote
    private let url: URL?
    private let scroll = UIScrollView()
    private let imageView = UIImageView()

    init(note: ImageNote, url: URL?) {
        self.note = note
        self.url = url
        super.init(nibName: nil, bundle: nil)
        title = note.caption.isEmpty ? L("Image Note") : note.caption
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        guard let url, let img = UIImage(contentsOfFile: url.path) else {
            var c = UIContentUnavailableConfiguration.empty()
            c.image = UIImage(systemName: "photo")
            c.text = L("Image Not Downloaded")
            contentUnavailableConfiguration = c
            return
        }
        imageView.image = img
        imageView.contentMode = .scaleAspectFit
        scroll.maximumZoomScale = 6
        scroll.delegate = self
        for v in [scroll, imageView] { v.frame = view.bounds; v.autoresizingMask = [.flexibleWidth, .flexibleHeight] }
        view.addSubview(scroll)
        scroll.addSubview(imageView)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
}
