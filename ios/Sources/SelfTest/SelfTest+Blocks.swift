#if DEBUG
import MarkdownEngineNative
import UIKit
import UniAnim
import UniCore

/// 笔记里的 ```anim 演示、SVG 图、链到习题的地方显示做没做。
extension SelfTest {
    func noteBlocks(_ split: WorkspaceSplitController, doc: String) async throws {
        let ws = split.workspace
        guard let notes = ws.folder?.appendingPathComponent("Notes"), let e = ws.exercises(in: .document(doc)).first else { throw Stop(description: "没有题") }
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"200\" height=\"100\"><rect width=\"200\" height=\"100\" fill=\"#ff0000\"/><circle cx=\"100\" cy=\"50\" r=\"30\" fill=\"#0000ff\"/></svg>"
        try svg.write(to: notes.appendingPathComponent("图.svg"), atomically: true, encoding: .utf8)
        let link = ws.exerciseLink(e.id).absoluteString
        try "见 [第一题](\(link))，图：\n\n![](图.svg)\n\n```anim\n\(AnimText.examples[0])\n```\n\n末尾".write(to: notes.appendingPathComponent("演示.md"), atomically: true, encoding: .utf8)
        ws.refreshNotes()
        split.open(note: NoteRef(sourceID: NoteRoot.workspaceID, relPath: "演示.md"), push: false)
        guard await wait(8, { (split.detailTop as? MarkdownNoteViewController)?.editor?.bounds.height ?? 0 > 100 }),
              let v = (split.detailTop as? MarkdownNoteViewController)?.editor else { throw Stop(description: "笔记没打开") }

        // SVG：画之前是占位，画好了换上
        let data = Data(svg.utf8)
        check(await wait(10) { SVGPictures.shared.picture(data, ready: {}) != nil }, "SVG 画得出来")
        if let i = SVGPictures.shared.picture(data, ready: {}) {
            check(abs(i.size.width - 200) < 1 && abs(i.size.height - 100) < 1, "大小是它自己写的", "\(i.size)")
            let (middle, corner) = (pixel(i, 0.5, 0.5), pixel(i, 0.05, 0.1))
            check(middle.b > 200 && middle.r < 60 && corner.r > 200 && corner.b < 60, "颜色、位置对", "中间 \(middle)，角上 \(corner)")
        }
        check(SVGPictures.shared.picture(Data("<svg 坏的".utf8), ready: {}) == nil, "坏的 SVG 不当图")

        // 动画块
        func block() -> AnimBlockView? { v.subviews.compactMap { $0 as? AnimBlockView }.first }
        check(await wait { (block()?.bounds.height ?? 0) > 80 }, "演示块盖在正文里", "\(block()?.frame ?? .zero)")
        guard let b = block() else { return }
        await pause(0.4)
        shot("26-演示与 SVG")
        let last = b.player.lastStep
        check(last >= 2 && b.player.step == 0, "停在第 0 步")
        b.player.walk(by: 1)
        await pause(0.7)
        check(b.player.step == 1, "下一步")
        b.player.scrub(to: last - 1)
        b.player.togglePlay()
        check(await wait(5) { b.player.step == last && !b.player.playing }, "播放：走到最后一步自己停", "第 \(b.player.step) 步，播放中 \(b.player.playing)")
        if let s = v.superview as? UIScrollView { s.contentOffset.y = max(0, s.contentSize.height - s.bounds.height + s.adjustedContentInset.bottom) }
        await pause(0.4)
        shot("26a-演示最后一步")

        // 链到习题的地方：没做 → 做对
        func mark() -> String? { ExerciseLinkMarks.linkInfo(link, workspace: ws)?.symbolName }
        check(v.resolveLink?(link)?.symbolName == "circle" && mark() == "circle", "没做过的题：空心圆", mark() ?? "没有")
        let deck = ExerciseDeck.shared(scope: .document(doc), workspace: ws, entering: true)
        deck.present(exerciseId: e.id, mode: .practice, filter: nil, tag: nil)
        split.open(exercises: .document(doc), at: e.id, push: false)
        if let x = split.detailTop as? ExerciseViewController {
            _ = await wait { x.view.window != nil && x.deck.current?.id == e.id }
            x.toggle("A")
            x.submit()
            check(await wait { mark() == "checkmark.circle.fill" }, "做对了：换成对勾", mark() ?? "没有")
        }
        check(ExerciseLinkMarks.linkInfo("unireader://open?ex=00000000-0000-0000-0000-000000000000", workspace: ws)?.exists == false, "没有的题画灰")
    }

    private func pixel(_ i: UIImage, _ x: CGFloat, _ y: CGFloat) -> (r: Int, g: Int, b: Int) {
        var p = [UInt8](repeating: 0, count: 4)
        guard let cg = i.cgImage, let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (0, 0, 0) }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        c.draw(cg, in: CGRect(x: -x * w, y: -(1 - y) * h, width: w, height: h))
        return (Int(p[0]), Int(p[1]), Int(p[2]))
    }
}
#endif
