import AppKit
import Combine
import Quartz
import UniCore
import UniStore


// MARK: - 图片：系统快速查看（用户 2026-11-17：侧栏展示笔记目录里的图片；2026-12-03 起单击开成标签，快速查看只留空格 / 右键）

extension SidebarViewController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    func imageURL(_ ref: NoteRef) -> URL? { workspace.noteFileURL(ref) }

    /// 选中的图片（按行序）。
    func selectedImageURLs() -> [URL] {
        outline.selectedRowIndexes.compactMap { row -> URL? in
            guard let n = outline.item(atRow: row) as? SidebarNode, case .image(let ref) = n.kind else { return nil }
            return imageURL(ref)
        }
    }

    func showQuickLook() {
        guard !selectedImageURLs().isEmpty, let panel = QLPreviewPanel.shared() else { return }
        view.window?.makeFirstResponder(outline)   // 面板沿响应链找数据源，起点是侧栏
        if panel.isVisible { panel.reloadData() } else { panel.makeKeyAndOrderFront(nil) }
    }

    /// 面板开着时选中变了：换成新选中的图；选中里没有图了就关掉。
    func refreshQuickLook() {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible,
              panel.dataSource === self else { return }
        if selectedImageURLs().isEmpty { panel.orderOut(nil) } else { panel.reloadData() }
    }

    /// 空格：开着就关、没开就开（只在选中有图片时接管）。
    func toggleQuickLook() -> Bool {
        guard !selectedImageURLs().isEmpty else { return false }
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
        } else {
            showQuickLook()
        }
        return true
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { !selectedImageURLs().isEmpty }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { selectedImageURLs().count }
    }
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            let urls = selectedImageURLs()
            return urls.indices.contains(index) ? urls[index] as NSURL : nil
        }
    }
    /// 面板是 key 时按上下键：交给侧栏换选中（同访达），面板跟着换图。
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        MainActor.assumeIsolated {
            guard event.type == .keyDown, [125, 126].contains(event.keyCode) else { return false }
            outline.keyDown(with: event)
            return true
        }
    }
}
