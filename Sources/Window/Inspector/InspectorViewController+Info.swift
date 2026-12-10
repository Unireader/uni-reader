import AppKit
import Combine
import UniCore
import UniStore

/// Inspector「信息」页（清理方案 T18 / WC C3 从 InspectorViewController 拆出）。
extension InspectorViewController {
    // MARK: 信息页

    func progressText(_ doc: LibDocument) -> String {
        let cur = min(session.currentPageIndex + 1, max(1, doc.pageCount))
        let pct = doc.pageCount > 0 ? Int((Double(cur) / Double(doc.pageCount) * 100).rounded()) : 0
        return "\(cur) / \(doc.pageCount) · \(pct)%"
    }

    func infoRows(_ doc: LibDocument) -> [NSView] {
        var out: [NSView] = [sectionTitle(L("Document"))]
        out.append(kvRow(L("Title"), doc.title))
        out.append(kvRow(L("Pages"), "\(doc.pageCount)"))
        let progress = kvRow(L("Progress"), progressText(doc))
        progressValue = (progress as? NSStackView)?.arrangedSubviews.last as? NSTextField
        out.append(progress)
        out.append(kvRow(L("Added"), doc.addedAt.formatted(date: .abbreviated, time: .shortened)))
        out.append(kvRow(L("Last Opened"), doc.lastOpenedAt.formatted(date: .abbreviated, time: .shortened)))
        out.append(spacer(14))
        out.append(sectionTitle("\(L("Files")) · \(locations.count)"))
        let hashByVar = Dictionary(variants.map { ($0.id, $0.contentHash) }, uniquingKeysWith: { a, _ in a })
        for l in locations {
            let name = label(URL(fileURLWithPath: l.path).lastPathComponent, .callout)
            name.lineBreakMode = .byTruncatingTail
            var badges: [NSView] = []
            if l.inWorkspace { badges.append(badge(L("In Workspace"), .systemGreen)) }
            else if l.isRelative { badges.append(badge(L("Same Drive"), .systemBlue)) }
            if !l.isValid { badges.append(badge(L("Missing"), .systemOrange)) }
            let hash = label(String((hashByVar[l.variantId] ?? "").prefix(8)), .caption2)
            hash.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize - 2, weight: .regular)
            hash.textColor = .labelColor
            let line = hstack([name] + badges + [flexible(), hash])
            let path = label(workspace.resolvedPath(l), .caption2)
            path.textColor = .labelColor
            path.lineBreakMode = .byTruncatingMiddle
            var buttons: [NSButton] = []
            if locations.count > 1 {   // 至少保留一项
                buttons.append(iconButton("xmark.circle.fill",
                                          l.inWorkspace ? L("Delete this workspace copy") : L("Remove this file entry")) { [weak self] in
                    guard let self, self.locations.count > 1 else { return }
                    self.workspace.deleteLocation(l)
                    self.reloadLocations(doc.id)
                    self.lastSignature = ""
                    self.refresh()
                })
            }
            out.append(InspectorCard(content: vstack([line, path], spacing: 5), buttons: buttons))
        }
        return out
    }
}
