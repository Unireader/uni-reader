#if DEBUG
import AppKit
import UniCore

/// 自测用的测试数据。
enum Fixtures {
    /// 生成一份每页都是真文字（有文字层，能拖选）的 PDF：A4，页眉 + 三十多行中英混排。
    /// 第 p 页第 l 行末尾的数是 `p * 100 + l`（搜「lazy dog 1233」命中第 13 页）。
    /// `outline`：一级大纲的各项标题（第 i 项指向第 `i % pages` 页）。用 CoreGraphics 建 PDF 时写进去——
    /// macOS 26 上 `PDFDocument` 设了 `outlineRoot` 再 `write` 出去的文件里没有大纲（2026-12-10 实测）。
    static func makeTextPDF(at url: URL, pages: Int, outline: [String] = []) throws {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { throw SelfTestFailure("建不了 PDF") }
        let font = CTFontCreateWithName("PingFang SC" as CFString, 12, nil)
        let head = CTFontCreateWithName("PingFang SC" as CFString, 18, nil)
        for p in 0..<pages {
            ctx.beginPDFPage(nil)
            let s = NSMutableAttributedString(string: "第 \(p + 1) 页　自测用的文字\n\n",
                                              attributes: [kCTFontAttributeName as NSAttributedString.Key: head])
            for line in 0..<34 {
                s.append(NSAttributedString(
                    string: "第 \(line + 1) 行：UniReader 自测，The quick brown fox jumps over the lazy dog \(p * 100 + line)。\n",
                    attributes: [kCTFontAttributeName as NSAttributedString.Key: font]))
            }
            let setter = CTFramesetterCreateWithAttributedString(s)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0),
                                                 CGPath(rect: box.insetBy(dx: 50, dy: 50), transform: nil), nil)
            CTFrameDraw(frame, ctx)
            ctx.endPDFPage()
        }
        if !outline.isEmpty {
            let kids: [[String: Any]] = outline.enumerated().map { i, t in
                [kCGPDFOutlineTitle as String: t, kCGPDFOutlineDestination as String: i % pages + 1]   // 页号 1 起
            }
            CGPDFContextSetOutline(ctx, [kCGPDFOutlineChildren as String: kids] as CFDictionary)
        }
        ctx.closePDF()
    }

    /// 「一页写满」：150 笔（每行 5 笔、30 行，每笔 60 点），归一化坐标。
    static func fullPageStrokes(page: Int, layer: UUID) -> [InkStroke] {
        (0..<150).map { k in
            let y0 = 0.06 + Double(k / 5) * 0.03, x0 = 0.08 + Double(k % 5) * 0.17
            let pts = (0..<60).map { i -> InkPoint in
                let t = Double(i) / 59
                return InkPoint(x0 + 0.15 * t, y0 + 0.008 * sin(t * 25), 0.4 + 0.3 * t)
            }
            return InkStroke(page: page, color: .defaultInk, width: 2.5, type: .ballpoint, points: pts, layerId: layer)
        }
    }

    /// 「按手写节奏连写」的一笔怎么写：笔点几个、按几批到、每批之间等多久、写完停多久再落下一笔。
    struct HandoffStroke: Equatable {
        /// 这一笔的笔点数（12~45）。
        var points: Int
        /// 落笔之后的笔点分几批到（每批 1~3 个，UDP 成批投递），加起来 = `points - 1`。
        var batches: [Int]
        /// 每批之后等多久（8~16ms）。
        var delays: [Double]
        /// 收笔后停多久再落下一笔（0 = 同一拍里收笔又落笔）。
        var gap: Double
    }

    /// 由种子算出 `count` 笔的写法（`inkHandoff` 用）。同一个种子出同一份，重跑时照着写同一遍。
    static func handoffPlan(seed: UInt64, count: Int) -> [HandoffStroke] {
        var rng = SplitMix64(seed: seed)
        return (0..<count).map { _ in
            let n = Int.random(in: 12...45, using: &rng)
            var batches: [Int] = [], delays: [Double] = []
            var i = 1
            while i < n {
                let m = min(n - i, Int.random(in: 1...3, using: &rng))
                batches.append(m)
                delays.append(Double.random(in: 0.008...0.016, using: &rng))
                i += m
            }
            let gap = [0, 0.004, 0.03, 0.08, 0.15][Int.random(in: 0...4, using: &rng)]
            return HandoffStroke(points: n, batches: batches, delays: delays, gap: gap)
        }
    }

    /// 一份写法的指纹（报告里写着：同一个种子两次跑出来应该一样）。FNV-1a，笔点数 / 批 / 微秒 / 毫秒逐个喂进去。
    static func fingerprint(_ plan: [HandoffStroke]) -> String {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        func feed(_ v: Int) {
            for b in withUnsafeBytes(of: Int64(v).littleEndian, Array.init) {
                h = (h ^ UInt64(b)) &* 0x100_0000_01B3
            }
        }
        for s in plan {
            feed(s.points)
            s.batches.forEach(feed)
            s.delays.forEach { feed(Int(($0 * 1_000_000).rounded())) }
            feed(Int((s.gap * 1000).rounded()))
        }
        return String(h, radix: 16)
    }
}
#endif
