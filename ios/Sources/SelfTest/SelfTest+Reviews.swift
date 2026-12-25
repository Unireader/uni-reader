#if DEBUG
import UIKit
import UniCore

/// 回顾点（加、页边图钉、看完往后推、筛选、删）与自建目录（加、改、删回到 PDF 自带的）。
extension SelfTest {
    func reviews(_ vc: ReaderViewController, ws: WorkspaceManager, doc: String) async {
        guard let r = vc.reader else { return }
        let s = vc.session
        func find<T: UIView>(_ type: T.Type, in v: UIView?) -> T? { v.flatMap { v in v as? T ?? v.subviews.lazy.compactMap { find(type, in: $0) }.first } }
        func form() -> SmallFormViewController? { (vc.presentedViewController as? UINavigationController)?.topViewController as? SmallFormViewController }
        func fill(_ text: String) async -> Bool {
            guard await wait(4, { form()?.view.window != nil }), let f = form(), let field = find(UITextField.self, in: f.view) else { return false }
            check(f.navigationItem.rightBarButtonItem?.isEnabled == (field.text?.isEmpty == false), "必填的没填：不能保存")
            field.text = text
            f.changed()
            await pause(0.3)
            f.save()
            return await wait(4) { vc.presentedViewController == nil }
        }
        s.jump(page: 3, frac: 0, kind: .list)
        _ = await wait { s.currentPageIndex == 3 && !r.follower.isActive }
        if let split = vc.splitViewController, !split.isCollapsed,
           let library = (split.viewController(for: .primary) as? UINavigationController)?.viewControllers.first as? LibraryViewController {
            check(await wait(3) { library.selfTestDetail(doc) == "4 / 30" }, "书库和书并排：翻页后书库里的页码跟着变", library.selfTestDetail(doc) ?? "没有这一行")
        }
        ReviewMark.lastTag = ""
        r.onAddReview(3, 0.4)
        let filled = await fill("极限")
        check(filled && s.reviewMarks.count == 1 && ws.reviewMarks(documentId: doc).first?.tag == "极限", "加一个回顾点：落库、会话里也有")
        guard let m = s.reviewMarks.first else { return }
        check(await wait { r.pins[m.id] != nil }, "页左缘有图钉")
        check((r.pins[m.id]?.center.x ?? 999) < r.displayPageRect(3).minX + 40, "图钉在页的左边", "\(r.pins[m.id]?.center.x ?? -1)")
        await pause(0.3)
        shot("16a-回顾点")
        vc.showReview(m.id, from: r.pins[m.id] ?? vc.view)
        check(await wait(3) { (vc.presentedViewController as? UIAlertController)?.actions.count == 4 }, "点图钉：看完 / 编辑 / 删除")
        vc.presentedViewController?.dismiss(animated: false)
        _ = await wait { vc.presentedViewController == nil }

        try? ws.saveReviewMarks([ReviewMark(documentId: doc, page: 1, frac: 0, tag: "导数", remark: "链式法则", period: 3)])
        vc.showReviews()
        guard await wait(4, { ((vc.presentedViewController as? UINavigationController)?.topViewController as? ReviewListViewController)?.view.window != nil }),
              let list = (vc.presentedViewController as? UINavigationController)?.topViewController as? ReviewListViewController else { check(false, "回顾列表打开"); return }
        check(list.shown.map(\.tag) == ["极限", "导数"], "列表按期号排", "\(list.shown.map(\.tag))")
        await pause(0.4)
        shot("16b-回顾列表")
        let step = ReviewMark.advanceStep
        list.advance(list.shown[0])
        check(await wait { s.reviewMarks.first { $0.id == m.id }.map { $0.period == 1 + step && $0.reviews == 1 } ?? false }, "看完：期号往后推、记一次")
        ReviewListViewController.filter.tag = "导数"
        ws.postReviewsChanged([doc])
        check(await wait { list.shown.map(\.tag) == ["导数"] }, "按标签筛")
        ReviewListViewController.filter = ReviewFilter()
        list.dismiss(animated: false)
        _ = await wait { vc.presentedViewController == nil }
        _ = try? ws.deleteReviewMarks(ws.reviewMarks(documentId: doc))
        check(await wait { s.reviewMarks.isEmpty && r.pins[m.id] == nil }, "删掉：图钉也没了")

        // 自建目录：加了就优先用它；删光回到 PDF 自带的
        let own = s.pdfTOC.count
        r.onAddTOCEntry(3, 0.2)
        let named = await fill("我加的一节")
        check(named && s.tocIsCustom && s.toc.map(\.label) == ["我加的一节"] && s.toc.first?.pageIndex == 3, "加一项目录：目录换成自建的", "\(s.toc.map(\.label))")
        s.tocShowsPDF = true
        check(await wait { s.toc.count == own && s.toc.first?.label != "我加的一节" }, "切回 PDF 自带的目录", "\(s.toc.count) / \(own)")
        s.tocShowsPDF = false
        try? ws.replaceCustomTOC(documentId: doc, items: [])
        check(await wait { !s.tocIsCustom && s.toc.count == own }, "清空：回到 PDF 自带的")
    }
}
#endif
