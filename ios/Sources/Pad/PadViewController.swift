import Combine
import UIKit
import UniCore

/// 输入板：手机 / iPad 显示 Mac 正在看的那一篇，写的字当场到 Mac 上（安卓「模式 2」的 iOS 版，`PROTOCOL.md`）。
/// Mac 是唯一真源：页图、笔迹、笔、位置都由它下发；这里只显示、把操作送过去，本机什么都不存。
/// 阅读区就是平时那个 `ReaderView`，换成远端的页图（`PadPages`）和远端的落笔（`PadInk`）。
@MainActor
final class PadViewController: UIViewController {
    private(set) var link: PadLink
    private(set) var session: DocSession?
    private(set) var reader: ReaderView?
    private(set) var ink: PadInk?
    let radial = PadRadialView()
    /// 连上过一次（配对码是对的）：记进「连过的 Mac」。
    var onFirstConnect: () -> Void = {}
    /// 配对码不对（Mac 上重置过）。
    var onRejected: () -> Void = {}

    private var pens: [PenPreset] = [], penIndex = 0
    private var tool: ReaderTool = .read
    private var eraser: (radius: Double, mode: EraserMode) = (0.02, .partial)
    private var relative = false
    private var canvas: (on: Bool, margin: Double) = (false, 0)
    private struct Entry { var id, title, ws: String }
    private var docs: [Entry] = [], selectedDoc = "", following = true
    private var library: (ws: String, list: [(id: String, title: String, open: Bool)]) = ("", [])
    /// Mac 眼下显示的是什么：0 = PDF，其余这里还显示不了；`padOpen` = 开着第几张草稿纸（-1 = 没有）。
    private var kind = 0, padOpen = -1
    private var everConnected = false, resend = false
    private var bag = Set<AnyCancellable>()

    init(target: PadPairing.Target, name: String) {
        link = PadLink(target: target)
        super.init(nibName: nil, bundle: nil)
        title = name
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    // MARK: 界面

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: L("Disconnect"), image: UIImage(systemName: "xmark"), primaryAction: UIAction { [weak self] _ in self?.leave() })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: L("Documents"), image: UIImage(systemName: "doc.on.doc"),
                                                            menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.docMenu() ?? []) }]))
        radial.frame = view.bounds
        radial.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(radial)
        link.onState = { [weak self] in self?.stateChanged($0) }
        link.onMessage = { [weak self] in self?.received($0) }
        for (name, f) in [(UIApplication.didEnterBackgroundNotification, { [weak self] in self?.link.suspend() }),
                          (UIApplication.willEnterForegroundNotification, { [weak self] in self?.link.connectNow() })] as [(Notification.Name, () -> Void)] {
            NotificationCenter.default.publisher(for: name).sink { _ in f() }.store(in: &bag)
        }
        refresh()
        link.connect()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(false, animated: animated)
        UIApplication.shared.isIdleTimerDisabled = true   // 当写字板放着，别自己锁屏
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func leave() {
        close()
        dismiss(animated: true)
    }

    func close() {
        reader?.teardown()
        link.close()
    }

    private func stateChanged(_ s: PadLink.State) {
        switch s {
        case .connected:
            resend = ink != nil
            link.send(["type": "mode", "mode": Self.mode(tool)])
            reportWidth()
            if !everConnected { everConnected = true; onFirstConnect() }
        case .rejected: onRejected()
        case .lost, .connecting: radial.close()   // Mac 不会补发「收起」
        }
        refresh()
    }

    /// 标题、状态、盖在页面上的提示、工具条。
    private func refresh() {
        let connected = link.state == .connected
        if let now = docs.first(where: { $0.id == selectedDoc }), !now.title.isEmpty { title = now.title }
        navigationItem.subtitle = connected ? nil : link.state == .connecting ? L("Connecting…") : L("Reconnecting…")
        var c: UIContentUnavailableConfiguration?
        if !connected, reader == nil {
            c = .loading()
            c?.text = everConnected || link.state == .lost ? L("Can’t reach the Mac. Trying again…") : L("Connecting…")
            if link.state == .lost { c?.secondaryText = L("Make sure the pad service is on in UniReader on the Mac, and both are on the same network.") }
        } else if connected, kind != 0 || padOpen >= 0 {
            c = .empty()
            c?.image = UIImage(systemName: padOpen >= 0 ? "scribble" : "macbook")
            c?.text = padOpen >= 0 ? L("A scratch paper is open on the Mac.") : L("What the Mac is showing can’t be shown here yet.")
            c?.secondaryText = L("Open a PDF on the Mac, or pick one here.")
            if padOpen >= 0 {
                c?.button = .bordered()
                c?.button.title = L("Close It on the Mac")
                c?.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.link.send(["type": "scratchOpen", "index": -1]) }
            }
        } else if connected, reader == nil {
            c = .empty()
            c?.image = UIImage(systemName: "doc.text")
            c?.text = L("No PDF is open on the Mac.")
        }
        reader?.isHidden = c != nil
        contentUnavailableConfiguration = c
        toolbarItems = c == nil ? tools() : []
    }

    // MARK: Mac 下发

    private func received(_ m: [String: Any]) {
        func int(_ k: String) -> Int { (m[k] as? NSNumber)?.intValue ?? 0 }
        func num(_ k: String) -> Double { (m[k] as? NSNumber)?.doubleValue ?? 0 }
        let list = m["list"] as? [[String: Any]] ?? []
        switch m["type"] as? String {
        case "layout": show(key: m["v"] as? String ?? "", sizes: (m["pages"] as? [[NSNumber]] ?? []).map { $0.map(\.doubleValue) })
        case "viewport": if reader?.session.liveStroke == nil { session?.emitAnchor(page: int("page"), frac: num("frac"), origin: "pad") }   // 正写着不跟
        case "strokes", "strokesAppend":
            let append = m["type"] as? String == "strokesAppend"
            ink?.received(list, ack: (m["ackRel"] as? NSNumber)?.uint32Value ?? 0, append: append, reconnected: resend && !append)
            if !append { resend = false }
        case "pens":
            pens = list.map { PenPreset(name: "", color: .parse($0["color"] as? String), width: ($0["w"] as? NSNumber)?.doubleValue ?? 8,
                                        type: PenBrushType(rawValue: $0["t"] as? String ?? "") ?? .ballpoint) }
            use(pen: int("active"))
        case "pen": use(pen: int("index"))
        case "mode": use(tool: Self.tool(m["mode"] as? String ?? ""), tell: false)
        case "inkCancel": ink?.inkCancelled()
        case "radial": radialChanged(m, page: int("page"), at: (num("cx"), num("cy")), items: m["items"] as? [[String: Any]] ?? [], highlight: int("highlight"))
        case "pressRing": radial.showRing(at: InkWire.flag(m, "on") ? point(page: int("page"), num("nx"), num("ny")) : nil)
        case "eraser":
            eraser = (num("size"), int("mode") == 0 ? .stroke : .partial)
            ink?.eraser = eraser
        case "relInk":
            relative = InkWire.flag(m, "on")
            ink?.relativeWidth = relative
        case "canvas":
            canvas = (InkWire.flag(m, "on"), num("margin"))
            applyCanvas()
        case "docs":
            docs = list.map { Entry(id: $0["id"] as? String ?? "", title: $0["title"] as? String ?? "", ws: $0["ws"] as? String ?? "") }
            selectedDoc = m["selected"] as? String ?? ""
            following = InkWire.flag(m, "following")
            refresh()
        case "library":
            library = (m["ws"] as? String ?? "", list.map { ($0["id"] as? String ?? "", $0["title"] as? String ?? "", InkWire.flag($0, "open")) })
        case "boards":
            kind = int("kind")
            refresh()
        case "scratchpads":
            padOpen = int("open") == 0xFFFF ? -1 : int("open")
            refresh()
        default: break   // 目录、批注、习题、画板……还没接（`docs/IOS-PLAN.md §6`）
        }
    }

    /// 换了一篇（同一篇重发不理：重连时 Mac 会再发一次）。
    private func show(key: String, sizes: [[Double]]) {
        guard !key.isEmpty, key != session?.contentHash || reader == nil else { return }
        reader?.teardown()
        reader?.removeFromSuperview()
        let s = DocSession()
        guard let pages = PadPages(target: link.target, version: key, sizes: sizes) else { return }
        s.contentHash = key
        s.remotePages = pages
        s.inkLayers = [InkLayer(id: InkLayer.defaultID, name: "", colorKey: "gray", sortOrder: 0)]   // Mac 只发看得见的笔迹，这里一层就够；没有图层什么都不画
        s.canvasMode = canvas.on
        s.onAnchorChanged = { [weak self] a in
            // 只报本机滑出来的；跟着 Mac 走的不回报，免得来回传
            guard a.origin == "mac" else { return }
            self?.link.realtime(["type": "scroll", "page": a.page, "frac": a.frac, "t": CACurrentMediaTime() * 1000])
        }
        let up = PadInk(link: link, session: s)
        up.eraser = eraser
        up.relativeWidth = relative
        let v = ReaderView(session: s, app: .shared, workspace: nil)
        v.uplink = up
        v.fingerDraws = InkPrefs.fingerDraws
        if pens.indices.contains(penIndex) { v.pen = pens[penIndex] }
        v.tool = tool
        v.onSetup = { [weak self] in self?.applyCanvas(); self?.reportWidth() }
        s.$readZoom.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reportWidth() }.store(in: &bag)
        v.frame = view.bounds
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(v, at: 0)
        setContentScrollView(v.scrollView)
        (session, ink, reader) = (s, up, v)
        radial.close()
        refresh()
    }

    /// 本机一页显示多宽（点）：Mac 判长按、选笔盘的扇区要按它换算。
    private func reportWidth() {
        guard let r = reader, r.didSetup else { return }
        link.send(["type": "padGeom", "pageW": Double(r.pageW)])
    }

    /// 页边能不能写、留多宽：Mac 定。
    private func applyCanvas() {
        guard let r = reader, let s = session, r.didSetup else { return }
        let margin = canvas.on ? canvas.margin : 0
        guard s.canvasMode != canvas.on || abs(r.canvasMarginState - margin) > 0.0001 else { return }
        let at = s.scrollAnchor
        r.relayout {
            s.canvasMode = canvas.on
            r.canvasMarginState = margin
            r.layoutDocument()
            r.scroll(toPage: at?.page ?? s.currentPageIndex, frac: at?.frac ?? 0, hfrac: CGFloat(margin))   // 页留在原处，页边在屏幕外
        }
    }

    // MARK: 长按选笔盘

    private func point(page: Int, _ nx: Double, _ ny: Double) -> CGPoint? {
        reader.map { r in r.convert(r.displayPoint(ofDoc: r.docPoint(page: page, nx: CGFloat(nx), ny: CGFloat(ny))), to: radial) }
    }

    private func radialChanged(_ m: [String: Any], page: Int, at c: (Double, Double), items: [[String: Any]], highlight: Int) {
        guard InkWire.flag(m, "open"), let p = point(page: page, c.0, c.1) else { radial.close(); return }
        if !radial.isOpen { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        radial.open(items.map(Self.radialItem), at: p, highlight: highlight)
    }

    private static func radialItem(_ d: [String: Any]) -> PadRadialView.Item {
        func symbol(_ n: String, _ label: String) -> PadRadialView.Item { .init(image: UIImage(systemName: n), label: label) }
        switch d["kind"] as? String {
        case "erase": return symbol("eraser", L("Eraser"))
        case "page": return symbol("arrow.up.and.down", L("Scroll"))
        case "scratchAdd": return symbol("scribble", L("New Scratch Paper"))
        case "textNote": return symbol("text.bubble", L("Note"))
        default:
            let p = PenPreset(name: "", color: .parse(d["color"] as? String), width: 8, type: PenBrushType(rawValue: d["t"] as? String ?? "") ?? .ballpoint)
            return .init(image: InkToolbar.image(p), label: p.type.label)
        }
    }

    // MARK: 工具条

    private static func mode(_ t: ReaderTool) -> String {
        switch t { case .read: "page"; case .write: "note"; case .erase: "erase"; case .lasso: "lasso" }
    }

    /// 框选还没接：Mac 切到框选时这里先当翻页。
    private static func tool(_ m: String) -> ReaderTool { m == "note" ? .write : m == "erase" ? .erase : .read }

    /// - tell: 本机点的要告诉 Mac；Mac 发来的不回。
    func use(tool t: ReaderTool, tell: Bool = true) {
        tool = t
        reader?.tool = t
        if tell { link.send(["type": "mode", "mode": Self.mode(t)]) }
        toolbarItems = contentUnavailableConfiguration == nil ? tools() : []
    }

    private func use(pen i: Int) {
        guard pens.indices.contains(i) else { return }
        penIndex = i
        reader?.pen = pens[i]
        toolbarItems = contentUnavailableConfiguration == nil ? tools() : []
    }

    func pick(pen i: Int) {
        link.send(["type": "pen", "index": i])
        use(pen: i)
        use(tool: .write)
    }

    private func tools() -> [UIBarButtonItem] {
        func item(_ title: String, _ image: UIImage?, on: Bool = false, _ f: @escaping (PadViewController) -> Void) -> UIBarButtonItem {
            let b = UIBarButtonItem(title: title, image: image, primaryAction: UIAction(title: title, image: image) { [weak self] _ in if let self { f(self) } })
            b.isSelected = on
            return b
        }
        var out = [item(L("Scroll"), UIImage(systemName: "arrow.up.and.down.and.arrow.left.and.right"), on: tool == .read) { $0.use(tool: .read) }]
        let finger = UIAction(title: L("Draw with Finger"), image: UIImage(systemName: "hand.draw"), state: InkPrefs.fingerDraws ? .on : .off) { [weak self] _ in
            InkPrefs.fingerDraws.toggle()
            self?.reader?.fingerDraws = InkPrefs.fingerDraws
            self?.refresh()
        }
        if traitCollection.horizontalSizeClass == .compact {
            if pens.indices.contains(penIndex) {   // 窄屏放不下几支笔：收进一个菜单
                let picks = pens.enumerated().map { i, p in
                    UIAction(title: p.type.label, image: InkToolbar.image(p), state: i == penIndex ? .on : .off) { [weak self] _ in self?.pick(pen: i) }
                }
                let b = UIBarButtonItem(title: L("Pen"), image: InkToolbar.image(pens[penIndex]),
                                        menu: UIMenu(children: [UIMenu(options: .displayInline, children: picks), finger]))
                b.isSelected = tool == .write
                out.append(b)
            }
        } else {
            out += pens.enumerated().map { i, p in item(p.type.label, InkToolbar.image(p), on: tool == .write && i == penIndex) { $0.pick(pen: i) } }
        }
        out.append(item(L("Eraser"), UIImage(systemName: "eraser"), on: tool == .erase) { $0.use(tool: .erase) })
        out.append(.flexibleSpace())
        if traitCollection.horizontalSizeClass != .compact {
            let b = UIBarButtonItem(primaryAction: finger)
            b.isSelected = InkPrefs.fingerDraws
            out += [b, .flexibleSpace()]
        }
        out.append(item(L("Undo"), UIImage(systemName: "arrow.uturn.backward")) { $0.reader?.undoStep(redo: false) })
        out.append(item(L("Redo"), UIImage(systemName: "arrow.uturn.forward")) { $0.reader?.undoStep(redo: true) })
        return out
    }

    // MARK: 看哪一篇

    /// Mac 上开着的标签（切过去）、跟着 Mac 走、书库里没打开的（请 Mac 打开）。
    private func docMenu() -> [UIMenuElement] {
        let many = Set(docs.map(\.ws)).count > 1
        let open = docs.map { d in
            UIAction(title: d.title, subtitle: many ? d.ws : nil, state: d.id == selectedDoc ? .on : .off) { [weak self] _ in self?.link.send(["type": "selectDoc", "id": d.id]) }
        }
        let follow = UIAction(title: L("Follow the Mac"), image: UIImage(systemName: "macbook"), state: following ? .on : .off) { [weak self] _ in
            self?.link.send(["type": "selectDoc", "id": ""])
        }
        let rest = library.list.filter { !$0.open }.map { d in
            UIAction(title: d.title) { [weak self] _ in self?.link.send(["type": "openDoc", "id": d.id]) }
        }
        return [follow, UIMenu(options: .displayInline, children: open)]
            + (rest.isEmpty ? [] : [UIMenu(title: L("Open from Library"), subtitle: library.ws, image: UIImage(systemName: "books.vertical"), children: rest)])
    }
}
