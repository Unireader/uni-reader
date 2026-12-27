import Combine
import UIKit
import UniCore

/// 输入板：手机 / iPad 显示 Mac 正在看的东西，写的字当场到 Mac 上（安卓「模式 2」的 iOS 版，`PROTOCOL.md`）。
/// Mac 是唯一真源：页图、笔迹、笔、位置都由它下发；这里只显示、把操作送过去，本机什么都不存。
///
/// Mac 眼下开着什么，这里就换成什么：书页（平时那个 `ReaderView`，页图换成远端的）、草稿纸 / 画板（`ScratchPadView`）、
/// 笔记（只读）、习题（`PadExerciseView`）。习题也可以自己开一组，和 Mac 眼下显示的不是一回事。落笔都经 `PadInk`。
@MainActor
final class PadViewController: UIViewController {
    let link: PadLink
    /// 连上过一次（配对码是对的）：记进「连过的 Mac」。
    var onFirstConnect: () -> Void = {}
    /// 配对码不对（Mac 上重置过）。
    var onRejected: () -> Void = {}

    // 书页
    private(set) var session: DocSession?
    private(set) var reader: ReaderView?
    private(set) var ink: PadInk?
    private var docKey = "", docSizes: [[Double]] = []
    private var notesWire: [[String: Any]] = [], marksWire: [[String: Any]] = []
    /// Mac 那份批注（编号 → 正文）和书签：本机改了哪条，跟它一比就知道。
    private var noteTexts: [UUID: String] = [:], bookmarkIds = Set<UUID>()

    // 纸：书上的草稿纸，或整篇画板
    private(set) var pads: [ScratchPad] = [], openIndex = -1
    private(set) var canvas: ScratchPadView?
    private(set) var canvasSession: DocSession?
    private(set) var canvasInk: PadInk?
    private var canvasIsBoard = false
    private var boardPages: [BoardPage] = [], boardImages: [BoardImage] = []
    private var viewports: [UUID: ScratchViewport] = [:]
    private var viewportSave: DispatchWorkItem?

    // 笔记
    private(set) var note: PadNoteView?
    private var noteWire: [String: Any]?

    // 习题
    private(set) lazy var exercise = PadExerciseView(link: link)
    private(set) var exerciseGroups: [[String: Any]] = []
    /// 开着的那一组是跟着 Mac 开的（Mac 换走就收起），不是在这边自己挑的。
    private var exerciseFollows = false
    /// 正在眼前这道题的草稿纸上。
    var exerciseScratch = false { didSet { if exerciseScratch != oldValue { show() } } }

    /// Mac 眼下显示的是什么：0 = PDF、1 = 笔记、2 = 画板、3 = 习题。
    private(set) var kind = 0
    private(set) var boards: [Entry] = [], currentBoard = ""
    struct Entry { var id, title, ws: String }
    private(set) var docs: [Entry] = [], selectedDoc = "", following = true
    private(set) var library: (ws: String, list: [(id: String, title: String, open: Bool)]) = ("", [])

    let radial = PadRadialView()
    private(set) var pens: [PenPreset] = [], penIndex = 0
    private(set) var tool: ReaderTool = .read
    private var eraser: (radius: Double, mode: EraserMode) = (0.02, .partial)
    private var relative = false
    private var canvasMode: (on: Bool, margin: Double) = (false, 0)
    private var everConnected = false, resend = Set<ObjectIdentifier>()
    private var bag = Set<AnyCancellable>(), docBag = Set<AnyCancellable>()
    /// 换内容时几条消息前后脚到（纸、画板、页……）：攒一下再换，免得中间闪一下别的。
    private var showWork: DispatchWorkItem?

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
        navigationItem.rightBarButtonItems = [
            menuButton(L("More"), "ellipsis") { $0.moreMenu() },
            menuButton(L("Documents"), "doc.on.doc") { $0.docMenu() },
        ]
        embed(exercise)
        exercise.onChange = { [weak self] in self?.exerciseChanged() }
        radial.frame = view.bounds
        radial.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(radial)
        view.sendSubviewToBack(exercise)
        link.onState = { [weak self] in self?.stateChanged($0) }
        link.onMessage = { [weak self] in self?.received($0) }
        for (name, f) in [(UIApplication.didEnterBackgroundNotification, { [weak self] in self?.saveViewport(); self?.link.suspend() }),
                          (UIApplication.willEnterForegroundNotification, { [weak self] in self?.link.connectNow() })] as [(Notification.Name, () -> Void)] {
            NotificationCenter.default.publisher(for: name).sink { _ in f() }.store(in: &bag)
        }
        refresh()
        link.connect()
    }

    private func menuButton(_ title: String, _ symbol: String, _ menu: @escaping (PadViewController) -> [UIMenuElement]) -> UIBarButtonItem {
        UIBarButtonItem(title: title, image: UIImage(systemName: symbol),
                        menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self.map(menu) ?? []) }]))
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(false, animated: animated)
        UIApplication.shared.isIdleTimerDisabled = true   // 当写字板放着，别自己锁屏
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard presentedViewController == nil else { return }
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func leave() {
        close()
        dismiss(animated: true)
    }

    func close() {
        saveViewport()
        exercise.close()
        showWork?.cancel()
        reader?.teardown()
        dropCanvas()
        link.close()
    }

    private func stateChanged(_ s: PadLink.State) {
        switch s {
        case .connected:
            resend = Set([ink, canvasInk].compactMap { $0.map(ObjectIdentifier.init) })
            link.send(["type": "mode", "mode": Self.mode(tool)])
            reportWidth()
            exercise.announce()
            if !everConnected { everConnected = true; onFirstConnect() }
        case .rejected: onRejected()
        case .lost, .connecting: radial.close()   // Mac 不会补发「收起」
        }
        refresh()
    }

    enum Shown: Equatable { case nothing, page, scratch, board, note, exercise, exerciseScratch }
    /// 该显示什么（各部分到齐了才算数，没到齐是 nothing）。
    var shown: Shown {
        if exercise.isOpen { return exerciseScratch && canvas != nil ? .exerciseScratch : exercise.loaded && !exercise.items.isEmpty ? .exercise : .nothing }
        return switch kind {
        case 0: openIndex >= 0 ? (canvas != nil && !canvasIsBoard ? .scratch : .nothing) : reader != nil ? .page : .nothing
        case 1: noteWire != nil ? .note : .nothing
        case 2: canvas != nil && canvasIsBoard ? .board : .nothing
        default: .nothing
        }
    }

    /// 标题、状态、哪一块露出来、盖在上面的提示、工具条。
    func refresh() {
        let connected = link.state == .connected, now = shown
        var name = docs.first { $0.id == selectedDoc }?.title ?? ""
        if now == .scratch, pads.indices.contains(openIndex) { name = pads[openIndex].displayName(index: openIndex) }
        if now == .board { name = boards.first { $0.id == currentBoard }?.title ?? name }
        if now == .exerciseScratch { name = L("Scratch Paper") } else if exercise.isOpen { name = exercise.name }
        if !name.isEmpty { title = name }
        navigationItem.subtitle = !connected ? (link.state == .connecting ? L("Connecting…") : L("Reconnecting…"))
            : now == .board && canvas?.paged == true ? "\((canvas?.currentPage ?? 0) + 1) / \(boardPages.count)"
            : now == .exercise ? "\(exercise.index + 1) / \(exercise.items.count)" : nil
        let back: (title: String, action: (PadViewController) -> Void)? = switch now {
        case .scratch: (L("Close Scratchpad"), { $0.open(pad: -1) })
        case .exerciseScratch: (L("Back"), { $0.exerciseScratch = false })
        default: exercise.isOpen && !exerciseFollows ? (L("Back"), { $0.exercise.close() }) : nil
        }
        navigationItem.leftBarButtonItem = back.map { b in
            UIBarButtonItem(title: b.title, image: UIImage(systemName: "chevron.backward"), primaryAction: UIAction { [weak self] _ in if let self { b.action(self) } })
        } ?? UIBarButtonItem(title: L("Disconnect"), image: UIImage(systemName: "xmark"), primaryAction: UIAction { [weak self] _ in self?.leave() })
        reader?.isHidden = now != .page
        canvas?.isHidden = now != .scratch && now != .board && now != .exerciseScratch
        exercise.isHidden = now != .exercise
        note?.isHidden = now != .note
        contentUnavailableConfiguration = now == .nothing ? placeholder(connected) : nil
        toolbarItems = now == .nothing || now == .note ? [] : now == .exercise ? exerciseTools() : tools()
    }

    private func placeholder(_ connected: Bool) -> UIContentUnavailableConfiguration {
        guard connected else {
            var c = UIContentUnavailableConfiguration.loading()
            c.text = everConnected || link.state == .lost ? L("Can’t reach the Mac. Trying again…") : L("Connecting…")
            if link.state == .lost { c.secondaryText = L("Make sure the pad service is on in UniReader on the Mac, and both are on the same network.") }
            return c
        }
        var c = UIContentUnavailableConfiguration.empty()
        if exercise.isOpen {
            guard exercise.loaded else { return .loading() }
            c.image = UIImage(systemName: "checklist")
            c.text = switch exercise.filter {
            case .unanswered: L("You’ve done every question here.")
            case .lastWrong: L("No question here was wrong last time.")
            case .all: L("No exercises here yet. Ask the Agent to recognize the exercises in a PDF.")
            }
            if exercise.filter != .all {
                c.button = .plain()
                c.button.title = L("Show All Questions")
                c.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.exercise.setFilter(.all) }
            }
            return c
        }
        c.image = UIImage(systemName: "doc.text")
        c.text = L("Nothing is open on the Mac.")
        c.secondaryText = L("Open something on the Mac, or pick a document here.")
        return c
    }

    private func scheduleShow() {
        showWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.show() }
        showWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: w)
    }

    /// 换成 Mac 眼下开着的那一样。
    private func show() {
        session?.scratchPads = kind == 0 && !exercise.isOpen ? pads : []   // 书页上的图钉
        showCanvas()
        if kind == 1, let m = noteWire {
            let v = note ?? PadNoteView(target: link.target)
            if note == nil {
                note = v
                embed(v)
            }
            v.show(m)
        }
        if shown != .page { radial.close() }
        if let v: UIScrollView = shown == .note ? note : shown == .exercise ? exercise : reader?.scrollView { setContentScrollView(v) }
        refresh()
    }

    private func embed(_ v: UIView, belowBar: Bool = false) {
        v.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(v)
        view.bringSubviewToFront(radial)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: belowBar ? view.safeAreaLayoutGuide.topAnchor : view.topAnchor), v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor), v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    // MARK: Mac 下发

    private func received(_ m: [String: Any]) {
        func int(_ k: String) -> Int { PadWire.int(m, k) }
        func num(_ k: String) -> Double { PadWire.num(m, k) }
        let list = PadWire.list(m), type = m["type"] as? String
        switch type {
        // 书页
        case "layout": show(key: PadWire.str(m, "v"), sizes: (m["pages"] as? [[NSNumber]] ?? []).map { $0.map(\.doubleValue) })
        case "viewport": if reader?.session.liveStroke == nil { session?.emitAnchor(page: int("page"), frac: num("frac"), origin: "pad") }   // 正写着不跟
        case "strokes", "strokesAppend": settle(ink, m, append: type == "strokesAppend")
        case "notes": notesWire = list; applyAnnotations()
        case "marks": marksWire = list; applyAnnotations()
        case "toc": if PadWire.str(m, "docId") == docKey { session?.toc = PadWire.toc(list) }
        case "bookmarks":
            guard PadWire.str(m, "docId") == docKey else { break }
            let all = list.compactMap(PadWire.bookmark)
            bookmarkIds = Set(all.map(\.id))
            session?.bookmarks = all
        case "canvas":
            canvasMode = (InkWire.flag(m, "on"), num("margin"))
            applyCanvasMode()
        case "inkCancel":
            (canvasInk != nil && shown != .page ? canvasInk : ink)?.inkCancelled()
        case "radial": radialChanged(m)
        case "pressRing": radial.showRing(at: InkWire.flag(m, "on") && shown == .page ? point(page: int("page"), num("nx"), num("ny")) : nil)
        // 纸
        case "scratchpads":
            pads = list.map(PadWire.pad)
            openIndex = pads.indices.contains(int("open")) ? int("open") : -1
            padsChanged()
        case "scratchStrokes", "scratchStrokesAppend": settle(canvasInk, m, append: type == "scratchStrokesAppend")
        case "boards":
            kind = int("kind")
            currentBoard = PadWire.str(m, "current")
            boards = list.map { Entry(id: PadWire.str($0, "id"), title: PadWire.str($0, "title"), ws: "") }
            followExercise()
            scheduleShow()
        case "boardPages": boardPages = PadWire.boardPages(m); boardContentChanged()
        case "boardImages": boardImages = list.compactMap(PadWire.boardImage); boardContentChanged()
        case "boardViewport":
            guard let id = PadWire.id(m) else { break }
            viewports[id] = ScratchViewport(origin: CGPoint(x: num("x"), y: num("y")), zoom: num("zoom"))
            if canvas?.padID == id, canvas?.paged == false { canvas?.restore(viewports[id]!) }
        case "boardScroll":
            boardScroll = PadWire.id(m).map { ($0, int("page"), num("frac")) }
            if let b = boardScroll, canvas?.padID == b.id { canvas?.follow(page: b.page, frac: b.frac) }
        // 习题
        case "exGroups": exerciseGroups = list
        case "exDeck": exercise.received(deck: m)
        case "exIndex": exercise.received(index: m)
        // 笔记
        case "mdNote": noteWire = m; scheduleShow()
        // 工具
        case "pens": pens = list.map(PadWire.pen); use(pen: int("active"))
        case "pen": use(pen: int("index"))
        case "mode": use(tool: Self.tool(PadWire.str(m, "mode")), tell: false)
        case "eraser":
            eraser = (num("size"), int("mode") == 0 ? .stroke : .partial)
            for i in [ink, canvasInk] { i?.eraser = eraser }
        case "relInk":
            relative = InkWire.flag(m, "on")
            for i in [ink, canvasInk] { i?.relativeWidth = relative }
        // 看哪一篇
        case "docs":
            docs = list.map { Entry(id: PadWire.str($0, "id"), title: PadWire.str($0, "title"), ws: PadWire.str($0, "ws")) }
            selectedDoc = PadWire.str(m, "selected")
            following = InkWire.flag(m, "following")
            refresh()
        case "library": library = (PadWire.str(m, "ws"), list.map { (PadWire.str($0, "id"), PadWire.str($0, "title"), InkWire.flag($0, "open")) })
        default: break   // 图层、书写锁定……还没接（`docs/IOS-PLAN.md §6`）
        }
    }

    private func settle(_ i: PadInk?, _ m: [String: Any], append: Bool) {
        guard let i else { return }
        let first = !append && resend.remove(ObjectIdentifier(i)) != nil
        i.received(PadWire.list(m), ack: (m["ackRel"] as? NSNumber)?.uint32Value ?? 0, append: append, reconnected: first)
    }

    private func makeInk(_ s: DocSession, _ place: PadInk.Place) -> PadInk {
        let i = PadInk(link: link, session: s, place: place)
        i.eraser = eraser
        i.relativeWidth = relative
        return i
    }

    private func equip(_ s: any InkSurface) {
        s.fingerDraws = InkPrefs.fingerDraws
        if pens.indices.contains(penIndex) { s.pen = pens[penIndex] }
        s.tool = tool
    }

    // MARK: 书页

    /// 换了一篇（同一篇重发不理：重连时 Mac 会再发一次）。
    private func show(key: String, sizes: [[Double]]) {
        guard !key.isEmpty, key != docKey || reader == nil, let pages = PadPages(target: link.target, version: key, sizes: sizes) else { return }
        reader?.teardown()
        reader?.removeFromSuperview()
        docBag = []
        (docKey, docSizes, notesWire, marksWire, noteTexts, bookmarkIds) = (key, sizes, [], [], [:], [])
        let s = DocSession()
        s.contentHash = key
        s.remotePages = pages
        s.inkLayers = [InkLayer(id: InkLayer.defaultID, name: "", colorKey: "gray", sortOrder: 0)]   // Mac 只发看得见的笔迹，这里一层就够；没有图层什么都不画
        s.canvasMode = canvasMode.on
        s.onAnchorChanged = { [weak self] a in
            switch a.origin {
            case "pad": break   // 跟着 Mac 走的不回报，免得来回传
            case "mac": self?.link.realtime(["type": "scroll", "page": a.page, "frac": a.frac, "t": CACurrentMediaTime() * 1000])
            default: self?.link.send(["type": "gotoPage", "page": a.page, "frac": a.frac])   // 从目录、书签跳的
            }
        }
        let up = makeInk(s, .page), v = ReaderView(session: s, app: .shared, workspace: nil)
        v.uplink = up
        equip(v)
        v.onSetup = { [weak self] in self?.applyCanvasMode(); self?.reportWidth() }
        v.onOpenNote = { [weak self] id, _ in self?.showNote(id) }
        v.onAddNote = { [weak self] n in self?.present(panel: NoteEditorViewController(target: .new(n), session: s, workspace: nil)) }
        v.onOpenPad = { [weak self] id in self.map { $0.open(pad: $0.pads.firstIndex { $0.id == id } ?? -1) } }
        v.onNewPad = { [weak self] page, nx, ny in self?.link.send(["type": "scratchAdd", "page": page, "nx": nx, "ny": ny]) }
        s.$readZoom.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reportWidth() }.store(in: &docBag)
        s.$textNotes.dropFirst().sink { [weak self] in self?.sendNotes($0) }.store(in: &docBag)
        s.$bookmarks.dropFirst().sink { [weak self] in self?.sendBookmarks($0) }.store(in: &docBag)
        v.frame = view.bounds
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(v, at: 0)
        (session, ink, reader) = (s, up, v)
        radial.close()
        scheduleShow()
        refresh()
    }

    /// 本机一页显示多宽（点）：Mac 判长按、选笔盘的扇区要按它换算。
    private func reportWidth() {
        guard let r = reader, r.didSetup else { return }
        link.send(["type": "padGeom", "pageW": Double(r.pageW)])
    }

    /// 页边能不能写、留多宽：Mac 定。
    private func applyCanvasMode() {
        guard let r = reader, let s = session, r.didSetup else { return }
        let margin = canvasMode.on ? canvasMode.margin : 0
        guard s.canvasMode != canvasMode.on || abs(r.canvasMarginState - margin) > 0.0001 else { return }
        let at = s.scrollAnchor
        r.relayout {
            s.canvasMode = canvasMode.on
            r.canvasMarginState = margin
            r.layoutDocument()
            r.scroll(toPage: at?.page ?? s.currentPageIndex, frac: at?.frac ?? 0, hfrac: CGFloat(margin))   // 页留在原处，页边在屏幕外
        }
    }

    private func applyAnnotations() {
        guard let s = session else { return }
        let a = PadWire.annotations(notes: notesWire, marks: marksWire)
        noteTexts = Dictionary(a.notes.map { ($0.id, $0.text) }) { x, _ in x }
        s.noteTypes = a.types
        if s.highlights != a.highlights { s.highlights = a.highlights }
        // 创建 / 修改时间不上线，每次解出来都不一样：只比会画出来的
        let same = s.textNotes.count == a.notes.count && zip(s.textNotes, a.notes).allSatisfy {
            $0.id == $1.id && $0.text == $1.text && $0.anchor == $1.anchor && $0.rects == $1.rects && $0.pin == $1.pin && $0.typeId == $1.typeId && $0.color == $1.color && $0.style == $1.style
        }
        if !same { s.textNotes = a.notes }
    }

    /// 本机的批注面板改了会话里的批注：把和 Mac 那份不一样的发过去（挪位置是框选，另有一路）。
    private func sendNotes(_ now: [TextNote]) {
        for n in now where noteTexts[n.id] != n.text {
            noteTexts[n.id] = n.text
            link.send(["type": "textNote", "op": "upsert", "id": n.id.uuidString, "page": n.page, "nx": Double(n.anchor.minX), "ny": Double(n.anchor.minY),
                       "text": n.text, "display": Int(n.display.wire)])
        }
        for id in Set(noteTexts.keys).subtracting(now.map(\.id)) {
            noteTexts[id] = nil
            link.send(["type": "textNote", "op": "delete", "id": id.uuidString, "text": ""])
        }
    }

    private func sendBookmarks(_ now: [Bookmark]) {
        for b in now where bookmarkIds.insert(b.id).inserted {
            link.send(["type": "bookmarkEdit", "op": 0, "id": b.id.uuidString, "page": b.page, "frac": b.frac, "title": b.title])
        }
        for id in bookmarkIds.subtracting(now.map(\.id)) {
            bookmarkIds.remove(id)
            link.send(["type": "bookmarkEdit", "op": 2, "id": id.uuidString, "title": ""])
        }
    }

    func present(panel vc: UIViewController) {
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        nav.sheetPresentationController?.detents = [.medium(), .large()]
        nav.sheetPresentationController?.prefersGrabberVisible = true
        present(nav, animated: true)
    }

    private func showNote(_ id: UUID) {
        guard let s = session, let n = s.textNotes.first(where: { $0.id == id }) else { return }
        present(panel: NoteEditorViewController(target: .edit(n), session: s, workspace: nil))
    }

    // MARK: 习题

    /// 在这边自己开一组（Mac 上显示什么不变）。
    func open(exercises key: String) {
        exerciseFollows = false
        exercise.open(key)
    }

    /// Mac 切到习题：跟着开那一组；切走了：跟着开的收起，自己开的留着。
    private func followExercise() {
        if kind == 3, !exercise.isOpen || exerciseFollows {
            exerciseFollows = true
            exercise.open(currentBoard)
        } else if kind != 3, exerciseFollows {
            exerciseFollows = false
            exercise.close()
        }
    }

    private func exerciseChanged() {
        if !exercise.isOpen { exerciseScratch = false }
        scheduleShow()
        refresh()
    }

    // MARK: 草稿纸与画板

    func open(pad i: Int) { link.send(["type": "scratchOpen", "index": i]) }

    private func dropCanvas() {
        canvas?.stopMotion()
        canvas?.removeFromSuperview()
        canvas = nil
    }

    /// 开着的纸换了一张 / 关了：笔迹紧跟着就到，先把收它的地方备好。
    private func padsChanged() {
        let open = pads.indices.contains(openIndex) ? pads[openIndex] : nil
        if open?.id != canvasSession?.openPadID {
            saveViewport()
            dropCanvas()
            (canvasSession, canvasInk) = (nil, nil)
            if let open {
                let s = DocSession()
                s.scratchPads = [open]
                s.openPadID = open.id
                (canvasSession, canvasInk) = (s, makeInk(s, .canvas(open.id)))
            }
        } else if let open, let s = canvasSession, s.scratchPads.first.map({ !Self.same($0, open) }) ?? true {
            s.scratchPads = [open]
        }
        scheduleShow()
    }

    private static func same(_ a: ScratchPad, _ b: ScratchPad) -> Bool {
        a.id == b.id && a.title == b.title && a.bg == b.bg && a.pattern == b.pattern && a.showPage == b.showPage && a.anchorPage == b.anchorPage && a.anchorX == b.anchorX && a.anchorY == b.anchorY
    }

    private var boardScroll: (id: UUID, page: Int, frac: Double)?

    /// 纸的画面：是书上的草稿纸还是整篇画板，要等 `boards` 到了才知道，所以在这里才建。
    private func showCanvas() {
        guard let s = canvasSession, let id = s.openPadID, let up = canvasInk else { dropCanvas(); return }
        // 一道题的草稿纸和画板是同一种东西（没有书页垫着、能有图）；编号就是题目的编号
        let question = exercise.isOpen, board = question || kind == 2
        guard question ? exerciseScratch && exercise.current?.exercise.id.lowercased() == id.uuidString.lowercased()
                : kind == 0 || (board && currentBoard == id.uuidString) else { dropCanvas(); return }
        if canvas != nil, canvas?.padID == id, canvasIsBoard == board { return }
        dropCanvas()
        canvasIsBoard = board
        if board, let p = s.scratchPads.first {
            s.board = BoardNote(id: id, title: p.title, bg: p.bg, pattern: p.pattern)
            s.boardPages = boardPages
            s.boardImages = boardImages
        } else {
            s.contentHash = docKey
            s.remotePages = PadPages(target: link.target, version: docKey, sizes: docSizes)
        }
        let v = ScratchPadView(session: s, padID: id, workspace: nil), target = link.target
        v.uplink = up
        v.fetchImage = { PadPages.image(target, sha: $0, done: $1) }
        v.addPage = { [weak self] in self?.link.send(["type": "boardPageAdd", "count": 1]) }
        v.onPageChange = { [weak self] in self?.refresh() }
        v.onUserMove = { [weak self] in self?.canvasMoved() }
        equip(v)
        canvas = v
        embed(v, belowBar: true)
        view.layoutIfNeeded()
        if board {
            if !v.paged, let at = viewports[id] { v.restore(at) }
            if let b = boardScroll, b.id == id { v.follow(page: b.page, frac: b.frac) }
        }
    }

    private func boardContentChanged() {
        guard canvasIsBoard, canvas != nil, let s = canvasSession else { return }
        if s.boardPages.map(\.id) != boardPages.map(\.id) || s.boardPages.map(\.template) != boardPages.map(\.template) { s.boardPages = boardPages }
        if s.boardImages.map(\.id) != boardImages.map(\.id) || s.boardImages.map(\.rect) != boardImages.map(\.rect) { s.boardImages = boardImages }
        refresh()
    }

    /// 分页画板：两边一起滚。无限画布：停手 0.6 秒记下位置，下次打开（哪边开都一样）从这里接着。
    private func canvasMoved() {
        guard canvasIsBoard, let v = canvas else { return }
        if let a = v.syncAnchor {
            link.realtime(["type": "boardScroll", "id": v.padID.uuidString, "page": a.page, "frac": a.frac, "t": CACurrentMediaTime() * 1000])
            return
        }
        viewportSave?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveViewport() }
        viewportSave = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    private func saveViewport() {
        guard viewportSave != nil else { return }
        viewportSave?.cancel()
        viewportSave = nil
        guard canvasIsBoard, let v = canvas, !v.paged else { return }
        viewports[v.padID] = v.vp
        link.send(["type": "boardViewport", "id": v.padID.uuidString, "x": Double(v.vp.origin.x), "y": Double(v.vp.origin.y), "zoom": Double(v.vp.zoom)])
    }

    /// 改开着的这张纸：只发请求，Mac 改好了回推。
    func changePad(_ f: (inout ScratchPad) -> Void) {
        guard pads.indices.contains(openIndex) else { return }
        let old = pads[openIndex]
        var p = old
        f(&p)
        if p.bg != old.bg || p.pattern != old.pattern { link.send(["type": "scratchPaper", "index": openIndex, "bg": p.bg.cssRGBA, "pattern": p.pattern.rawValue]) }
        if p.showPage != old.showPage { link.send(["type": "scratchPageShow", "index": openIndex, "show": p.showPage]) }
        if p.title != old.title { link.send(["type": "scratchRename", "index": openIndex, "title": p.title]) }
    }

    // MARK: 长按选笔盘

    private func point(page: Int, _ nx: Double, _ ny: Double) -> CGPoint? {
        reader.map { r in r.convert(r.displayPoint(ofDoc: r.docPoint(page: page, nx: CGFloat(nx), ny: CGFloat(ny))), to: radial) }
    }

    private func radialChanged(_ m: [String: Any]) {
        guard InkWire.flag(m, "open"), let p = point(page: PadWire.int(m, "page"), PadWire.num(m, "cx"), PadWire.num(m, "cy")) else { radial.close(); return }
        if !radial.isOpen { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        radial.open(PadWire.list(m, "items").map(Self.radialItem), at: p, highlight: PadWire.int(m, "highlight"))
    }

    private static func radialItem(_ d: [String: Any]) -> PadRadialView.Item {
        func symbol(_ n: String, _ label: String) -> PadRadialView.Item { .init(image: UIImage(systemName: n), label: label) }
        switch d["kind"] as? String {
        case "erase": return symbol("eraser", L("Eraser"))
        case "page": return symbol("arrow.up.and.down", L("Scroll"))
        case "scratchAdd": return symbol("scribble", L("New Scratchpad"))
        case "textNote": return symbol("text.bubble", L("Note"))
        default:
            let p = PadWire.pen(d)
            return .init(image: InkToolbar.image(p), label: p.type.label)
        }
    }

    // MARK: 工具

    private static func mode(_ t: ReaderTool) -> String {
        switch t { case .read: "page"; case .write: "note"; case .erase: "erase"; case .lasso: "lasso" }
    }

    private static func tool(_ m: String) -> ReaderTool {
        switch m { case "note": .write; case "erase": .erase; case "lasso": .lasso; default: .read }
    }

    private var surfaces: [any InkSurface] { [reader as (any InkSurface)?, canvas].compactMap { $0 } }

    /// - tell: 本机点的要告诉 Mac；Mac 发来的不回。
    func use(tool t: ReaderTool, tell: Bool = true) {
        tool = t
        for s in surfaces where s.tool != t { s.tool = t }
        if tell { link.send(["type": "mode", "mode": Self.mode(t)]) }
        refresh()
    }

    private func use(pen i: Int) {
        guard pens.indices.contains(i) else { return }
        penIndex = i
        for s in surfaces { s.pen = pens[i] }
        refresh()
    }

    func pick(pen i: Int) {
        link.send(["type": "pen", "index": i])
        use(pen: i)
        use(tool: .write)
    }

    func toggleFinger() {
        InkPrefs.fingerDraws.toggle()
        for s in surfaces { s.fingerDraws = InkPrefs.fingerDraws }
        refresh()
    }

    /// 撤销栈在 Mac 上：发一声，结果照常推回来。
    func undo(redo: Bool) {
        reader?.clearLassoSelection()
        canvas?.clearLassoSelection()
        link.send(["type": "undo", "redo": redo])
    }
}
