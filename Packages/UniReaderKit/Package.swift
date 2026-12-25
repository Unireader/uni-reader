// swift-tools-version:6.0
import PackageDescription

// UniReader 的纯逻辑模块（`../../docs/CLEANUP-PLAN.md` 第 1 阶段，2026-12-05 起）。
// App（`project.yml` 的本地包）和服务器（`../../server/Package.swift`）都依赖这里；单元测试在这里跑：
//
//   swift test --package-path Packages/UniReaderKit
//
// 模块（逐步长出来，先有存储与同步）：
//   UniStore  工作区库：SQLite 连接、建表 / 迁移、各表读写、指纹 / 三方判定 / 行写入（离线副本与服务器同步共用）、备份保留策略
//   UniSync   连接服务器的同步：线格式（跨端契约 `docs/PROTOCOL.md §9`，安卓 `SyncWire.kt` 同步改）、行工具、客户端算法
//   UniSyncClient  App 这一侧连服务器：HTTP 客户端 `ServerClient`、一轮同步的读写 `ServerSyncIO`、笔记 / 向量同步、导出为本地工作区
//                  （调度 `ServerSyncCoordinator` 带界面状态，留在 App）
//   UniCore   App 的纯逻辑（不碰界面，只 macOS）：笔迹 / 批注 / 画板 / 草稿纸模型、习题、日程、Markdown 链接与笔记树、
//             搜索索引、MCP 统计、Agent 上下文文字、对账快照 `PersistedList` 等，随清理逐批挪进来（服务器不依赖它）
//   UniAnim   Markdown 笔记里 ```anim 分步演示块的解析 / 套件 / 执行 / 布局（只 macOS，要 CoreText；画图的 `AnimPainter` /
//             `AnimBlockView` 留在 App）。安卓 `shared/anim/` 是它的对照实现，跨端向量 `spike/anim-vectors.txt`（`AnimVectorsTests`）
//
// 开发用工具（不是产品）：`Tools/ServerClientE2E`（App 侧客户端对真服务器的端到端，`spike/server-client-test.sh` 起服务器后跑它）、
// `Tools/AndroidServerInterop`（Mac ↔ 安卓经服务器互通，`spike/android-server-e2e.sh` 用）、
// `Tools/StarterSeed`（生成随 App 发的示例工作区，`starter/build.py` 用）。
//
// 只给 App / 服务器真正要用的东西加 `public`；测试用 `@testable import`。`scripts/check-public.py`（lint 的 `public-unused`）按名字查外面用不到的 public；
// 编译器要求必须 public、名字却不在外面出现的（协议要求的实现等），在那一行末尾写 `// public：原因`。
// Linux（服务器静态编译）上没有系统的 SQLite 与 CryptoKit：用 swift-toolchain-sqlite（SQLite 源码随包编进去）
// 与 swift-crypto（API 同 CryptoKit），只在 Linux 上接到目标；macOS 上用系统库，不链接这两个包。
// 🔴 第三方包由用户执行 `swift package resolve` 拉取（项目规矩：不代用户安装依赖）。
let linuxOnly: TargetDependencyCondition? = .when(platforms: [.linux])
let linuxDeps: [Target.Dependency] = [
    .product(name: "Crypto", package: "swift-crypto", condition: linuxOnly),
    .product(name: "SwiftToolchainCSQLite", package: "swift-toolchain-sqlite", condition: linuxOnly),
]

let package = Package(
    name: "UniReaderKit",
    platforms: [.macOS(.v14), .iOS(.v17)],   // iOS：`ios/` 工程（docs/IOS-PLAN.md）
    products: [
        .library(name: "UniStore", targets: ["UniStore"]),
        .library(name: "UniSync", targets: ["UniSync"]),
        .library(name: "UniSyncClient", targets: ["UniSyncClient"]),
        .library(name: "UniCore", targets: ["UniCore"]),
        .library(name: "UniAnim", targets: ["UniAnim"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"),
        .package(url: "https://github.com/swiftlang/swift-toolchain-sqlite.git", from: "1.0.0"),
    ],
    targets: [
        .target(name: "UniStore", dependencies: linuxDeps),
        .target(name: "UniSync", dependencies: ["UniStore"] + linuxDeps),
        .target(name: "UniSyncClient", dependencies: ["UniStore", "UniSync"]),
        .target(name: "UniCore", dependencies: ["UniStore", "UniSync"]),
        .target(name: "UniAnim"),
        .executableTarget(name: "ServerClientE2E", dependencies: ["UniStore", "UniSync", "UniSyncClient"],
                          path: "Tools/ServerClientE2E"),
        .executableTarget(name: "AndroidServerInterop", dependencies: ["UniStore", "UniSync", "UniSyncClient"],
                          path: "Tools/AndroidServerInterop"),
        // 随 App 发的示例工作区：写库、量文字在页面上的位置（`starter/build.py` 调它，`docs/STARTER-WORKSPACE.md`）
        .executableTarget(name: "StarterSeed", dependencies: ["UniCore", "UniStore"], path: "Tools/StarterSeed"),
        // 只给测试用的公共件（仓库路径等），不是产品
        .target(name: "UniTestSupport", path: "Tests/UniTestSupport"),
        .testTarget(name: "UniStoreTests", dependencies: ["UniStore", "UniCore", "UniTestSupport"]),   // UniCore：离线副本报告的文字在那里（MirrorReport，P0-23）
        .testTarget(name: "UniSyncTests", dependencies: ["UniSync", "UniStore", "UniTestSupport"]),
        .testTarget(name: "UniSyncClientTests", dependencies: ["UniSyncClient", "UniSync", "UniStore"]),
        .testTarget(name: "UniCoreTests", dependencies: ["UniCore", "UniStore", "UniSync", "UniTestSupport"]),
        .testTarget(name: "UniAnimTests", dependencies: ["UniAnim", "UniTestSupport"]),
    ],
    swiftLanguageModes: [.v5]
)
