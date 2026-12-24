import UIKit
import UniCore

/// 写字相关的偏好（只在本机）。橡皮两项的键名与取值含义同 Mac 的 `AppModel`。
@MainActor
enum InkPrefs {
    static let fingerKey = "iosFingerDraws"
    static let eraserModeKey = "eraserMode"
    static let eraserRadiusKey = "eraserRadius"
    static let eraserRange: ClosedRange<Double> = 0.005...0.06

    private static var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// 手指能不能写。没有 Apple Pencil 可用的 iPhone 默认能。
    static var fingerDefault: Bool { isPhone }
    static var fingerDraws: Bool {
        get { UserDefaults.standard.object(forKey: fingerKey) as? Bool ?? fingerDefault }
        set { UserDefaults.standard.set(newValue, forKey: fingerKey) }
    }

    /// 眼下用第几支笔（书页与草稿纸共用）。
    static var penIndex: Int {
        get { UserDefaults.standard.integer(forKey: "iosPenIndex") }
        set { UserDefaults.standard.set(newValue, forKey: "iosPenIndex") }
    }

    static var eraserMode: EraserMode {
        get { EraserMode(rawValue: UserDefaults.standard.string(forKey: eraserModeKey) ?? "") ?? .partial }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: eraserModeKey) }
    }

    /// 橡皮半径（占页宽的比例）。手机页面窄，默认大一档，不然手指盖住都看不见擦到哪。
    static var eraserDefault: Double { isPhone ? 0.03 : 0.02 }
    static var eraserRadius: Double {
        get {
            let v = UserDefaults.standard.double(forKey: eraserRadiusKey)
            return v > 0 ? v : eraserDefault
        }
        set { UserDefaults.standard.set((newValue * 1000).rounded() / 1000, forKey: eraserRadiusKey) }
    }
}
