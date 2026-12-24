import MarkdownEngineNative
import UIKit
import UniCore

/// Mac 正看着的那篇 Markdown 笔记，只读（`PROTOCOL.md §4.10`）。图从 Mac 取；双链不跳。
@MainActor
final class PadNoteView: UIScrollView {
    let body: MarkdownStaticView
    private(set) var key = ""
    private var images: [String: String] = [:]

    init(target: PadPairing.Target) {
        body = NoteText.makeView(nil, compact: false) { _ in }
        super.init(frame: .zero)
        alwaysBounceVertical = true
        backgroundColor = .systemBackground
        let loader = MDImageLoader(engine: body.engine)
        loader.resolve = { [weak self, weak loader] source, _ in
            if let sha = self?.images[MarkdownLink.linkTarget(source)] ?? self?.images[source] { return PadPages.imageURL(target, sha: sha) }
            return loader?.builtInResolve(source).flatMap { $0.isFileURL ? nil : $0 }
        }
        body.images = loader
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(body)
        let wide = body.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor, constant: -40)
        wide.priority = .defaultHigh
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor, constant: 16),
            body.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor, constant: -40),
            body.centerXAnchor.constraint(equalTo: frameLayoutGuide.centerXAnchor),
            body.widthAnchor.constraint(lessThanOrEqualToConstant: 760), wide,
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// 换了一篇回到顶上；同一篇改了字留在原处。
    func show(_ m: [String: Any]) {
        images = Dictionary(PadWire.list(m, "images").map { (PadWire.str($0, "target"), PadWire.str($0, "sha")) }) { a, _ in a }
        body.markdown = PadWire.str(m, "text")
        let k = PadWire.str(m, "key")
        if k != key { setContentOffset(CGPoint(x: 0, y: -adjustedContentInset.top), animated: false) }
        key = k
    }
}
