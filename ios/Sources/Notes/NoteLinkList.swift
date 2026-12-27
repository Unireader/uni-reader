import Combine
import MarkdownEngineNative
import UIKit
import UniCore

/// 打 `[[` 时光标旁边的候选列表：笔记、书、开着的书正在看的那一页。列哪些、写什么同 Mac（`NoteLinkCandidates`）。
///
/// 贴着正在打的那一处，放在光标下面，下面放不下就放上面，不盖住光标那一行，也不伸到键盘底下。
/// 点一下、或回车 = 写成 `[[名字]]`；外接键盘 ↑↓ 挑、Esc 收起（同一条里不再弹）。写回去的只有用户正在打的那一条（红线 9）。
@MainActor
final class NoteLinkList: UIView, UITableViewDataSource, UITableViewDelegate {
    let candidates: NoteLinkCandidates
    private weak var editor: MarkdownEditorView?
    private let glass: UIVisualEffectView = {
        let g = UIGlassEffect()
        g.tintColor = .systemBackground   // 后面就是正文：不染底色的话两层字叠在一起看不清
        return UIVisualEffectView(effect: g)
    }()
    private let table = UITableView(frame: .zero, style: .plain)
    private(set) var items: [AgentMention] = []
    private var typing: (range: NSRange, head: NSRange, text: String)?
    /// 在哪一条 `[[` 上按过 Esc（记它的位置）：还在这一条里就不再弹。
    private var dismissedAt: Int?
    /// 键盘（连同上面那排按钮）在屏幕上的位置。
    private var keyboard = CGRect.null
    private var bag = Set<AnyCancellable>()

    /// 放进 `host`（编辑区所在的那一页），平时藏着。宿主在编辑区的 `onTextChange` / `onSelectionChange` 里转调下面两个。
    /// - ownKey: 正在编辑的这一篇（候选里不列自己）；批注、习题的笔记给空。
    init(workspace: WorkspaceManager, ownKey: String, editor: MarkdownEditorView, in host: UIView) {
        candidates = NoteLinkCandidates(workspace: workspace, ownKey: ownKey)
        self.editor = editor
        super.init(frame: .zero)
        isHidden = true
        glass.frame = bounds
        glass.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        glass.cornerConfiguration = .corners(radius: .fixed(20))
        glass.clipsToBounds = true
        addSubview(glass)
        table.frame = glass.contentView.bounds
        table.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        glass.contentView.addSubview(table)
        host.addSubview(self)
        // 做完一道题 / 判了对错：正文里链到它的地方跟着变
        workspace.events.filter { $0 == .exerciseAttemptRecorded || $0 == .exercisesChanged }.receive(on: DispatchQueue.main)
            .sink { [weak editor] _ in editor?.reloadLinks() }.store(in: &bag)
        candidates.onSearched = { [weak self] in self?.refresh() }
        editor.keyInterceptor = { [weak self] k in self?.intercept(k) ?? false }
        (editor.inputAccessoryView as? MarkdownKeyboardBar)?.onLinkInserted = { [weak self] in self?.textChanged() }
        (editor.superview as? UIScrollView)?.publisher(for: \.contentOffset).dropFirst().sink { [weak self] _ in self?.place() }.store(in: &bag)
        let nc = NotificationCenter.default
        nc.publisher(for: UIResponder.keyboardWillChangeFrameNotification).sink { [weak self] n in
            self?.keyboard = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .null
            self?.place()
        }.store(in: &bag)
        nc.publisher(for: UIResponder.keyboardWillHideNotification).sink { [weak self] _ in
            self?.keyboard = .null
            self?.close()
        }.store(in: &bag)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// 正文改了。只在打字时才认「进了一条 `[[`」，点进一条现成的链接不弹。
    func textChanged() { update(typed: true) }

    func selectionChanged() { update(typed: false) }

    func close() {
        typing = nil
        dismissedAt = nil
        candidates.reset()
        items = []
        isHidden = true
    }

    private func update(typed: Bool) {
        if let editor, editor.isFirstResponder { NoteText.revealMarkers(editor, true) }
        guard typed || typing != nil, let editor else { return }
        // 拼音还没选字：列表先留着原样，选完字再按新的字找
        guard editor.engine.markedRange == nil else { return }
        guard editor.window != nil, editor.isFirstResponder, let t = NoteLinkCandidates.typing(in: editor.engine) else { return close() }
        if let old = typing, old.range.location != t.range.location { dismissedAt = nil }
        typing = t
        refresh()
    }

    private func refresh() {
        guard let typing, dismissedAt != typing.range.location else { return }
        let new = candidates.list(for: typing.text)
        if new != items {
            items = new
            table.reloadData()
            if !new.isEmpty { select(0) }
        }
        place()
    }

    private func select(_ row: Int) { table.selectRow(at: IndexPath(row: row, section: 0), animated: false, scrollPosition: .none) }

    // MARK: 位置

    private var rowHeight: CGFloat {
        (UIFont.preferredFont(forTextStyle: .body).lineHeight + UIFont.preferredFont(forTextStyle: .footnote).lineHeight + 20).rounded(.up)
    }

    private func place() {
        guard let typing, dismissedAt != typing.range.location, !items.isEmpty, let editor, let host = superview,
              let caret = editor.rects(for: typing.head).last.map({ editor.convert($0, to: host) }) else { isHidden = true; return }
        let safe = host.bounds.inset(by: host.safeAreaInsets)
        var bottom = safe.maxY
        if !keyboard.isEmpty, !keyboard.isNull, let w = host.window { bottom = min(bottom, host.convert(w.convert(keyboard, from: nil), from: w).minY) }
        let gap: CGFloat = 6, below = bottom - gap - (caret.maxY + gap), above = caret.minY - gap - (safe.minY + gap)
        // 多于四条时露出半条，看得出还能往下滚
        let want = rowHeight * (items.count > 4 ? 4.5 : CGFloat(items.count)), up = below < want && above > below
        let h = min(want, up ? above : below)
        // 光标滚到看不见的地方去了，或者实在放不下一条
        guard caret.maxY > safe.minY, caret.minY < bottom, h >= rowHeight else { isHidden = true; return }
        let w = min(360, safe.width - 24), x = min(max(caret.minX - 16, safe.minX + 12), safe.maxX - 12 - w)
        table.rowHeight = rowHeight
        frame = CGRect(x: x, y: up ? caret.minY - gap - h : caret.maxY + gap, width: w, height: h)
        isHidden = false
        host.bringSubviewToFront(self)
    }

    // MARK: 按键与点选

    private func intercept(_ k: MDKeyPress) -> Bool {
        guard !isHidden, let typing, k.modifiers.isEmpty, let row = table.indexPathForSelectedRow?.row else { return false }
        switch k.input {
        case UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow:
            let to = min(max(0, row + (k.input == UIKeyCommand.inputUpArrow ? -1 : 1)), items.count - 1)
            table.selectRow(at: IndexPath(row: to, section: 0), animated: false, scrollPosition: .none)
            table.scrollToRow(at: IndexPath(row: to, section: 0), at: .none, animated: false)
        case "\r": pick(row)
        case UIKeyCommand.inputEscape:
            dismissedAt = typing.range.location
            isHidden = true
        default: return false
        }
        return true
    }

    func pick(_ row: Int) {
        guard let typing, items.indices.contains(row) else { return }
        let text = candidates.text(for: items[row])
        close()
        editor?.replace(typing.range, with: text)
    }

    func tableView(_ t: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }

    func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = t.dequeueReusableCell(withIdentifier: "row", for: ip), m = items[ip.row]
        var c = UIListContentConfiguration.subtitleCell()
        c.text = m.kind == .note ? MarkdownImport.dropExt(m.name) : m.name
        c.secondaryText = m.detail.isEmpty ? nil : m.detail
        c.image = UIImage(systemName: m.symbol ?? (m.kind == .note ? "note.text" : "doc.text"))
        c.textProperties.numberOfLines = 1
        c.secondaryTextProperties.numberOfLines = 1
        c.secondaryTextProperties.color = .label
        c.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        c.textToSecondaryTextVerticalPadding = 2
        c.directionalLayoutMargins.top = 6
        c.directionalLayoutMargins.bottom = 6
        cell.contentConfiguration = c
        cell.backgroundColor = .clear
        return cell
    }

    func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) { pick(ip.row) }
}

#if DEBUG
extension NoteLinkList {
    /// 自测：看得见的行，内容要的高度都不超过行高。
    var fitsRows: Bool {
        let cells = table.visibleCells
        return !cells.isEmpty && cells.allSatisfy { c in
            c.contentView.subviews.allSatisfy { $0.systemLayoutSizeFitting(CGSize(width: c.contentView.bounds.width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height <= rowHeight + 0.5 }
        }
    }
}
#endif
