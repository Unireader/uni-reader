import AppKit
import Combine
import Quartz
import UniCore
import UniStore

/// 侧栏的行视图：段头、书、笔记、网页、图片……每种节点一行的样子（清理方案 T18 / WC C1 从 SidebarViewController 拆出）。
extension SidebarViewController {
    // MARK: 行视图

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let n = item as? SidebarNode else { return nil }
        switch n.kind {
        case .schedule:
            let today = ScheduleDay.today()
            let items = workspace.scheduleItems(from: today, to: today)
            let cell = countCell(symbol: "calendar", title: L("Schedule"), count: items.count, done: items.filter(\.isDone).count)
            cell.toolTip = L("Calendar and to-dos. The number is what’s done of today’s items.")
            return cell
        case .section(_, let title):
            let cell = NSTableCellView()
            let t = NSTextField(labelWithString: title)
            t.font = .preferredFont(forTextStyle: .subheadline)
            t.textColor = .labelColor   // 侧栏是材质底：分段标题靠字号区分，别用次要色（红线 ④，决策 8）
            t.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(t)
            cell.textField = t
            NSLayoutConstraint.activate([
                t.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                t.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        case .doc(let doc):
            // 镜像里没带 PDF 的书：灰一档 + 换个图标，不隐藏（隐藏了用户会以为笔记也没了）。
            // 服务器工作区里没文件 = 还没下载（大 PDF 等用到再下），换成下载图标，右键能下
            // 服务器工作区：已下载的提示「已下载到这台 Mac」；勾了「保持离线」的行尾多一个标记（本设备的偏好，§13.15）
            let local = workspace.hasLocalFileCached(doc.id)
            let server = workspace.isServerWorkspace
            let kept = server && ServerSyncCoordinator.shared.isKeptOffline(workspace, documentId: doc.id)
            let tip: String?
            if local {
                tip = !server ? nil : kept ? L("Downloaded to this Mac. Kept offline.") : L("Downloaded to this Mac.")
            } else {
                tip = !server ? L("Not available offline — reconnect the source drive to read it.")
                    : kept ? L("On the server, not downloaded yet. Kept offline: it downloads automatically.")
                    : L("On the server, not downloaded yet. Right-click to download it.")
            }
            let cell = DocRowCell(docID: doc.id,
                                  symbol: local ? "doc.richtext" : server ? "icloud.and.arrow.down" : "doc.badge.ellipsis",
                                  title: doc.title, dim: !local, kept: kept, tip: tip)
            cell.setDownload(ServerSyncCoordinator.shared.downloadProgress(workspace, documentId: doc.id))
            return cell
        case .md(let note):
            // 文件被手动删了 / 引用的盘没挂上 → 灰一档 + 换图标（同 PDF 那条规矩）
            let here = workspace.noteURL(note.ref).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            return iconCell(symbol: here ? "text.document" : "doc.badge.ellipsis", title: note.title,
                            subtitle: nil, dim: !here,
                            tip: here ? note.ref.relPath : L("The note file is missing."))
        case .noteFolder(_, let folder):
            return iconCell(symbol: "folder", title: folder.name, subtitle: nil, dim: false, tip: folder.path)
        case .image(let ref):
            return iconCell(symbol: "photo", title: ref.fileName, subtitle: nil, dim: false, tip: ref.relPath)
        case .board(let b):
            return iconCell(symbol: "scribble.variable", title: b.displayName, subtitle: nil, dim: false, tip: nil)
        case .exercise(let scope, let title, let count, let done):
            return countCell(symbol: scope.symbolName, title: title, count: count, done: done)
        case .exerciseSection:
            let cell = NSTableCellView()
            let t = NSTextField(labelWithString: L("Exercises"))
            t.font = .preferredFont(forTextStyle: .subheadline)
            t.textColor = .labelColor   // 侧栏是材质底：分段标题靠字号区分，别用次要色（红线 ④，决策 8）
            t.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(t)
            cell.textField = t
            NSLayoutConstraint.activate([
                t.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                t.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        case .web(let w):
            return iconCell(symbol: "globe", title: w.title.isEmpty ? L("Web Page") : w.title, subtitle: nil, dim: false,
                            tip: ByteCountFormatter.string(fromByteCount: w.bytes, countStyle: .file))
        case .webSection:
            let cell = NSTableCellView()
            let t = NSTextField(labelWithString: L("Web Pages"))
            t.font = .preferredFont(forTextStyle: .subheadline)
            t.textColor = .labelColor   // 侧栏是材质底：分段标题靠字号区分，别用次要色（红线 ④，决策 8）
            t.toolTip = L("Right-click to import a web page folder")
            t.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(t)
            cell.textField = t
            NSLayoutConstraint.activate([
                t.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                t.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        case .boardSection:
            let cell = NSTableCellView()
            let t = NSTextField(labelWithString: L("Boards"))
            t.font = .preferredFont(forTextStyle: .subheadline)
            t.textColor = .labelColor   // 侧栏是材质底：分段标题靠字号区分，别用次要色（红线 ④，决策 8）
            t.toolTip = L("Right-click to create a board")
            t.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(t)
            cell.textField = t
            NSLayoutConstraint.activate([
                t.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                t.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        case .noteSection(let source, let folder):
            // 段头：内建源就叫「笔记」，引用源多一枚链接图标 + 各条路径当提示；
            // 这台电脑上一条路径都不在 → 段名后面注明，右键「添加这台电脑上的位置…」
            let cell = NSTableCellView()
            let here = source.kind == .reference ? source.localPath() : nil
            let mirror = source.mirrorURL(workspace: workspace.folder) != nil
            let title = source.kind != .reference ? source.name
                : mirror ? String(format: L("%@ ↗ (server mirror, read-only)"), source.name)
                : here == nil ? String(format: L("%@ ↗ (not on this Mac)"), source.name) : "\(source.name) \u{2197}"
            let t = NSTextField(labelWithString: title)
            t.font = .preferredFont(forTextStyle: .subheadline)
            t.textColor = .labelColor   // 侧栏是材质底：分段标题靠字号区分，别用次要色（红线 ④，决策 8）
            t.lineBreakMode = .byTruncatingTail
            t.toolTip = source.kind == .reference
                ? String(format: L("Referenced folder · %d notes"), folder.noteCount) + "\n"
                    + source.paths.map { ($0 == here ? "✓ " : "    ") + ($0 as NSString).abbreviatingWithTildeInPath }
                        .joined(separator: "\n")
                    + (mirror ? "\n" + L("None of these folders is on this Mac. This is a read-only copy kept on the server; add the folder's location here to edit it.")
                       : here == nil ? "\n" + L("None of these folders is on this Mac. Right-click to add its location here.") : "")
                : String(format: L("%d notes in this workspace"), folder.noteCount)
            t.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(t)
            cell.textField = t
            NSLayoutConstraint.activate([
                t.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                t.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        case .notice(let notice):
            switch notice {
            case .sourceBack(_, let count):
                let sub: String
                switch count {
                case .none: sub = L("Checking what needs syncing…")
                case .some(0): sub = L("Both sides match · switch back")
                case .some(let k): sub = String(format: L("%d items to sync · tap to review"), k)
                }
                return iconCell(symbol: "eject", title: L("Source drive is connected"), subtitle: sub, dim: count == nil, tip: nil)
            case .unsynced(_, let count):
                return iconCell(symbol: "externaldrive.badge.timemachine",
                                title: String(format: L("%d items written offline"), count),
                                subtitle: L("Review and sync them back"), dim: false, tip: nil)
            }
        }
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        if case .notice = (item as? SidebarNode)?.kind { return 40 }
        return outlineView.rowHeight
    }

    private func iconCell(symbol: String, title: String, subtitle: String?, dim: Bool, tip: String?) -> NSView {
        let cell = NSTableCellView()
        let img = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        // 「不可用」：图标交给系统画（isEnabled），文字用系统的不可用色（文字标签设 isEnabled 不会变淡；用户 2026-12-06 看过演示定）
        img.isEnabled = !dim
        let t = NSTextField(labelWithString: title)
        t.lineBreakMode = .byTruncatingTail
        t.textColor = dim ? .disabledControlTextColor : .labelColor
        cell.imageView = img
        cell.textField = t
        cell.toolTip = tip
        let texts: NSView
        if let subtitle {
            let s = NSTextField(labelWithString: subtitle)
            s.font = .preferredFont(forTextStyle: .caption1)
            s.textColor = .labelColor
            s.lineBreakMode = .byTruncatingTail
            let v = NSStackView(views: [t, s])
            v.orientation = .vertical
            v.alignment = .leading
            v.spacing = 1
            texts = v
        } else {
            texts = t
        }
        let stack = NSStackView(views: [img, texts])
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            img.widthAnchor.constraint(equalToConstant: 16),
        ])
        return cell
    }

    /// 习题那几行：图标 + 名字 + 行尾的题数（同「邮件」侧栏的未读数，颜色用 `labelColor`——侧栏是玻璃底，红线 ④）。
    /// 图标 + 名字 + 行尾的数。给了 `done` → 「已做/共」（习题，§16），否则只有数。
    private func countCell(symbol: String, title: String, count: Int, done: Int? = nil) -> NSView {
        let cell = NSTableCellView()
        let img = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        let t = NSTextField(labelWithString: title)
        t.lineBreakMode = .byTruncatingTail
        t.textColor = .labelColor
        let n = NSTextField(labelWithString: count <= 0 ? "" : done.map { "\($0)/\(count)" } ?? String(count))
        if let done, count > 0 { n.toolTip = String(format: L("Done %d of %d"), done, count) }
        n.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        n.textColor = .labelColor
        n.setContentCompressionResistancePriority(.required, for: .horizontal)
        n.setContentHuggingPriority(.required, for: .horizontal)
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.imageView = img
        cell.textField = t
        for v in [img, t, n] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(v) }
        NSLayoutConstraint.activate([
            img.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            img.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            img.widthAnchor.constraint(equalToConstant: 16),
            t.leadingAnchor.constraint(equalTo: img.trailingAnchor, constant: 6),
            t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            n.leadingAnchor.constraint(greaterThanOrEqualTo: t.trailingAnchor, constant: 6),
            n.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            n.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}
