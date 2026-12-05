import Foundation

/// 滚动锚点：文档位置（页 + 页内比例），与视口大小/缩放无关。`origin` 标识来源以防回环。
public struct ScrollAnchor: Equatable {
    public var page: Int
    public var frac: Double
    public var seq: Int
    public var origin: String   // "mac" | "pad" | "toc" | "search" | "restore"
    public var senderT: Double = 0   // 发送端单调时钟(ms)，>0 启用时间戳插值；0=本地(sim/mac)走低通
    /// 落位方式：nil = `frac` 贴视口顶边；非 nil = 页内从 `frac` 起、高这么多（页内比例）的一段摆到视口**中间**，
    /// 段比视口还高就贴顶露出段首（Inspector 定位图片笔记，用户 2026-10-13）。只给阅读区用，不上线。
    public var centerSpan: Double? = nil

    /// 起步方式：true = 从当前位置起步、交给 `ScrollFollower` 的低通滤波器动画飞过去
    /// （想要「看得见」的跳转，目前只有搜索切换命中）；false = 首帧当帧对齐、瞬间到位
    /// （TOC/restore 要的是即时定位，不需要额外的滚动动画，见 `ScrollFollower.apply`）。
    public var animate: Bool { origin == "search" }

    public init(page: Int, frac: Double, seq: Int, origin: String, senderT: Double = 0, centerSpan: Double? = nil) {
        self.page = page
        self.frac = frac
        self.seq = seq
        self.origin = origin
        self.senderT = senderT
        self.centerSpan = centerSpan
    }
}
