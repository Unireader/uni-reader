import Foundation
import UniCore

/// 图层的增删排序，Mac 的图层面板与 iOS 版共用（iOS 也编这个文件，docs/IOS-PLAN.md §3）。
/// 只改 `inkLayers` / `activeLayerID`，落库走 `DocTabModel` 的订阅。
extension DocSession {
    enum LayerError: LocalizedError {
        case archiveFailed
        var errorDescription: String? { L("Could not archive this layer, so nothing was deleted.") }
    }

    /// 新建图层：追加后立即设为当前作画图层（命名 / 配色规则与平板 `layerAdd` 共用 `InkLayer.next(after:)`）。
    func addInkLayer() {
        let layer = InkLayer.next(after: inkLayers)
        inkLayers.append(layer)
        activeLayerID = layer.id
    }

    func toggleInkLayer(_ id: UUID) {
        guard let i = inkLayers.firstIndex(where: { $0.id == id }) else { return }
        inkLayers[i].visible.toggle()
    }

    /// 改名 / 改色。名字去掉首尾空白后是空的就不改。
    func updateInkLayer(_ id: UUID, name: String, colorKey: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let i = inkLayers.firstIndex(where: { $0.id == id }) else { return }
        inkLayers[i].name = name
        inkLayers[i].colorKey = colorKey
    }

    /// 把第 `from` 层挪到第 `to` 个空位（挪之前的下标），整体重排 `sortOrder`（等于新位置下标）。
    func moveInkLayer(from: Int, toOffset to: Int) {
        guard inkLayers.indices.contains(from) else { return }
        var list = inkLayers
        list.insert(list.remove(at: from), at: min(max(0, to > from ? to - 1 : to), list.count))
        for i in list.indices { list[i].sortOrder = i }
        inkLayers = list
    }

    /// 删除图层，连同它上面的笔迹。只剩一层时不删（总要留一层可画）。
    /// 🔴 **先归档、再删**（`BACKUP-PLAN.md §2.4`）。归档失败就整个放弃——反过来做，中间任何一步出错都等于这一层的笔迹已经没了。
    func removeInkLayer(_ layer: InkLayer) throws {
        guard inkLayers.count > 1 else { return }
        if inkStrokeCount(layerId: layer.id) > 0, let store, let docId = documentId,
           Trash.archiveInkLayer(store: store, documentId: docId, documentTitle: title, layerId: layer.id,
                                 layerName: layer.name, isDefaultLayer: layer.id == InkLayer.defaultID) == nil {
            throw LayerError.archiveFailed
        }
        deleteInkStrokes(layerId: layer.id)
        inkLayers.removeAll { $0.id == layer.id }
        if activeLayerID == layer.id { activeLayerID = inkLayers.first?.id }
    }
}
