import UIKit
import UniCore

/// 「设置原题区域…」：在题目所在的整页上拖一个框，看原题时只显示框里那块。规则同 Mac（`ExerciseRegionDraft`），
/// 触屏的手法不同：框一直在，拖边 / 角改大小、按住框里挪动；框外是滚动，两指缩放。
@MainActor
final class ExerciseRegionViewController: UIViewController, UIScrollViewDelegate {
    typealias Done = (_ region: [Double]?, _ next: [[Double]]?, _ skip: [Int]?) -> Void

    private let documentId: String, firstPage: Int
    private let workspace: WorkspaceManager
    private let done: Done
    private(set) var draft: ExerciseRegionDraft
    private var images: [UIImage?]
    private var requested: Set<Int> = [0]

    private let scroll = UIScrollView(), content = UIView()
    private(set) var canvases: [ExerciseRegionCanvas] = []
    private var headers: [UIStackView] = []
    private var laidOutWidth: CGFloat = 0
    /// 页图出多宽（像素）：放大两三倍框边仍清楚，几页一起也不占太多内存。
    private static let renderWidth = 1600

    /// 先渲起始页，渲出来再弹（文件不在这台设备上就说一声）。保存后 `done`；三样都是 nil = 用整页。
    static func present(_ e: Exercise, workspace ws: WorkspaceManager, from vc: UIViewController, done: @escaping Done) {
        func missing() { Alerts.tell(L("The PDF it comes from is not on this device."), in: vc) }
        guard let doc = e.documentId, let page = e.page else { return missing() }
        ExerciseOriginal.pageImage(documentId: doc, page: page, workspace: ws, pixelWidth: renderWidth) { [weak vc] img in
            guard let vc, vc.viewIfLoaded?.window != nil else { return }
            guard let img else { return missing() }
            let nav = UINavigationController(rootViewController: ExerciseRegionViewController(e, documentId: doc, page: page, first: img, workspace: ws, done: done))
            nav.modalPresentationStyle = .fullScreen
            vc.present(nav, animated: true)
        }
    }

    private init(_ e: Exercise, documentId: String, page: Int, first: UIImage, workspace: WorkspaceManager, done: @escaping Done) {
        self.documentId = documentId
        firstPage = page
        self.workspace = workspace
        self.done = done
        var d = ExerciseRegionDraft(page: page, pageCount: workspace.document(id: documentId)?.pageCount ?? 0,
                                    region: e.payload.region, next: e.payload.nextRegions, skip: e.payload.skipPages)
        if d.boxes[0] == nil { d.boxes[0] = CGRect(x: 0.05, y: 0.3, width: 0.9, height: 0.3) }   // 手指不好凭空画框：先放一个
        draft = d
        images = [first] + [UIImage?](repeating: nil, count: d.maxPages - 1)
        super.init(nibName: nil, bundle: nil)
        title = L("Set Question Area")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .save, primaryAction: UIAction { [weak self] _ in self?.save() })
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.delegate = self
        scroll.maximumZoomScale = 8
        view.addSubview(scroll)
        scroll.addSubview(content)
        for i in 0..<draft.maxPages {
            let c = ExerciseRegionCanvas()
            c.region = draft.boxes[i]
            c.accessibilityLabel = String(format: L("Page %d"), firstPage + i + 1)
            c.onChange = { [weak self, weak c] in
                self?.draft.boxes[i] = c?.region
                self?.refresh()
            }
            scroll.panGestureRecognizer.require(toFail: c.pan)   // 按在框上是拖框，别处才滚动
            canvases.append(c)
            headers.append(header(i))
            content.addSubview(c)
            content.addSubview(headers[i])
        }
        refresh()
        loadImages()
    }

    /// 选了几页时每页上面一行：「第 N 页」+「不显示这一页」。
    private func header(_ i: Int) -> UIStackView {
        let l = UILabel()
        l.text = String(format: L("Page %d"), firstPage + i + 1)
        l.font = .preferredFont(forTextStyle: .headline)
        var cfg = UIButton.Configuration.plain()
        cfg.title = L("Don’t show this page")
        cfg.imagePadding = 6
        cfg.baseForegroundColor = .label
        cfg.contentInsets.trailing = 0
        let b = UIButton(configuration: cfg, primaryAction: UIAction { [weak self] _ in
            self?.draft.skipped[i].toggle()
            self?.refresh()
        })
        b.configurationUpdateHandler = { [weak self] b in
            b.configuration?.image = UIImage(systemName: self?.draft.skipped[i] == true ? "checkmark.square.fill" : "square")
        }
        let row = UIStackView(arrangedSubviews: [l, UIView(), b])
        row.alignment = .center
        return row
    }

    // MARK: 摆放

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if view.bounds.width != laidOutWidth { layoutPages() }
    }

    /// 从上到下摆选着的几页，宽度塞满屏幕（大屏上不超过 900）；还没渲出来的页先按起始页的比例。
    private func layoutPages() {
        guard view.bounds.width > 0 else { return }
        laidOutWidth = view.bounds.width
        scroll.zoomScale = 1
        func aspect(_ img: UIImage?) -> CGFloat? { img.flatMap { $0.size.width > 0 ? $0.size.height / $0.size.width : nil } }
        let room = view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right
        let w = min(room - 40, 900), x = (room - w) / 2, many = draft.shown > 1
        var y: CGFloat = 16
        for i in canvases.indices {
            canvases[i].isHidden = i >= draft.shown
            headers[i].isHidden = i >= draft.shown || !many
            guard i < draft.shown else { continue }
            if many {
                headers[i].frame = CGRect(x: x, y: y, width: w, height: 44)
                y += 44
            }
            let h = (w * (aspect(images[i]) ?? aspect(images[0]) ?? 1.4)).rounded()
            canvases[i].frame = CGRect(x: x, y: y, width: w, height: h)
            y += h + 24
        }
        content.frame = CGRect(x: 0, y: 0, width: room, height: y)
        scroll.contentSize = content.bounds.size
    }

    private func loadImages() {
        canvases[0].image = images[0]
        for i in 0..<draft.shown where requested.insert(i).inserted {
            ExerciseOriginal.pageImage(documentId: documentId, page: firstPage + i, workspace: workspace, pixelWidth: Self.renderWidth) { [weak self] img in
                guard let self, let img else { return }
                self.images[i] = img
                self.canvases[i].image = img
                self.layoutPages()
            }
        }
    }

    func viewForZooming(in s: UIScrollView) -> UIView? { content }
    func scrollViewDidZoom(_ s: UIScrollView) { for c in canvases { c.zoom = s.zoomScale } }

    // MARK: 选几页、保存

    private func pagesTitle(_ n: Int) -> String {
        n == 1 ? String(format: L("Page %d only"), firstPage + 1) : String(format: L("Pages %d–%d"), firstPage + 1, firstPage + n)
    }

    private func refresh() {
        for (i, c) in canvases.enumerated() { c.excluded = draft.shown > 1 && draft.skipped[i] }
        for h in headers { (h.arrangedSubviews.last as? UIButton)?.setNeedsUpdateConfiguration() }
        navigationItem.rightBarButtonItem?.isEnabled = draft.canSave
        var items = [UIBarButtonItem.flexibleSpace(), UIBarButtonItem(title: L("Use Whole Page"), primaryAction: UIAction { [weak self] _ in self?.finish(nil, nil, nil) })]
        if draft.maxPages > 1 {
            items.insert(UIBarButtonItem(title: pagesTitle(draft.shown), menu: UIMenu(children: (1...draft.maxPages).map { n in
                UIAction(title: pagesTitle(n), state: n == draft.shown ? .on : .off) { [weak self] _ in self?.setPages(n) }
            })), at: 0)
        }
        setToolbarItems(items, animated: false)
        navigationController?.setToolbarHidden(false, animated: false)
    }

    func setPages(_ n: Int) {
        let grew = n > draft.shown
        draft.setShown(n)
        for i in 0..<draft.shown where canvases[i].region != draft.boxes[i] { canvases[i].region = draft.boxes[i] }
        layoutPages()
        loadImages()
        refresh()
        // 接上的那页露出来，上一页的底也还看得到一截
        guard grew else { return }
        let inset = scroll.adjustedContentInset, room = scroll.bounds.height - inset.top - inset.bottom
        let top = headers[draft.shown - 1].frame.minY - room * 0.3
        scroll.setContentOffset(CGPoint(x: 0, y: max(0, min(top, scroll.contentSize.height - room)) - inset.top), animated: true)
    }

    func toggleSkip(_ i: Int) {
        draft.skipped[i].toggle()
        refresh()
    }

    func save() {
        guard draft.canSave else { return }
        let r = draft.result
        finish(r.region, r.next, r.skip)
    }

    private func finish(_ region: [Double]?, _ next: [[Double]]?, _ skip: [Int]?) {
        let done = done
        dismiss(animated: true) { done(region, next, skip) }
    }
}

/// 一页 + 一个能拖的框。框外压暗；框线与四角跟着放大倍率折回，屏幕上一样粗细。
@MainActor
final class ExerciseRegionCanvas: UIView, UIGestureRecognizerDelegate {
    var image: UIImage? { didSet { picture.image = image } }
    /// 归一化的框（左上原点）。
    var region: CGRect? { didSet { redraw() } }
    /// 这一页不进原题图：整页压暗、不接手势。
    var excluded = false { didSet { redraw() } }
    var zoom: CGFloat = 1 { didSet { if zoom != oldValue { redraw() } } }
    var onChange: () -> Void = {}
    let pan = UIPanGestureRecognizer()

    private let picture = UIImageView()
    private let dim = QuietShapeLayer(), line = QuietShapeLayer(), knobs = QuietShapeLayer()
    private var drag: ExerciseRegionDrag?
    /// 离边多近算按在边上（屏幕点）。
    private static let slack: CGFloat = 24

    init() {
        super.init(frame: .zero)
        backgroundColor = .white   // 页图还在渲：先垫白底，框照样能拖
        isAccessibilityElement = true
        addSubview(picture)
        dim.fillRule = .evenOdd
        dim.fillColor = UIColor.black.withAlphaComponent(0.4).cgColor
        line.fillColor = nil
        knobs.fillColor = UIColor.white.cgColor
        for l in [dim, line, knobs] { layer.addSublayer(l) }
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pan.addTarget(self, action: #selector(panned))
        addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = bounds
        redraw()
    }

    /// 贴着页边的框，手指按在页外一点也算按在边上。
    override func point(inside p: CGPoint, with event: UIEvent?) -> Bool { bounds.insetBy(dx: -Self.slack / zoom, dy: -Self.slack / zoom).contains(p) }

    private func box(_ r: CGRect) -> CGRect { CGRect(x: r.minX * bounds.width, y: r.minY * bounds.height, width: r.width * bounds.width, height: r.height * bounds.height) }

    private func redraw() {
        let page = UIBezierPath(rect: bounds)
        line.isHidden = excluded || region == nil
        knobs.isHidden = line.isHidden
        guard !excluded, let region else {
            dim.path = excluded ? page.cgPath : nil
            return
        }
        let r = box(region), px = 1 / zoom
        page.append(UIBezierPath(rect: r))
        dim.path = page.cgPath
        line.strokeColor = tintColor.cgColor
        line.lineWidth = 2 * px
        line.path = UIBezierPath(rect: r.insetBy(dx: -px, dy: -px)).cgPath   // 画在框外侧，不压住边上的字
        knobs.strokeColor = tintColor.cgColor
        knobs.lineWidth = 2 * px
        let dots = UIBezierPath(), k = 7 * px
        for c in [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)] {
            dots.append(UIBezierPath(ovalIn: CGRect(x: c.x - k, y: c.y - k, width: 2 * k, height: 2 * k)))
        }
        knobs.path = dots.cgPath
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        redraw()
    }

    /// 手指落在 `p`：按在框（或它的边）上才接，否则留给滚动。
    func grab(at p: CGPoint) -> Bool {
        guard !excluded, let region else { return false }
        drag = ExerciseRegionDrag(at: p, box: box(region), slack: Self.slack / zoom, start: region)
        return drag != nil
    }

    func drag(by t: CGPoint) {
        guard let drag else { return }
        region = drag.moved(t.x / max(bounds.width, 1), t.y / max(bounds.height, 1))
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === pan else { return super.gestureRecognizerShouldBegin(g) }
        // 判定时手指已经挪了几点：退回落下的那一点
        let p = pan.location(in: self), t = pan.translation(in: self)
        return grab(at: CGPoint(x: p.x - t.x, y: p.y - t.y))
    }

    @objc private func panned() {
        drag(by: pan.translation(in: self))
        guard pan.state == .ended || pan.state == .cancelled else { return }
        drag = nil
        onChange()
    }
}
