import Foundation

/// 表之间的父子关系（库里的外键）与「删父行时子行怎么办」，只此一份（清理方案 P0-20，T10 的一小块）。
///
/// 外键在库里全是 `ON DELETE CASCADE`；标成 `detached` 的那条在删父行**之前**先把外键置空——删 PDF 不删题
/// （`EXERCISE-PLAN.md §33`：App `detachExercises`、`MirrorApply.write` ⓪）。所以「删父行时会连带删掉的子行」要看这里，
/// 不能直接拿外键：回收站该归档哪些子行、服务器删父行后要给哪些表补记删除，都从这里来。
/// `TableRelationsTests` 核对它与建表语句里的外键一条不差，`TrashStore` 的恢复顺序与它不矛盾。
public enum TableRelations {
    public enum WhenParentDeleted: Equatable, Sendable {
        /// 跟着父行删掉
        case deletedWithIt
        /// 摘下来留着（外键置空）
        case detached
    }

    public struct Child: Equatable, Sendable {
        public let table: String
        public let foreignKey: String
        public let whenParentDeleted: WhenParentDeleted
    }

    /// 父表 → 子表。
    public static let children: [String: [Child]] = [
        "document": [Child(table: "variant", foreignKey: "document_id", whenParentDeleted: .deletedWithIt),
                     Child(table: "note", foreignKey: "document_id", whenParentDeleted: .deletedWithIt),
                     Child(table: "ink_layer", foreignKey: "document_id", whenParentDeleted: .deletedWithIt),
                     Child(table: "scratch_pad", foreignKey: "document_id", whenParentDeleted: .deletedWithIt),
                     Child(table: "exercise", foreignKey: "document_id", whenParentDeleted: .detached)],
        "variant": [Child(table: "location", foreignKey: "variant_id", whenParentDeleted: .deletedWithIt)],
        "exercise": [Child(table: "exercise_attempt", foreignKey: "exercise_id", whenParentDeleted: .deletedWithIt)],
        "board_note": [Child(table: "board_page", foreignKey: "board_id", whenParentDeleted: .deletedWithIt),
                       Child(table: "board_item", foreignKey: "board_id", whenParentDeleted: .deletedWithIt)],
    ]

    /// 删 [parent] 的行时跟着被删掉的子表（摘下来的不算）。
    public static func deletedWith(_ parent: String) -> [Child] {
        children[parent, default: []].filter { $0.whenParentDeleted == .deletedWithIt }
    }

    /// 删了会连带删掉别的表的行的那几张表。
    public static let cascadingParents: Set<String> = Set(children.keys.filter { !deletedWith($0).isEmpty })
}
