#if DEBUG
import MarkdownEngineNative
import UIKit
import UniCore

/// 笔记里打 `[[` 的候选列表（`NoteLinkList`）。做完把笔记改回原样。
extension SelfTest {
    func linkList(_ vc: MarkdownNoteViewController) async {
        let e = vc.editor!, links = vc.links!, before = e.text
        func toEnd() { e.select(NSRange(location: (e.text as NSString).length, length: 0)) }
        func caret() -> CGRect { e.rects(for: NSRange(location: e.selectedRange().location, length: 0)).first.map { e.convert($0, to: vc.view) } ?? .null }
        func names() -> String { links.items.map(\.name).joined(separator: "、") }
        toEnd()
        _ = e.becomeFirstResponder()
        await pause(0.4)
        e.insertText("\n\n")
        e.insertText("[")
        e.insertText("[")
        check(await wait { !links.isHidden }, "打 [[：弹出候选")
        check(links.items.contains { $0.name == "导数.md" } && links.items.contains { $0.name == "样书" } && !links.items.contains { $0.name == "极限.md" },
              "候选里有别的笔记和书，没有自己", names())
        e.insertText("导")
        check(await wait { links.items.count == 1 && links.items.first?.name == "导数.md" }, "接着打字：只剩对得上的", names())
        await pause(0.4)
        shot("9f-双链候选")
        check(links.fitsRows, "每一行的两行字都放得下")
        let c = caret(), f = links.frame
        check(!f.intersects(c) && min(abs(f.minY - c.maxY), abs(c.minY - f.maxY)) < 20 && vc.view.bounds.contains(f), "列表贴着光标、不盖住它、不出界", "光标 \(c)，列表 \(f)")
        let bar = (e.inputAccessoryView as? MarkdownKeyboardBar)
        if let w = bar?.window, w !== vc.view.window || bar?.isDescendant(of: vc.view) == false {
            let top = vc.view.convert(w.convert(bar!.convert(bar!.bounds, to: nil), to: nil), from: nil).minY
            check(f.maxY <= top + 1, "列表不伸到键盘底下", "列表底 \(f.maxY)，键盘顶 \(top)")
        }
        e.insertText("\n")
        check(e.text.hasSuffix("[[导数]]") && links.isHidden && e.selectedRange().location == (e.text as NSString).length, "回车：写成 [[导数]]，光标在后面", String(e.text.suffix(14)))

        // 书名 + 页码；键盘上方的「链接」按钮也弹
        e.insertText(" ")
        bar?.items?.first { $0.title == L("Link") }?.primaryAction?.performWithSender(nil, target: nil)
        check(await wait { !links.isHidden && links.items.count > 1 }, "点「链接」：光标在括号中间，候选也弹")
        e.insertText("样书#12")
        check(await wait { links.items.first?.id.hasPrefix("page:") == true }, "打 书名#12：第一条是那一页", names())
        links.pick(0)
        check(e.text.hasSuffix("[[样书#page=12]]"), "点一下：写成书页链接", String(e.text.suffix(20)))

        // 名字对不上、正文里有：走搜索索引（第一次用时在后台建，边建边找得到）
        e.insertText(" [[")
        for _ in 0..<10 where !links.items.contains(where: { $0.id.hasPrefix("sec:") }) {
            e.insertText("变化率")
            if await wait(1, { links.items.contains { $0.id.hasPrefix("sec:") } }) { break }
            for _ in 0..<3 { e.deleteBackward() }
        }
        check(links.items.contains { $0.id.hasPrefix("sec:") && $0.name.hasPrefix("导数") }, "按正文也找得到笔记", names())
        links.close()

        // Esc 收起后同一条里不再弹，另起一条又弹；挪走光标就收
        e.insertText("\n[[")
        _ = await wait { !links.isHidden }
        let shown = !links.isHidden, took = e.keyInterceptor?(MDKeyPress(input: UIKeyCommand.inputEscape)) ?? false
        e.insertText("导")
        await pause(0.1)
        check(shown && took && links.isHidden, "Esc 收起，接着打不再弹")
        toEnd()
        e.insertText("\n[[")
        check(await wait { !links.isHidden }, "另起一条又弹")
        e.select(NSRange(location: 0, length: 0), scrollToVisible: false)
        check(links.isHidden, "光标挪走：收起")

        e.replace(NSRange(location: 0, length: (e.text as NSString).length), with: before)
        vc.flush()
        check(e.text == before && links.isHidden, "改回原样")
    }
}
#endif
