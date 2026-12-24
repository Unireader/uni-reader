#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件（docs/IOS-PLAN.md §3）
#endif
import UniCore

/// 笔迹剪贴板读写系统剪贴板（内容的编解码在 `UniCore` 的 `InkClipboard`）。
extension InkClipboard {
#if os(macOS)
    static let pbType = NSPasteboard.PasteboardType(typeIdentifier)
    /// 自测换成单独的一份，不动用户的剪贴板。
    @MainActor static var board = NSPasteboard.general
#else
    /// 自测换成单独的一份：读系统剪贴板里别处来的内容，系统会弹「允许粘贴」等人点，也不该动用户的剪贴板。
    @MainActor static var board = UIPasteboard.general
#endif

    /// 剪贴板里现在有没有本 app 的笔迹（菜单/右键项的可用性）。
    @MainActor static func hasInk() -> Bool {
#if os(macOS)
        board.data(forType: pbType) != nil
#else
        board.contains(pasteboardTypes: [typeIdentifier])   // 只问类型：读内容会弹系统的粘贴确认
#endif
    }

    /// `space`/`aspect` 由调用方按自己所在的空间填（阅读区 = page + 该页纵横比；草稿纸 = canvas）。
    @MainActor static func write(strokes: [InkStroke], notes: [TextNote] = [], space: Space = .page, aspect: Double = 0) {
        guard let data = encode(strokes: strokes, notes: notes, space: space, aspect: aspect) else { return }
        let text = plainText(notes: notes)
#if os(macOS)
        board.clearContents()
        board.setData(data, forType: pbType)
        if !text.isEmpty { board.setString(text, forType: .string) }
#else
        var item: [String: Any] = [typeIdentifier: data]
        if !text.isEmpty { item["public.utf8-plain-text"] = text }
        board.items = [item]
#endif
    }

    @MainActor static func read() -> Clip? {
#if os(macOS)
        board.data(forType: pbType).flatMap(decode)
#else
        board.data(forPasteboardType: typeIdentifier).flatMap(decode)
#endif
    }
}
