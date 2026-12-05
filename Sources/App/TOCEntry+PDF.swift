import PDFKit
import UniCore

extension TOCEntry {
    /// 从 PDF 的 outlineRoot 递归构建目录树。
    /// `align` = 扫描页对齐参数表（没开传 nil）：开着时落点的页内比例按对齐后的页面算。
    static func build(from doc: PDFDocument, align: ScanAlignTable?) -> [TOCEntry] {
        guard let root = doc.outlineRoot else { return [] }
        func walk(_ o: PDFOutline) -> [TOCEntry] {
            var out: [TOCEntry] = []
            for i in 0..<o.numberOfChildren {
                guard let c = o.child(at: i) else { continue }
                var pageIndex: Int? = nil, frac = 0.0
                if let dest = c.destination, let page = dest.page {
                    let idx = doc.index(for: page)
                    if idx >= 0, idx < doc.pageCount {          // NSNotFound（=Int.max）等越界一律作废
                        pageIndex = idx
                        let b = page.bounds(for: PageBitmap.effectiveBox(page))
                        let y = dest.point.y
                        if y.isFinite, b.height > 0 { frac = min(max(0, Double((b.maxY - y) / b.height)), 1) }
                        // 对齐：落点过一道对齐变换再取纵向比例（x 没给就按页中线；旋转角很小，x 只影响零点几 pt）
                        if let pa = align?.page(idx), b.width > 0 {
                            let x = dest.point.x
                            let nx = (x.isFinite && x >= b.minX && x <= b.maxX) ? Double((x - b.minX) / b.width) : 0.5
                            let q = pa.toAligned(CGPoint(x: nx * pa.sw, y: frac * pa.sh))
                            frac = min(max(0, Double(q.y) / pa.sh), 1)
                        }
                    }
                }
                out.append(TOCEntry(label: (c.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                    pageIndex: pageIndex, frac: frac, children: walk(c)))
            }
            return out
        }
        return walk(root)
    }
}
