# STARTER-WORKSPACE.md — 示例工作区（第一次打开 App 就有的内容）

> 2026-12-25 用户提：「帮我给三端，安卓 macOS 和 iOS 做一下 demo 工作区，首次打开就会有一个 pdf 和一些笔记，这样就可以指导用户怎么使用了」。同日三端做完。

## 现状摘要

- 第一次打开 App，自动装好一个「示例工作区」（英文界面是「Sample Workspace」）并打开。里面有一本练习用的 PDF《UniReader 使用指南》（6 页，写着这个平台自己的操作，带练习框，书页上已有一条高亮、一条批注、一个书签和几笔手写）、
  三篇 Markdown 笔记（清单、写法、读书笔记示例）和一张手写的画板。
- 每个平台、每种语言（中 / 英）各一份成品，在 `starter/seed/`，随 App 一起编进去；用的时候拷一份出来，用户随便改。

## 1. 什么算「第一次打开」

只看一次，之后不再装；用户删掉了也不会再冒出来。

| 端 | 条件 | 放哪 | 打开后停在哪 |
|---|---|---|---|
| Mac | 没有「上次使用的工作区」、最近列表是空的，而且不是双击 `.unrd` 或链接拉起的 | `~/Library/Application Support/UniReader/`，和空的默认工作区同一处 | 两个标签：使用指南（选中）、清单 |
| iOS | 头一回启动，本机一个工作区都没有 | `Documents/`，「文件」App 里看得到 | iPad 打开使用指南；iPhone 停在书库，书和笔记都列在那里 |
| 安卓 | 头一回启动，没开过工作区、没扫过存储、没连过 Mac 和服务器 | App 自己的外部目录 `Android/data/<包名>/files/Workspaces/`（不要权限） | 两个标签：使用指南（选中）、清单；按返回回到启动页，它在「最近打开」里 |

- 从旧版更新上来、已经有工作区的，不装。
- 装不成（磁盘满之类）不挡启动：Mac 照旧开空的默认工作区，另两端停在首页；原因记日志。
- 🔴 安卓的那份随 App 卸载一起删，和「新建」出来的不同。
- 安卓以前不给「所有文件访问权限」就进不了阅读界面，现在能进了，所以要按路径选文件的地方（`FileBrowser`）自己先问权限（`shared/StorageAccess.ensure`）。

## 2. 装的时候做什么

Mac 与 iOS 共用 `UniCore/Support/StarterWorkspace`，安卓是 `local/StarterWorkspace.kt`。

1. 拷到目标旁边的临时目录，改好再改名过去：中途失败不留半个工作区。已经有同名的就报错，不覆盖。
2. 库结构比本版本旧时照常升级（Mac / iOS 在这一步，安卓在打开时）。所以以后升 schema 不用重新生成成品。
3. 起名字；书、版本、画板的时间改成现在。
4. 🔴 **每一份的 `workspace_id` 都不一样**：成品里没有这个值，Mac / iOS 装时给一个新的，安卓等要用时才补。写死在成品里的话，两台设备各自的示例会被同步当成同一个工作区。

## 3. 改内容

源头在 `starter/`，成品在 `starter/seed/<平台>/Starter/<zh-Hans|en>/`，两样都提交。

| 文件 | 内容 |
|---|---|
| `book.py` | PDF 的正文与版式。`P(mac, ios, android)` 是三端不同的那几句，练习区三端一样 |
| `ink.py` | 手写笔迹：「手写」那页要擦的线和要挪的星、画板 |
| `notes/<语言>/` | 笔记原文，三端一样 |
| `build.py` | 生成：HTML → Chrome 印成 PDF → 拷笔记 → `Packages/UniReaderKit/Tools/StarterSeed` 写库 |

```bash
python3 starter/build.py            # 六份全做，约 20 秒；要 Mac 上的 Google Chrome
python3 starter/build.py android    # 只做一个平台
```

- 高亮、批注、下划线按**文字**找位置（`build.py` 的 `TEXT`），改了正文要保证那几个字还在、而且那一页只出现一次，否则生成时报错。
- `book.py` 里练习框的位置和 `ink.py` 的坐标要对着改（都是整页 640×905 的 CSS 像素）。
- 🔴 指南里写的按钮名、快捷键照界面实际的写。**改了界面上这些文字或默认快捷键，要回来改 `book.py` 再生成**，没有自动检查。
- 画板第一次打开时原点在屏幕正中、不缩放：Mac 用原大，手机和平板用一半大小，一屏看得全。
- 清单那篇笔记的文件名写在两处代码里（`StarterWorkspace.checklists`、`StarterWorkspace.kt` 的 `checklists`），改名要一起改。

## 4. 怎么编进去

- Mac：`project.yml` 的资源目录，进 `Contents/Resources/Starter/`。iOS：`ios/project.yml`，进 App 包的 `Starter/`。
- 安卓：`android/app/build.gradle.kts` 把主仓库的 `starter/seed/android` 当 assets 目录（和 Markdown 引擎一样，安卓仓库要放在主仓库里编）。

## 5. 测试

- 模块测试 `StarterWorkspaceTests`：六份成品都装得出来，PDF 的 hash 对得上，标注读得回来、都在页内，笔记里的 `[[链接]]` 都指得到，两份的身份不同，不覆盖已有的。
- Mac 自测 `starter`：从 App 包里装一份，按预设开出两个标签、停在使用指南，标注 / 笔记 / 画板都在。
- iOS 自测 `SelfTest+Starter`：只装一次，书、笔记、画板都打得开（逐页截图）。平时跑自测不自动装（`UNIREADER_SELFTEST`）。
- 安卓插桩 `StarterWorkspaceTest`：中英两份从 assets 装出来、东西齐、不覆盖。
- iPhone 上第一次打开停在书库这一步只在代码里走通，没在真机上看过（`MANUAL-CHECKS.md` M-050）。
