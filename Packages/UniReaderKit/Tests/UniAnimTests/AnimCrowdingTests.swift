import CoreGraphics
import Foundation
import Testing
@testable import UniAnim

/// anim 树类套件的版面挤不挤（`ANIM-BLOCK-PLAN.md` §16.4 第 1、4 条、§17.8 第 3 条，原写「待用户实测」）：
/// 平衡树带平衡因子 / 指针、十几个结点的树在窄宽度、30 个关键字的 B 树在窄宽度——同一步里的文字两两不压在一起，
/// 整体缩小后的字号不低于下限。「看得清、好不好看」那一半归观感。
@Suite struct AnimCrowdingTests {
    static let minFontSize: CGFloat = 8

    /// 一步里所有文字真正占的地方（按引擎自己的量字算字宽，再按对齐方式摆进它的框里——框往往比字宽）与字号。
    private func texts(_ f: AnimFrame) -> [(id: String, text: String, frame: CGRect, size: CGFloat)] {
        f.items.compactMap { item in
            guard case .text(let s, let fr, let size, let bold, _, let align, _) = item.shape, !s.isEmpty else { return nil }
            let m = AnimMetrics.measure(s, size: size, bold: bold, maxWidth: fr.width)
            let w = min(m.width, fr.width), h = min(m.height, fr.height)
            let x: CGFloat
            switch align {
            case .left: x = fr.minX
            case .center: x = fr.midX - w / 2
            case .right: x = fr.maxX - w
            }
            return (item.id, s, CGRect(x: x, y: fr.midY - h / 2, width: w, height: h), size)
        }
    }

    @Test(arguments: [
        "kit avl insert=[50, 30, 40, 20, 10, 60, 70, 65] delete=[40, 10]",
        "kit avl init=[8, 5, 11, 3, 7, 10, 12, 2, 4, 6, 9, 1] delete=[12]",
        "kit rbt insert=[10, 20, 30, 15, 25, 5, 1]",
        "kit bst init=[50, 30, 70, 20, 40, 60, 80, 35, 45, 65, 75, 85] delete=[50]",
        "kit btree order=3 init=[\((1...30).map(String.init).joined(separator: ","))] search=[30]",
    ])
    func textsDoNotOverlapAndStayReadable(source: String) throws {
        let run = AnimEngine.run(source)
        #expect(run.errors.isEmpty, "示例能跑：\(run.errors)")
        for width in [320.0, 560.0] {
            let layout = AnimLayout(run: run, width: CGFloat(width))
            var smallest = CGFloat.greatestFiniteMagnitude
            var overlaps: [String] = []
            for k in 0..<run.stepCount {
                let ts = texts(layout.frame(step: k))
                for t in ts { smallest = min(smallest, t.size) }
                for i in ts.indices { for j in ts.indices where j > i {
                    let a = ts[i].frame.insetBy(dx: 1, dy: 1), b = ts[j].frame.insetBy(dx: 1, dy: 1)
                    if a.intersects(b) { overlaps.append("第 \(k) 步 「\(ts[i].text)」×「\(ts[j].text)」") }
                } }
            }
            #expect(smallest >= Self.minFontSize, "宽 \(Int(width))：最小字号 \(smallest) ≥ \(Self.minFontSize)")
            if source.hasPrefix("kit btree order=3 init=[1,2,3"), width < 400 {
                // 2026-12-10 查出：30 个关键字的 B 树在 320 宽时下层相邻结点的关键字压在一起（如「20」×「24」）。
                // 改 B 树布局要连安卓一起改、重生成 anim 向量（`ANIM-BLOCK-PLAN.md` 跨端契约），等用户定；修好后这里会报「已知问题没再出现」
                withKnownIssue("窄宽度 30 个关键字的 B 树：相邻结点关键字重叠") {
                    #expect(overlaps.isEmpty, "宽 \(Int(width))：同一步里文字不压在一起（\(overlaps.prefix(3))）")
                }
            } else {
                #expect(overlaps.isEmpty, "宽 \(Int(width))：同一步里文字不压在一起（\(overlaps.prefix(3))）")
            }
        }
    }
}
