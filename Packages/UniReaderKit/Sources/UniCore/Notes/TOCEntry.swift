import Foundation

/// PDF 目录项（可嵌套）。pageIndex + frac 用于跳转（页 + 页内归一化比例）。
///
/// `pageIndex` 是 optional：**坏书签**（destination 解不出目标页）为 nil，不可当成第 0 页。
/// 现实里的坏书签形态：outline 项写了个空 destination（`/Dest [null 0 0 0]` 之类），PDFKit 直接
/// 给 `destination == nil`；也见过 dest 的 page 不属于本文档（`doc.index(for:)` 返回 NSNotFound）。
/// 这类项一律 nil —— 不显示页码、不可跳转、不参与当前页追踪。
/// 从 PDF 读目录（`build(from:align:)`）要 PDFKit，在 App 的 `TOCEntry+PDF.swift`。
public struct TOCEntry: Identifiable {
    public var id: UUID = UUID()
    public let label: String
    public let pageIndex: Int?
    public let frac: Double
    public var children: [TOCEntry]
    public var childrenOrNil: [TOCEntry]? { children.isEmpty ? nil : children }

    /// 某页归属的章节名（先序里起点不晚于该页、页码最大的那项；并列取先序靠后 = 更深一层）。
    /// 与目录树的当前章节追踪同一口径。跳转历史里没有现成名字的条目靠它显示「落在哪一章」。
    /// 没有目录或没命中时返回空串。
    public static func chapterLabel(for page: Int, in entries: [TOCEntry]) -> String {
        var best: (page: Int, label: String)? = nil
        func walk(_ list: [TOCEntry]) {
            for e in list {
                if let p = e.pageIndex, p <= page, !(best.map { p < $0.page } ?? false) {
                    best = (p, e.label)
                }
                walk(e.children)
            }
        }
        walk(entries)
        return best?.label.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    public init(id: UUID = UUID(), label: String, pageIndex: Int?, frac: Double, children: [TOCEntry]) {
        self.id = id
        self.label = label
        self.pageIndex = pageIndex
        self.frac = frac
        self.children = children
    }
}
