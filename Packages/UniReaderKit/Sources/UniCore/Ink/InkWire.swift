import Foundation

/// 平板线上消息里笔迹那几样的解 / 编（字典形态，`WireCodec` 在它外面转二进制，`PROTOCOL.md §4`）。
/// 页内与草稿纸两条链路共用（原来各写一份，清理方案 T7）。
public enum InkWire {
    /// 线上点集 `[[x, y, z]]` → 点；缺的分量按 x = 0、y = 0、压感 0.5 补。坐标系由消息决定（页内归一化或画布点）。
    public static func points(_ any: Any?) -> [InkPoint] {
        guard let raw = any as? [[NSNumber]] else { return [] }
        return raw.map { p in
            InkPoint(p.count > 0 ? p[0].floatValue : 0,
                     p.count > 1 ? p[1].floatValue : 0,
                     p.count > 2 ? p[2].floatValue : 0.5)
        }
    }

    /// 笔迹 → 线上字典（`strokes` / `scratchStrokes` 等镜像）。页内的带 `page`，画布的不带。
    public static func dicts(_ strokes: [InkStroke], withPage: Bool) -> [[String: Any]] {
        strokes.map { st in
            var d: [String: Any] = ["pen": ["color": st.color.cssRGBA, "w": st.width, "t": st.type.rawValue],
                                    "pts": st.points.map { [$0.x, $0.y, $0.z] }]
            if withPage { d["page"] = st.page }
            return d
        }
    }

    /// 布尔字段：解码器给的可能是 `Bool`，也可能是 `NSNumber`（如 `undo.redo`）。缺省 false。
    public static func flag(_ obj: [String: Any], _ key: String) -> Bool {
        (obj[key] as? Bool) ?? ((obj[key] as? NSNumber)?.boolValue ?? false)
    }
}
