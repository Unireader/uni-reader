import AppKit
import UniCore

/// 笔迹剪贴板读写系统剪贴板（内容的编解码在 `UniCore` 的 `InkClipboard`）。
extension InkClipboard {
    static let pbType = NSPasteboard.PasteboardType(typeIdentifier)

    /// 剪贴板里现在有没有本 app 的笔迹（菜单/右键项的可用性）。
    static func hasInk() -> Bool {
        NSPasteboard.general.data(forType: pbType) != nil
    }

    /// `space`/`aspect` 由调用方按自己所在的空间填（阅读区 = page + 该页纵横比；草稿纸 = canvas）。
    static func write(strokes: [InkStroke], notes: [TextNote] = [], space: Space = .page, aspect: Double = 0) {
        guard let data = encode(strokes: strokes, notes: notes, space: space, aspect: aspect) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(data, forType: pbType)
        let text = plainText(notes: notes)
        if !text.isEmpty { pb.setString(text, forType: .string) }
    }

    static func read() -> Clip? {
        NSPasteboard.general.data(forType: pbType).flatMap(decode)
    }
}
