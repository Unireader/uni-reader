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
#endif

    /// 剪贴板里现在有没有本 app 的笔迹（菜单/右键项的可用性）。
    static func hasInk() -> Bool {
#if os(macOS)
        NSPasteboard.general.data(forType: pbType) != nil
#else
        UIPasteboard.general.contains(pasteboardTypes: [typeIdentifier])   // 只问类型：读内容会弹系统的粘贴确认
#endif
    }

    /// `space`/`aspect` 由调用方按自己所在的空间填（阅读区 = page + 该页纵横比；草稿纸 = canvas）。
    static func write(strokes: [InkStroke], notes: [TextNote] = [], space: Space = .page, aspect: Double = 0) {
        guard let data = encode(strokes: strokes, notes: notes, space: space, aspect: aspect) else { return }
        let text = plainText(notes: notes)
#if os(macOS)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(data, forType: pbType)
        if !text.isEmpty { pb.setString(text, forType: .string) }
#else
        var item: [String: Any] = [typeIdentifier: data]
        if !text.isEmpty { item["public.utf8-plain-text"] = text }
        UIPasteboard.general.items = [item]
#endif
    }

    static func read() -> Clip? {
#if os(macOS)
        NSPasteboard.general.data(forType: pbType).flatMap(decode)
#else
        UIPasteboard.general.data(forPasteboardType: typeIdentifier).flatMap(decode)
#endif
    }
}
