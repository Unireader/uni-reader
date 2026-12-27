# AGENTS.md — UniReader iOS / iPadOS

方案、分期、缺口：`../docs/IOS-PLAN.md`（先读它）。本工程和 Mac 版在同一个 git 仓库；根目录 `../AGENTS.md` 的红线照样适用（NSView 换成 UIView 来读）。

## 构建

```bash
bash ios/build.sh             # 只验证能不能编过（真机架构、不签名，十几秒）
bash ios/build.sh --install   # 编好、签名、装到接着的那台 iPhone / iPad 并打开
bash ios/build.sh --test      # 装好后在设备上跑自测，报告与截图在 build/dev/ios/device-test/
bash ios/build.sh --sim       # 模拟器版（要先装模拟器运行时）
bash ios/selftest.sh          # 自测：在 Mac 上直接跑（Catalyst），改了 ios/ 或共用文件都跑一遍
bash ios/selftest.sh pad      # 输入板对着真的 Mac 端跑；动了 ios/Sources/Pad、Sources/Server、AppModel+Pad* 就跑
```

- 产物只在 `build/dev/ios/`；`ios/UniReader.xcodeproj` 是生成物，改 `ios/project.yml`。
- 第三方包只用本机缓存，不联网；缺了由用户拉取（项目规矩：不代用户安装依赖）。

## 规矩

- 🔴 **共用优先**：要用 Mac 的某个文件，把它加进 `ios/project.yml`，别复制一份来改。只差几处 AppKit 的，用 `#if os(macOS)` 隔开；差得多的，把不挑平台的一半拆成单独文件。
- 🔴 **`Sources/Host/StandIns.swift` 里的替身只许回答「没有」**，不许在里面写半套功能。
- 🔴 **落库不押在界面生命周期上**：写字、批注只改 `DocSession`，由 `DocTabModel` 的订阅落库；合上书一律走 `ReaderViewController.close()`（先结清、再放手）。
- 🔴 **同一路径同一个 `WorkspaceManager`**：只经 `WorkspaceRegistry.acquire` / `release`。
- 🔴 **不存绝对路径**（容器路径会变）。
- 界面全部 UIKit、系统标准控件；SwiftUI 只用在设置表单（`ServersView`）。文字一律 `L("英文原文")`，iOS 独有的加进 `Sources/Resources/{en,zh-Hans}.lproj/iOS.strings`，两种语言都要。
- 文字颜色用 `.label`，层级靠字号（红线 ④）。

## 结构

| 目录 | 内容 |
|---|---|
| `Sources/App/` | `AppDelegate`（含场景）、`AppRouter`（首页 ↔ 工作区）、`Alerts` |
| `Sources/Host/` | 共用代码要的宿主类与替身、AppKit 名字的对照、写字偏好 `InkPrefs` |
| `Sources/Scratch/` | 草稿纸与画板：`ScratchPadView`（触摸、惯性、页图；图层与框选同 Mac）、两者的界面 |
| `Sources/Notes/` | Markdown 的只读与编辑视图（`NoteText`）、一篇笔记的界面（自动保存）、键盘上方的按钮、打 `[[` 的候选列表 `NoteLinkList`、演示块 `AnimBlockView`、SVG 图 `SVGPictures`；`MarkdownDocView` 是共用代码问「哪篇有没存的字」的入口 |
| `Sources/Exercise/` | 习题：做题界面（显示 / 操作两个文件）、题目列表、写作答与笔记的编辑面板、题目草稿纸 |
| `Sources/Schedule/` | 日程：月历与列表、一件事的编辑页 |
| `Sources/Pad/` | 输入板：连 Mac（`PadLink`）、远端页图（`PadPages`）、落笔、框选与回推对账（`PadInk`）、下发消息翻成共用模型（`PadWire`）、习题、笔记、选笔盘、主界面与菜单、配对与扫码 |
| `Sources/Web/` | 网页课件的界面（地址、脚本、消息同 Mac，在共用的 `WebDocPage`） |
| `Sources/Library/` | 首页、书库、书库搜索 `LibrarySearch`、最近删除、备份、连接服务器、设置 |
| `../starter/seed/ios/` | 示例工作区（第一次打开时装，`../docs/STARTER-WORKSPACE.md`；`WorkspaceRegistry.installStarterOnFirstLaunch`） |
| `Sources/SelfTest/` | 自测用例（只在 Debug 包里），由 `ios/selftest.sh` 启动 |
| `Sources/Reader/` | 阅读界面、写字工具条 `InkToolbar`（书页与草稿纸共用，经 `InkSurface`）、`ReaderView`（平台部分 / 触摸 / 选字手柄 / 图钉）、写字手势、目录 / 搜索 / 批注 / 图层 / 笔的面板 |
