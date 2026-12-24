import Foundation

/// 橡皮怎么擦：整笔删掉，还是只擦碰到的那一段（规则在 `InkEdit.erase`）。
public enum EraserMode: String, CaseIterable {
    case stroke, partial
    public var label: String { self == .stroke ? L("Whole Stroke") : L("Partial") }
}
