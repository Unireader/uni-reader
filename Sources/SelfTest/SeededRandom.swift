#if DEBUG
/// 带种子的随机数（SplitMix64，Steele / Lea / Flood 2014）：同一个种子出同一串数。
/// 自测里随机的那部分（`inkHandoff` 的笔长、成批、间隔）用它，种子写进报告、`--seed` 可重跑同一遍（清理方案 §2.6 / AM D.7）。
/// 界面测试 `SelfTestPartsTests` 用公开的参考值核对。
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
#endif
