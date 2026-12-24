import MarkdownEngineNative
import UIKit
import UniCore

/// 排好版的 Markdown（批注正文、整篇笔记），用引擎包的只读视图。外观、链接与图片的找法和 Mac 同一份
/// （`MarkdownLook` / `NoteMarkdownLinks`），这里只管 iOS 上怎么建视图。没有工作区（输入板）= 双链都当找不到。
@MainActor
enum NoteText {
    /// - compact: 批注用小尺度的标题；整篇笔记用引擎默认的。
    /// - baseURL: 相对路径的图片从哪个目录找（笔记文件所在目录）。
    /// - open: 点了指向本工作区里的链接。网址直接交给系统。
    static func makeView(_ workspace: WorkspaceManager?, compact: Bool, baseURL: URL? = nil,
                         open: @escaping (LinkTarget) -> Void) -> MarkdownStaticView {
        MarkdownLook.installStrings()
        let v = MarkdownStaticView(baseSize: Float(fontSize))
        if compact { MarkdownLook.applyCompact(v.engine) }
        v.images = NoteMarkdownLinks.noteImages(engine: v.engine, baseURL: baseURL, wiki: workspace?.wiki)
        v.resolveWiki = { [weak workspace] t in workspace?.wiki.wikiInfo(for: t) ?? MDWikiInfo() }
        v.onLinkClick = { [weak workspace] link in workspace.map { follow(link, in: $0, open: open) } ?? false }
        MarkdownLook.track(v)
        restyle(v)
        v.onAppearanceChange = { restyle($0); $0.refresh() }
        return v
    }

    /// 可见即所得的编辑区（引擎包的 `MarkdownEditorView`），配置同上；放进界面的是返回的滚动视图。
    static func makeEditor(_ workspace: WorkspaceManager?, text: String, compact: Bool, baseURL: URL? = nil,
                           open: @escaping (LinkTarget) -> Void) -> (editor: MarkdownEditorView, scroll: UIScrollView) {
        MarkdownLook.installStrings()
        let v = MarkdownEditorView(engine: MDEngine(dark: false, baseSize: Float(fontSize)))
        if compact { MarkdownLook.applyCompact(v.engine) }
        v.images = NoteMarkdownLinks.noteImages(engine: v.engine, baseURL: baseURL, wiki: workspace?.wiki)
        v.resolveWiki = { [weak workspace] t in workspace?.wiki.wikiInfo(for: t) ?? MDWikiInfo() }
        v.onLinkClick = { [weak workspace] link in workspace.map { follow(link, in: $0, open: open) } ?? false }
        MarkdownLook.track(v)
        func restyle(_ v: MarkdownEditorView) {
            MarkdownLook.applySystem(v.engine, appearance: v.traitCollection, fontSize: fontSize, background: .systemBackground)
        }
        restyle(v)
        v.onAppearanceChange = { restyle($0); $0.refresh() }
        let scroll = v.makeScrollView()
        scroll.backgroundColor = .systemBackground
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        v.inputAccessoryView = MarkdownKeyboardBar(editor: v)
        v.setText(text)
        return (v, scroll)
    }

    private static func follow(_ link: MDEngine.Link, in workspace: WorkspaceManager, open: (LinkTarget) -> Void) -> Bool {
        if link.kind != .wiki, let url = URL(string: link.target), DeepLink.isDeepLink(url) {
            if let t = target(of: url, in: workspace) { open(t) }
            return true
        }
        return NoteMarkdownLinks.openNoteLink(link, wiki: workspace.wiki, open: open)
    }

    /// 字号跟系统的「文字大小」走。
    static var fontSize: CGFloat { UIFont.preferredFont(forTextStyle: .body).pointSize }

    private static func restyle(_ v: MarkdownStaticView) {
        MarkdownLook.applySystem(v.engine, appearance: v.traitCollection, fontSize: fontSize)
    }

    /// 正文里写的 `unireader://open?…` → 本工作区里的东西。优先次序同 Mac 的 `DeepLinkRouter`：笔记 → 习题 → 书。
    static func target(of url: URL, in ws: WorkspaceManager) -> LinkTarget? {
        guard let l = try? DeepLink.parse(url) else { return nil }
        if let md = l.markdownId, let row = ws.markdownDocs.first(where: { $0.id == md }) {
            return .note(NoteRef(sourceID: NoteRoot.workspaceID, relPath: row.relPath))
        }
        if let ex = l.exerciseId { return .exercise(id: ex) }
        guard let doc = l.documentId, ws.document(id: doc) != nil else { return nil }
        let page = l.page.map { $0 - 1 }
        return l.noteId.map { .annotation(documentId: doc, id: $0.uuidString, page: page) } ?? .document(id: doc, page: page)
    }
}
