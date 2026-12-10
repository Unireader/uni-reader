import AppKit
import UniCore

/// 练习页的排版（按 frame 手摆，从上往下）：带文章时先让出文章那一栏，题目那一栏按顶行 → 题干与原题图 → 选项 / 作答 →
/// 结果与判对错 → 评语、提示、解析、笔记 → 底部按钮的顺序摆，每段拿到起点 `y`、返回下一段的起点。
/// 正文一律按栏宽当场量高（`height(forWidth:)`），一遍排定（WF 二·C.1 / D.6）。
extension ExercisePracticeView {
    /// 题目那一栏：横向起点与宽度。
    struct Column { let x: CGFloat; let width: CGFloat }

    func layoutContent() {
        let navShown = deck.current != nil
        let navH = navShown ? Self.navHeight : 0
        let area = placePassage()
        scroll.frame = NSRect(x: area.minX, y: area.minY, width: area.width, height: max(0, area.height - navH))
        let w = scroll.contentSize.width
        let colW = max(280, min(760, w - 48))
        let col = Column(x: max(24, (w - colW) / 2), width: colW)

        if deck.current == nil {
            let h = textHeight(emptyLabel, width: colW, fallback: 40)
            emptyLabel.frame = NSRect(x: col.x, y: 80, width: colW, height: h)
            doc.frame = NSRect(x: 0, y: 0, width: w, height: max(scroll.contentSize.height, 80 + h + 40))
            return
        }
        var y: CGFloat = 20
        y = placeTopRow(col, y)
        y = placeQuestion(col, y)
        y = placeAnswer(col, y)
        y = placeResult(col, y)
        y = placeNotes(col, y)
        doc.frame = NSRect(x: 0, y: 0, width: w, height: max(scroll.contentSize.height, y + 20))
        placeNavBar(col, area: area, navH: navH, shown: navShown)
    }

    /// 带文章的题：总宽够就文章在左、题目在右，否则文章在上。返回留给题目的那一块。
    private func placePassage() -> NSRect {
        var area = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height)
        guard !passageScroll.isHidden else { return area }
        if bounds.width >= Self.splitMinWidth {
            let pw = (bounds.width * 0.5).rounded()
            passageScroll.frame = NSRect(x: 0, y: 0, width: pw, height: area.height)
            passageLine.frame = NSRect(x: pw, y: 0, width: 1, height: area.height)
            area = NSRect(x: pw + 1, y: 0, width: bounds.width - pw - 1, height: area.height)
        } else {
            let ph = (area.height * 0.42).rounded()
            passageScroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: ph)
            passageLine.frame = NSRect(x: 0, y: ph, width: bounds.width, height: 1)
            area = NSRect(x: 0, y: ph + 1, width: bounds.width, height: max(0, area.height - ph - 1))
        }
        // 文章那一栏里摆标题和正文
        let pw = passageScroll.contentSize.width
        let colW = max(240, min(720, pw - 48))
        let x0 = max(24, (pw - colW) / 2)
        var y: CGFloat = 20
        if !passageTitle.isHidden {
            passageTitle.frame = NSRect(x: x0, y: y, width: colW, height: textHeight(passageTitle, width: colW, fallback: 22))
            y = passageTitle.frame.maxY + 10
        }
        passageView.frame = NSRect(x: x0, y: y, width: colW, height: passageView.height(forWidth: colW))
        y = passageView.frame.maxY + 30
        passageDoc.frame = NSRect(x: 0, y: 0, width: pw, height: max(passageScroll.contentSize.height, y))
        return area
    }

    /// 顶行：题号这些 + 右侧几个按钮。五个按钮挤得题号那行放不下时，「在 Agent 中引用」只留图标（提示文字里有全称）。
    private func placeTopRow(_ col: Column, _ y: CGFloat) -> CGFloat {
        func placeButtons() -> CGFloat {
            var bx = col.x + col.width
            for b in [referButton, sourceButton, originalButton, tagsButton, starButton] where !b.isHidden {
                b.sizeToFit()
                bx -= b.frame.width
                b.frame = NSRect(x: bx, y: y - 2, width: b.frame.width, height: b.frame.height)
                bx -= 6
            }
            return bx
        }
        referButton.title = L("Reference in Agent")
        referButton.imagePosition = .imageLeading
        var bx = placeButtons()
        if !referButton.isHidden, bx - col.x < 220 {
            referButton.title = ""
            referButton.imagePosition = .imageOnly
            bx = placeButtons()
        }
        metaLabel.frame = NSRect(x: col.x, y: y + 3, width: max(0, bx - col.x - 8), height: 18)
        return y + 38
    }

    /// 题干、原题图（和「设原题区域」）。
    private func placeQuestion(_ col: Column, _ y0: CGFloat) -> CGFloat {
        var y = y0
        if !stemView.isHidden {
            stemView.frame = NSRect(x: col.x, y: y, width: col.width, height: stemView.height(forWidth: col.width))
            y = stemView.frame.maxY + 16
        }
        if !originalImage.isHidden {
            let size = originalImage.image?.size ?? NSSize(width: col.width, height: 60)
            let scale = min(1, col.width / max(size.width, 1))
            let h = min(520, size.height * scale)
            originalImage.frame = NSRect(x: col.x, y: y, width: col.width, height: max(h, 40))
            y = originalImage.frame.maxY + 8
            if !regionButton.isHidden {
                regionButton.sizeToFit()
                regionButton.frame = NSRect(x: col.x, y: y, width: regionButton.frame.width, height: regionButton.frame.height)
                y = regionButton.frame.maxY + 8
            }
            y += 8
        }
        return y
    }

    /// 选项（或填空 / 主观题的输入框）与「提交」。
    private func placeAnswer(_ col: Column, _ y0: CGFloat) -> CGFloat {
        var y = y0
        for r in optionRows {
            let h = r.height(forWidth: col.width)
            r.frame = NSRect(x: col.x, y: y, width: col.width, height: h)
            y += h + 6
        }
        if !freeView.isHidden {
            let h = freeView.height(forWidth: col.width)
            freeView.frame = NSRect(x: col.x, y: y, width: col.width, height: h)
            y += h + 4
        }
        y += 10
        if !submitButton.isHidden {
            submitButton.sizeToFit()
            submitButton.frame = NSRect(x: col.x, y: y, width: max(96, submitButton.frame.width), height: submitButton.frame.height)
            y = submitButton.frame.maxY + 14
        }
        return y
    }

    /// 结果那行与作答历史，自己判 / 改判 / 让 Agent 批改，Agent 的评语。
    private func placeResult(_ col: Column, _ y0: CGFloat) -> CGFloat {
        var y = y0
        if !resultLabel.isHidden {
            resultIcon.frame = NSRect(x: col.x, y: y + 1, width: 20, height: 20)
            let lw = col.width - 28
            resultLabel.frame = NSRect(x: col.x + 28, y: y, width: lw, height: max(22, textHeight(resultLabel, width: lw, fallback: 20)))
            y = resultLabel.frame.maxY + 8
            if !historyNote.isHidden {
                historyNote.frame = NSRect(x: col.x + 28, y: y - 4, width: lw, height: textHeight(historyNote, width: lw, fallback: 18))
                y = historyNote.frame.maxY + 10
            }
        }
        y = placeButtonRow([rightButton, wrongButton, flipButton, askAgentButton], col, y)
        if !feedbackView.isHidden {
            feedbackTitle.frame = NSRect(x: col.x, y: y, width: col.width, height: 20)
            y = feedbackTitle.frame.maxY + 6
            feedbackView.frame = NSRect(x: col.x, y: y, width: col.width, height: feedbackView.height(forWidth: col.width))
            y = feedbackView.frame.maxY + 12
        }
        return y
    }

    /// 提示（Agent 给的答案 / 书上的作答）、解析、笔记、「再做一次」「移出错题本」。
    private func placeNotes(_ col: Column, _ y0: CGFloat) -> CGFloat {
        var y = y0
        for note in [agentNote, markNote] where !note.isHidden {
            note.frame = NSRect(x: col.x, y: y, width: col.width, height: textHeight(note, width: col.width, fallback: 18))
            y = note.frame.maxY + 10
        }
        if !explanationView.isHidden {
            explanationTitle.frame = NSRect(x: col.x, y: y + 4, width: col.width, height: 20)
            y = explanationTitle.frame.maxY + 6
            explanationView.frame = NSRect(x: col.x, y: y, width: col.width, height: explanationView.height(forWidth: col.width))
            y = explanationView.frame.maxY + 12
        }
        if !noteView.isHidden {
            noteView.frame = NSRect(x: col.x, y: y + 4, width: col.width, height: noteView.height(forWidth: col.width))
            y = noteView.frame.maxY + 14
        }
        return placeButtonRow([retryButton, mistakeButton], col, y)
    }

    /// 底部那条：位置只跟视图大小走，与这一题有多高无关；左右与题目那一栏对齐。正中「答对自动下一题」太窄放不下就藏起来。
    private func placeNavBar(_ col: Column, area: NSRect, navH: CGFloat, shown: Bool) {
        let barY = area.maxY - navH
        let bx0 = area.minX + col.x
        navLine.frame = NSRect(x: area.minX, y: barY, width: area.width, height: 1)
        prevButton.sizeToFit(); nextButton.sizeToFit()
        let ph = prevButton.frame.height, nh = nextButton.frame.height
        prevButton.frame = NSRect(x: bx0, y: barY + (navH - ph) / 2, width: max(100, prevButton.frame.width), height: ph)
        let nw = max(100, nextButton.frame.width)
        nextButton.frame = NSRect(x: bx0 + col.width - nw, y: barY + (navH - nh) / 2, width: nw, height: nh)
        autoNextBox.sizeToFit()
        let cw = autoNextBox.frame.width, ch = autoNextBox.frame.height
        let room = nextButton.frame.minX - prevButton.frame.maxX - 16
        autoNextBox.frame = NSRect(x: bx0 + (col.width - cw) / 2, y: barY + (navH - ch) / 2, width: cw, height: ch)
        if shown { autoNextBox.isHidden = room < cw }
    }

    /// 一排按钮从左往右摆（藏着的跳过）；一个都没有就不占地方。
    private func placeButtonRow(_ buttons: [NSButton], _ col: Column, _ y: CGFloat) -> CGFloat {
        var x = col.x
        for b in buttons where !b.isHidden {
            b.sizeToFit()
            b.frame = NSRect(x: x, y: y, width: b.frame.width, height: b.frame.height)
            x = b.frame.maxX + 8
        }
        return x > col.x ? y + 40 : y
    }

    /// 多行文字标签按宽度量高。
    private func textHeight(_ field: NSTextField, width: CGFloat, fallback: CGFloat) -> CGFloat {
        field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height ?? fallback
    }
}
