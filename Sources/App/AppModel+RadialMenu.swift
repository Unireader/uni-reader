import Foundation
import PDFKit
import Combine
import UniCore

/// 环形选笔盘与长按检测（Mac 端判，`unireader-pad-digitizer`；清理方案 T18 / AS C 从 AppModel 拆出）。
extension AppModel {
    // MARK: - 环形选笔盘 · 长按检测（Mac 端）

    /// 落笔即起 1s 定时：期间没大幅移动就呼出环形盘。同时挂进度环（笔尖处）。
    func beginLongPressWatch(page: Int, first: InkPoint?) {
        cancelRadial()
        guard let f = first else { return }
        inkStart = (page, f.dx, f.dy); inkMovedFar = false; inRadial = false
        holdSamples = [(SIMD2(f.dx, f.dy * currentPageAspect(page: page)), Date())]
        setPressRing(PressRing(page: page, nx: f.dx, ny: f.dy, start: Date()))
        let work = DispatchWorkItem { [weak self] in self?.fireLongPress() }
        longPressWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + longPressSeconds, execute: work)
    }

    /// 画的时候取消长按候选 + 撤掉进度环。**两道闸，任一条中即撤**：
    /// ① 离落笔点的总位移超 [moveCancelPx]（跑远了）；
    /// ② [holdSpeedWindow] 窗口内的平均速度超 [holdSpeedPx]（一直在动 = 在写字，见那里的注释）。
    func checkLongPressMovement(_ last: InkPoint?) {
        guard !inkMovedFar, let s0 = inkStart, let p = last else { return }
        let aspect = currentPageAspect(page: s0.page)
        let dx = p.dx - s0.nx, dy = (p.dy - s0.ny) * aspect
        var moving = exceedsPad((dx * dx + dy * dy).squareRoot(), px: moveCancelPx, norm: moveCancelNorm)

        // 速度闸：只保留窗口内的采样（外加**窗口外最近的那一个**当参照点，否则刚落笔时无从比起）
        let now = Date()
        let cur = SIMD2(p.dx, p.dy * aspect)
        holdSamples.append((cur, now))
        while holdSamples.count > 1, now.timeIntervalSince(holdSamples[1].t) > holdSpeedWindow {
            holdSamples.removeFirst()
        }
        if !moving, let ref = holdSamples.first {
            let dt = now.timeIntervalSince(ref.t)
            // dt 太小时分母噪声会放大成假速度（WiFi 成批投递，一批点的时间戳几乎相同）
            if dt >= 0.04 {
                let d = (cur - ref.p)
                moving = exceedsPad((d.x * d.x + d.y * d.y).squareRoot() / dt,
                                    px: holdSpeedPx, norm: holdSpeedNorm)
            }
        }

        if moving {
            inkMovedFar = true
            longPressWork?.cancel(); longPressWork = nil
            setPressRing(nil)
        }
    }

    /// 设长按进度环并镜像给平板（值没变就不发，免得每次落笔来回空广播）。
    /// 平板收到 `on=1` 用本机时钟起计，两端的起显示/填满时长是各自硬编码的同一组常量。
    ///
    /// 去重记在 [sentPressRing]（设备级）而不是会话上——理由见那里的注释。
    private func setPressRing(_ r: PressRing?) {
        adoptOverlaySession()
        padSession?.pressRing = r
        guard server.hasClients, sentPressRing != r else { return }
        sentPressRing = r
        if let r {
            server.broadcast(["type": "pressRing", "on": true, "page": r.page, "nx": r.nx, "ny": r.ny])
        } else {
            server.broadcast(["type": "pressRing", "on": false])
        }
    }

    /// 环/盘换了会话就把旧会话上那份瞬态覆盖层收掉（它俩只该出现在平板当前跟随的那个标签上）。
    private func adoptOverlaySession() {
        let cur = padSession
        if let old = overlaySession, old !== cur { old.pressRing = nil; old.radial = nil }
        overlaySession = cur
    }

    /// 页内归一化距离（已做长宽比校正）是否超过给定的**平板屏幕**阈值。
    /// 平板报了页宽就按平板 px 判（所见即所得，与平板上画出的盘同尺度）；没报则退回归一化阈值。
    private func exceedsPad(_ normDist: Double, px: Double, norm: Double) -> Bool {
        padPageWidth > 0 ? normDist * padPageWidth > px : normDist > norm
    }

    /// 长按达成：丢弃正在成形的这一笔，呼出环形盘（中心在落笔处），并回发 inkCancel 让平板撤掉本地这半笔。
    private func fireLongPress() {
        guard !inkMovedFar, !inRadial, let s0 = inkStart, let s = padSession else { return }
        s.liveStroke = nil
        setPressRing(nil)   // 环展开成盘，两者互斥
        inRadial = true
        s.radial = RadialState(page: s0.page, cx: s0.nx, cy: s0.ny, highlight: -1)
        // 打点：用户报「Mac 上盘出来了、安卓上没出来」。盘的下发走 WS，与 `strokes` 全量镜像同一条
        // 有序通道 —— 镜像大起来就会把这一帧压在后面（队头阻塞）。要判断是不是这个，就得两边都有
        // 时刻：这里记发出时刻，安卓 `UniReader/Canvas` 记收到时刻，一减就是这一帧在路上花的时间（平板通道 `DiagLog.pad` 开着才记）。
        DiagLog.pad(String(format: "环形盘呼出 page=%d cx=%.3f cy=%.3f（下发中）", s0.page, s0.nx, s0.ny))
        server.broadcast(["type": "inkCancel"])
        broadcastRadial()
    }

    /// 环形盘打开时，笔移 → **只看角度**定扇区（`RadialLayout`：整圆均分，0 号正上方起顺时针）；
    /// 半径只用来判「有没有离开中心取消区」。角度天生与缩放无关（长宽比校正后即真实方向），
    /// 取消区半径按平板屏幕像素判 —— 两者合起来让选择手感不再随任一端缩放漂移。
    func updateRadial(_ last: InkPoint?) {
        guard var r = padSession?.radial, let p = last else { return }
        let items = radialItems
        guard !items.isEmpty else { return }
        let dx = p.dx - r.cx
        let dy = (p.dy - r.cy) * currentPageAspect(page: r.page)   // 归一化 y → 与 x 同尺度，方向才是真实方向
        let dist = (dx * dx + dy * dy).squareRoot()
        if !exceedsPad(dist, px: Double(RadialLayout.hubRadius), norm: radialDeadzoneNorm) {
            r.highlight = -1
        } else {
            var ang = atan2(dx, -dy)   // 正上方为 0、顺时针（页坐标 y 向下，故取 -dy）
            if ang < 0 { ang += 2 * .pi }
            let n = items.count
            r.highlight = Int((ang / (2 * .pi) * Double(n)).rounded()) % n
        }
        if r != padSession?.radial { padSession?.radial = r; broadcastRadial() }
    }

    /// 抬笔：环形盘打开则提交选中扇区（中心取消区 = 不选），否则正常收笔。
    func endInkOrRadial() {
        longPressWork?.cancel(); longPressWork = nil
        setPressRing(nil)
        if inRadial {
            let items = radialItems
            if let r = padSession?.radial, items.indices.contains(r.highlight) {
                switch items[r.highlight] {
                case .pen(let i): applyPenSelection(index: i)   // 选笔 → 顺带回笔记模式
                case .erase: setPadMode("erase")
                case .page: setPadMode("page")
                case .scratchAdd:
                    // 盘心即锚点：与右键菜单「在此新建草稿纸」同一条路径（建纸+打开，回推 scratchpads）
                    if let s = padSession { addScratchPad(in: s, page: r.page, nx: r.cx, ny: r.cy) }
                case .textNote:
                    // 让平板在该处点开文字笔记编辑器（平板编辑完走 textNote 上行闭环，Mac 不落任何数据）
                    server.broadcast(["type": "noteNew", "page": r.page, "nx": r.cx, "ny": r.cy])
                }
            }
            padSession?.radial = nil
            broadcastRadial()
        } else {
            inkEnd()
        }
        // 抬笔 = 撤销栈上这一组擦除封口（下一批擦除另起一步；擦除模式下走的是并行的 probe 流，
        // 它的 end 也落到这里）。落墨本来就一笔一步，封不封口都一样。
        padSession?.inkUndo.seal()
        padSession?.scratchUndo.seal()
        padExerciseScratchSession?.scratchUndo.seal()
        inRadial = false; inkStart = nil
    }

    private func cancelRadial() {
        longPressWork?.cancel(); longPressWork = nil
        if inRadial { padSession?.radial = nil; broadcastRadial() }
        setPressRing(nil)
        inRadial = false; inkStart = nil; inkMovedFar = false
        holdSamples.removeAll(keepingCapacity: true)
    }

    /// 把环形盘状态镜像给平板（平板照着画，不做任何判定）。盘一收就发 `open:false`。
    /// 只在 `radial` 真的变了时调用——`updateRadial` 已用 Equatable 去重，跨扇区才发一帧。
    private func broadcastRadial() {
        guard server.hasClients else { return }
        guard let r = padSession?.radial else {
            server.broadcast(["type": "radial", "open": false])
            return
        }
        // 工具扇区不吃 pen 字段，但线格式定长，填占位色即可（见 PROTOCOL.md §4.2 radial）。
        func entry(_ kind: String, _ pen: PenPreset?) -> [String: Any] {
            ["kind": kind,
             "color": pen?.color.cssRGBA ?? "rgba(0,0,0,1)",
             "w": pen?.width ?? 0,
             "t": (pen?.type ?? .ballpoint).rawValue]
        }
        let items: [[String: Any]] = radialItems.map { item in
            switch item {
            case .pen(let i): return entry("pen", pens.indices.contains(i) ? pens[i] : nil)
            case .erase: return entry("erase", nil)
            case .page: return entry("page", nil)
            case .scratchAdd: return entry("scratchAdd", nil)
            case .textNote: return entry("textNote", nil)
            }
        }
        server.broadcast(["type": "radial", "open": true, "page": r.page, "cx": r.cx, "cy": r.cy,
                          "highlight": r.highlight, "items": items])
    }

    private func currentPageAspect(page: Int) -> Double {
        padSession?.pageAspect(page) ?? PageAspect.fallback
    }

    /// 应用一次选笔（画布悬浮工具条点插槽 / 平板 PageDown 上报，殊途同归）。选笔即回到笔记模式
    /// （跟 pad 自己 PageDown 切笔时顺带把 modeIdx 归零是同一个道理——选了支笔就是要用它画）。
    /// `pens`/`padPenIndex` 是设备级全局状态，不挂在某个文档会话上，故不需要传 `DocSession`。
    func applyPenSelection(index: Int) {
        if writingLocked, index != padPenIndex { return }   // 书写锁定：只许回到当前这支笔
        padPenIndex = index
        server.broadcast(["type": "pen", "index": index])
        setPadMode("note")
    }

    /// 切换当前工具模式（笔记/擦除/翻页）并广播给 pad。画布悬浮工具条的橡皮/翻页按钮走这个。
    func setPadMode(_ mode: String) {
        guard padMode != mode else { return }
        if writingLocked, mode != "note", mode != "erase" { return }   // 书写锁定：只在笔 ↔ 橡皮间来回
        padMode = mode
        server.broadcast(["type": "mode", "mode": mode])
    }

    /// 收藏笔列表变化（新增/删除/改颜色/改粗细/改类型）→ 整体推给 pad（同 layout/docs 的「变了就广播」套路）。
    func broadcastPens() {
        guard server.hasClients else { return }
        server.broadcast([
            "type": "pens",
            "list": pens.map { ["color": $0.color.cssRGBA, "w": $0.width, "t": $0.type.rawValue] },
            "active": padPenIndex
        ])
    }

    /// 平板调笔宽后上行全量笔列表（`penset`，payload 布局同 `pens`）：线上不带 id/name，
    /// **按下标对齐**写回 color/width/type；数目不符 = 两端列表版本错位，整包丢弃。
    /// 整体一次赋值，只触发一次 `pens` didSet（落盘 + broadcastPens 回声全端对齐）。
    func applyPenSet(_ obj: [String: Any]) {
        guard let list = obj["list"] as? [[String: Any]], list.count == pens.count else { return }
        var np = pens
        for (i, p) in list.enumerated() {
            np[i].color = InkColor.parse(p["color"] as? String)
            if let w = (p["w"] as? NSNumber)?.doubleValue, w > 0 { np[i].width = w }
            if let t = PenBrushType(rawValue: p["t"] as? String ?? "") { np[i].type = t }
        }
        pens = np
        if let a = (obj["active"] as? NSNumber)?.intValue, pens.indices.contains(a) { padPenIndex = a }
    }

    /// 设备工具设置 Mac → 平板：和平板手上那份（`padTools`）比，哪段不一样发哪段（`eraser` / `lock` / `relInk`）。
    /// Mac 与平板上各有一套开关，共一份设置（书写锁定是同一把锁）。
    func syncDeviceTools() {
        guard server.hasClients else { padTools = nil; return }   // 没人连着：下次连上全发
        let now = deviceTools
        for m in DeviceTools.messages(from: padTools, to: now) { server.broadcast(m) }
        padTools = now
    }

    /// 服务刚起 / 新平板连上：全发一遍。
    func resendDeviceTools() {
        padTools = nil
        syncDeviceTools()
    }

    /// 平板上行改了设备工具设置（`eraser` / `lock` / `relInk`）：先记成「平板手上就是这样」，再写进本机——
    /// 随后的对账比出来一样，不回发。
    func applyPadTools(_ obj: [String: Any]) {
        var t = padTools ?? deviceTools
        switch obj["type"] as? String {
        case "eraser":
            let v = (obj["size"] as? NSNumber)?.doubleValue ?? 0
            if v > 0 { t.eraserRadius = v }
            t.eraserMode = ((obj["mode"] as? NSNumber)?.intValue ?? 1) == 0 ? .stroke : .partial
            t.eraserRing = ((obj["ring"] as? NSNumber)?.intValue ?? 1) != 0
        case "lock": t.locked = (obj["on"] as? NSNumber)?.boolValue ?? false
        case "relInk": t.relativeInk = (obj["on"] as? NSNumber)?.boolValue ?? false
        default: return
        }
        padTools = t
        if eraserRadius != t.eraserRadius { eraserRadius = t.eraserRadius }
        if eraserMode != t.eraserMode { eraserMode = t.eraserMode }
        if eraserRing != t.eraserRing { eraserRing = t.eraserRing }
        if writingLocked != t.locked { writingLocked = t.locked }
        if relativeInkWidth != t.relativeInk { relativeInkWidth = t.relativeInk }
    }

    /// 新增一支收藏笔（默认样式），立即选中。返回新笔下标，供调用方直接弹出编辑面板。
    /// 书写锁定时不新增（新增即选中 = 换笔），返回 nil。
    @discardableResult
    func addPen() -> Int? {
        guard !writingLocked else { return nil }
        pens.append(PenPreset(name: L("Pen"), color: InkColor(r: 90, g: 90, b: 90, a: 0.95), width: 8))
        let idx = pens.count - 1
        applyPenSelection(index: idx)
        return idx
    }

    /// 删除一支收藏笔（至少保留 1 支，调用方需先自行判断 `pens.count > 1`）。
    /// 删掉的是当前选中的那支时回退到第 0 支；删掉的在选中项之前则下标平移，避免选中项错位。
    /// 笔列表与下标都改完，下一拍发一次（`pensSync`；原来先带着旧下标发一次、改完再发一次纠正）。
    func removePen(id: UUID) {
        guard pens.count > 1, let idx = pens.firstIndex(where: { $0.id == id }) else { return }
        pens.remove(at: idx)
        if padPenIndex == idx { padPenIndex = 0 }
        else if padPenIndex > idx { padPenIndex -= 1 }
    }

    // 供 WS、模拟窗口与本机落墨共用的落墨 API。`in session` 缺省 = 平板当前会话（handleInk 既有调用点
    // 不传，行为不变）；本机落墨传当前窗口自己的 session——写进 session.strokes 后 `DocTabModel` 对账
    // 自动落库，若恰是 padSession 则广播自动镜像到平板，零额外工作。
    func inkBegin(in session: DocSession? = nil, page: Int, color: InkColor, width: Double, type: PenBrushType = .ballpoint, points: [InkPoint]) {
        guard let s = session ?? padSession else { return }
        s.liveStroke = InkStroke(page: page, color: color, width: width, type: type, points: points,
                                 layerId: s.activeLayerID ?? InkLayer.defaultID)
    }
    func inkAppend(_ pts: [InkPoint], in session: DocSession? = nil) {
        guard let s = session ?? padSession, var st = s.liveStroke else { return }
        st.points.append(contentsOf: pts); s.liveStroke = st
        // 书写中笔尖圆环跟随（落笔后 hover 消息停发，不更新会残留死圆圈在落笔点）
        if let last = pts.last { s.hover = HoverPoint(page: st.page, nx: last.dx, ny: last.dy) }
    }
    /// 直线（尺子）笔的落点：整笔恒为「起点 → 当前终点」两点，新点**替换**终点而不是追加
    /// （平板已按 45° 吸附算好终点；一批里只有最后一个点是当前终点，中间的是过程点，丢弃）。
    /// 与 `localInkDragGesture` 的 ⇧ 尺子分支同语义。
    ///
    /// 压感取**这一笔的峰值**、两端同值（`InkEdit.lineTo`）：两点直线的线宽只由终点压感决定，
    /// 而终点每帧被整个替换掉——抬笔前最后一个采样的压感几乎为 0，整条线于是在抬笔那一刻
    /// 缩成头发丝（用户报）。平板侧同规则先算一遍（本地即时回显要对得上），这里再取一次
    /// max 是幂等的，顺带兜住不带这条规则的旧版平板端。
    func inkLineTo(_ p: InkPoint?, in session: DocSession? = nil) {
        guard let p, let s = session ?? padSession, var st = s.liveStroke, let pts = InkEdit.lineTo(st.points, p) else { return }
        st.points = pts
        s.liveStroke = st
        s.hover = HoverPoint(page: st.page, nx: p.dx, ny: p.dy)
    }
    func inkEnd(in session: DocSession? = nil) {
        guard let s = session ?? padSession, let st = s.liveStroke else { return }
        let t0 = CFAbsoluteTimeGetCurrent()
        s.strokes.append(st); s.liveStroke = nil
        // 撤销记账。**刻意不走 `s.inkEdit {}`**：那个要把前后两份数组整表 diff 一遍，而收笔是
        // 最热的那条路径（每一笔都跑，见下面那几行的收笔计时）；纯追加自己就知道差在哪，直接记。
        s.inkUndo.recordAdded(label: "Draw", kind: .draw, strokes: [st])
        // 镜像不在这里发：`session.strokes` 的订阅和平板那份比，纯追加只发这一条（`syncPadMirror`）
        // 收笔那一刻记时（诊断用，见 `DocSession.lastInkEndAt` / `DocTabModel.persistInk`）
        s.lastInkEndAt = CFAbsoluteTimeGetCurrent()
        DiagLog.pad("收笔 广播 \(DiagLog.ms(s.lastInkEndAt - t0))（本笔 \(st.points.count) 点）")
    }
    func inkErase(_ pts: [InkPoint], page: Int, in session: DocSession? = nil) {
        guard let s = session ?? padSession else { return }
        s.inkEnsureLoaded?(page)          // 笔迹按页窗口装载：这一页不在内存里就先同步补读（否则擦的是空集）
        let before = s.strokes            // COW 快照，O(1)；只有真擦到了才拿它去比差异
        let changed = eraseNear(s, pts, page: page)
        // 撤销记账：一次拖动里每 8ms 就来一批，靠 `InkPatch` 的合并把整条拖动并成**一步**
        // （封口在抬笔处 `endInkOrRadial` / 本机手势的 onEnded）。
        if changed {
            s.inkUndo.record(label: "Erase", kind: .erase, strokesBefore: before, strokesAfter: s.strokes)
        }
        // 擦除中笔尖圆环同样跟随
        if let last = pts.last { s.hover = HoverPoint(page: page, nx: last.dx, ny: last.dy) }
        // 🔴 **没擦到东西就什么都不做**（2026-09-02）。橡皮压在纸上不动、或从空白处划过时，平板照样
        // 每 8ms 送一批擦除点上来；从前每一批都无条件 `s.strokes = out` + 广播一份**全量镜像**，于是
        // ① 每批都把整个窗口的视图树重算一遍（`@Published` 扇出）+ 走一遍 `persistInk` 全表对账；
        // ② WS 上常驻一个几百 KB 的大帧在飞，把后面那些几十字节的控制帧（`radial`/`pressRing`/
        //    `inkCancel`）全压住 —— 那正是「长按呼盘：环乱冒、盘唤不出」的信道成因（见 `LANServer`
        //    合帧那段注释与 `TODO.md` 已知 Bug）。擦除模式下长按呼盘时，橡皮恰恰是**停着不动**的，
        //    也就是每一批都擦不到东西 —— 这条路径于是从「必然堵」变成「一帧不发」。
        //    镜像交给 `session.strokes` 的订阅（`syncPadMirror`），没擦到就没有变化、不发。
    }
}
