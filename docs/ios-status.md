# Quire iOS · 现状与验证记录（2026-12-25）

> 这份文件是「验证侧」的记录：构建能不能过、包对不对、桥接契约有没有错位、和
> `quire-compose` 的能力还差什么。源码由 Trae 负责，这里只做核对，不改 `src/`、`rust/`。
>
> 新增于本次：`assets/AppIcon.png`（图标）+ `ipa.conf` 的 `ICON=` 一行 +
> `tools/check-bridge-contract.py`（桥接契约检查）。

## 1. 两个模式都出得来包

| | ipa | 可执行文件 | 耗时 |
| --- | --- | --- | --- |
| debug（Trae 的默认） | 6.4 MB（`build/QuireIOS.ipa`） | 17.9 MB | 全量 17 s（热缓存） |
| release（`-Os` + dead_strip） | **3.0 MB**（`C:\ios\ipab\releases\QuireIOS-0.1.0.ipa`） | **6.5 MB** | 全量 39 s |

（数字含 M4 + M5。M4 之前是 debug 6.2 MB / 17.9 MB、release 2.6 MB / 5.8 MB；M5 把 `image` crate 链进来了，release 涨了 0.4 MB。）

两者都是 `arm64` / `MH_EXECUTE` / ad-hoc 已签，`quire_open`、`quire_dispatch`、
`quire_create`、`quire_free_string` 四个符号在 release 的 dead_strip 后依然在。
**要装机就发 release 那份**，debug 的 17.9 MB 里全是 `-Onone` 的调试信息。

```bat
ipab build C:\Users\ted\Desktop\project\quire\quire-swift --release --no-bump
```

`--release` 默认会把 build 号 +1 并往 `C:\ios\ipab\releases\` 拷一份；不喜欢版本自动
跳就加 `--no-bump`。

## 2. 桥接契约：75 个请求，零错位

`tools/check-bridge-contract.py` 把 `src/Bridge.swift` 里每条 `send("op", [...])`
的字段名，和 `rust/src/session.rs` 的 `Request` 枚举逐条对：

```
Swift ops: 75   Rust variants: 74
OK: every op's keys line up, and every required key is sent.
```

75 = 74 个 `Request` 变体 + `open`（走 `quire_open` 而不是 `quire_dispatch`）。
（M4 加了 `search`/`find`，M5 加了 `importAttachment`/`attachmentPaths`/`setImageWidth`。）

这一步值得每次都跑，原因是 `session.rs` 里绝大多数字段是 `#[serde(default)]`：
**字段名写错不会报错，只会静默取默认值**（比如把 `page` 写成 `pageId`，会去改
page 0）。这种错编译期、运行期都不响，只有上真机点一下才发现。

```bat
py -3 tools\check-bridge-contract.py
```

Rust 侧的逻辑本身也过了主机测试：`cargo test --release` 在 `C:\ios\rustcheck`
（工程的副本，不动 Trae 的 `target/`）里 **38 passed, 0 failed**，其中一条就是
`ffi_round_trip`——从模块外部按 Swift 的调法走一遍五个 C 符号，指针进、堆字符串出、
调用方 `quire_free_string`。M4 另加 `tests/search_find_test.rs` 两条（**2 passed**）：
建页 → 追加块 → `search` 命中该页且 snippet 含关键词 → `limit` 裁剪 1/200/默认 →
空查询与不存在词回空数组 → `find` 命中 1 处且 `start` 等于 UTF-8 字节偏移 →
`find "  "` 回空 → 未打开页时 `find` 回 `{"ok":false,"error":"no page is open"}`。
M5 再加 `tests/attach_test.rs` 两条（**2 passed**）：写一张 1×1 PNG → `importAttachment`
出 `image` 块（`attachment>0`、`imgPercent=100`、插在锚点之后）→ `attachmentPaths` 回的
路径真的在盘上、`width/height=1` → `setImageWidth 60` 生效、`5` 夹到 `10`；一个 `.txt`
在 `image:true` 下退成 `file` 块而不是报错；不存在的路径回 `{"ok":false,"error":"找不到…"}`。

## 3. 图标补上了

之前的包 `Payload/QuireIOS.app/` 里只有 `Info.plist`、`PkgInfo`、`QuireIOS`，**没有
任何 AppIcon** —— 装到桌面就是一格空白。现在：

- `assets/AppIcon.png`（1024²，白底 + `quire-compose` 的 `ic_launcher_foreground.png`
  原始黑白页形 logo，与安卓桌面图标一致）
- `ipa.conf` 里 `ICON="assets/AppIcon.png"`（就这一行改动）
- ipab 自动切片：`AppIcon60x60@2x/@3x`、`AppIcon76x76`、`@2x`、`AppIcon83.5x83.5@2x`
  五份都在包里，`Info.plist` 也补了 `CFBundleIcons` 与 `CFBundleIcons~ipad`

## 4. Info.plist 核对（装机相关）

已经是完整可装的状态：`CFBundleDisplayName=Quire`、`dev.quire.ios`、`0.1.0 (1)`、
`MinimumOSVersion=16.0`、`UIDeviceFamily=[1,2]`（iPhone + iPad）、`UILaunchScreen`
（无它 iOS 会给你上下黑边）、`NSCameraUsageDescription`（扫码）、
`NSLocalNetworkUsageDescription` + `NSAllowsLocalNetworking`（局域网同步）、
`UIRequiredDeviceCapabilities=arm64`、签名 `ad-hoc`、无 entitlements。

两点小瑕疵，不挡装机，但值得知道：

1. `UIRequiresFullScreen=true` 和 `UIApplicationSupportsMultipleScenes=true` 同时存在，
   语义上打架（前者会把 iPad 分屏关掉）。只想竖屏手机 + 横竖屏 iPad 的话，留
   `ORIENTATIONS="portrait"` 就够，多场景那项可以去掉。
2. iPhone 只有 `UIInterfaceOrientationPortrait`，iPad 给了三个方向——和
   `DEVICES="both"` 的意图一致，符合预期，只是提醒一下别以为是漏配。

## 5. 和 quire-compose 的能力对照

`quire-compose/PLAN.md` 的 M0–M2.99 全部 ✅。iOS 侧逐项对下来是**同档覆盖**：

| compose 的切片 | iOS 侧的落点 |
| --- | --- |
| M0 桥 + 模型 | `Bridge.swift`（69 个 typed 方法）、`Model.swift`（JSON → 行模型） |
| M1 壳 / 页面树 / 块编辑器 / 设置 | `Shell.swift`、`Sidebar.swift`、`Editor.swift`、`Sheets.swift` |
| 12 套主题 | `Theme.swift`：midnight 暗夜蓝 … crimson 荣艳红，12 套齐全 |
| 内联 marks / 字节→UTF-16 | `Marks.swift` + `MarkdownText.swift` |
| M2 组织器（收件箱 + 任务） | `Notes.swift`（1120 行）、`Organizer.swift`（1329 行）、`OrgModel.swift` |
| 五个智能视图 / 五种排序 / 看板 | `Organizer.swift` 的 `SmartChipsView`、`BoardPaneView`、`OrgTasksMenuSheetView` |
| 捕获浮层 + markdown 工具条 + 标签建议 | `Capture.swift` |
| 层级标签 / 多选 / 反向筛选 / 指令 | `TagFilterBarView`、`OrgSelectionBarView`、`orgCommands` |
| 回收站（打标 + 清空） | `orgRestore*` / `orgPurge*` / `orgEmptyBin` |
| M2.75 同步 | `Sync.swift`（719 行，含局域网二维码扫描 `QRScannerView`） |
| M4 搜索 | `Search.swift`（新增）+ `Bridge.search/find` + `session.rs` 的 `Search`/`Find` |
| M5 附件 | `Attachments.swift`（新增）+ `Bridge.importAttachment/attachmentPaths/setImageWidth` + `session.rs` 的同名三条 |

### M4 搜索：这次补上的垂直切片

两条路，共用一套回包字段（`Reply.hits`，顶层，不塞进 `view`）：

- **页面面板**（`PaletteView`）：顶栏放大镜 → 全屏遮罩 + 卡片，输入 180 ms 防抖，
  走 `SearchService`（FTS5、`SearchRequest::new`、`limit` 40 并夹在 `1..=200`）。
  每行是标题 + 命中片段，标题命中的行带「标题」角标。点一行（或回车打第一行）会
  `openPage`，然后 `pendingFocus` 指到命中的块；编辑器里新加的 `ScrollViewReader`
  把它滚到屏幕中间。
- **页内查找**（`FindBarView`）：顶栏 `text.magnifyingglass` → 页面上方压一条 44 pt
  的条（把正文推下去，不遮挡落点），输入 150 ms 防抖，走 `FindSession`（线性、无 IO）。
  右侧是 `3 / 12` 计数和上下两个步进器（超出首尾回绕），每次跳转同样用
  `pendingFocus` + `scrollTo(anchor: .center)`。游标（第几个）故意留在 Swift 侧：
  它是视图状态，Rust 记住它就得在每次编辑后作废。

`search` 在查之前先 `persistence.force_flush()`，否则刚敲下的字还在防抖队列里，
FTS 索引看不到——面板会「搜不到自己刚写的话」。

入口目前只挂在页面视图的顶栏（放大镜 = 面板，`text.magnifyingglass` = 页内查找）。
面板本身是 `QuireRoot` 的覆盖层，点中命中后会抬一下 `pagesAreaRequests` 计数，
由 `ShellView` 切到编辑器——所以在笔记/任务里打开面板也能落到正文。

已知约束（不是 bug，是这个切片的边界）：
- 块内命中用 UIKit 的选区画出来：`find` 回的 `start`/`end` 是 UTF-8 字节，`Editor.swift`
  交给 `utf16Index` 换成 UTF-16 再 `selectedRange`，同时 `scrollRangeToVisible`。选中的是
  真实文本，不是叠一层高亮，所以点一下就能接着改。
- 被折叠的子块、被反向筛选隐藏的块：`find` 会算进总数，但 `scrollTo` 找不到行就静默不动。
- 面板搜的是整个资料库（含回收站里打标未清空的页，取决于 core 的索引口径），不做
  「只搜当前子树」。

### M5 附件：第二个切片

三条请求，一个决定：**字节归 Rust，路径归桥**。

- `importAttachment { block, path, image }` —— 壳子把 picker 的安全作用域 URL 复制进自己的
  容器（`tmp/incoming/`），再把 Rust 读得到的路径递过去；`AttachmentStore` 落在
  `<data_dir>/attachments`（与桌面同一个目录约定），`image` 版先试 `import_file`（`image`
  crate 解码 + 生成缩略图），解不出来就退回 `import_any_file` 变成 file 块，而不是报错。
  然后**同一个动作里**写 `Command::InsertImage` / `InsertFile`：只写字节不留行、或只留行
  不写字节，都是一次泄漏。
- `attachmentPaths { ids }` —— 回 `data.attachments` 的 id→路径/名字/尺寸表。壳子没有别的
  办法知道 `FileManager` 路径，而每画一张图查一次库是把一页十张图变成十次查询。
- `setImageWidth { block, percent }` —— 显示宽度是文档事实，夹在 10..=100。

Swift 侧：`Attachments.swift`（`AttachmentInfo` + `AttachmentImages` 单例缓存 + 行视图）、
`BlockRowView` 的 `image`/`file` 分支、`BlockMenuSheet` 的「导入图片/文件…」与宽度三档、
`QuireRoot` 之外的 `ShellView.fileImporter`。解码在后台线程，主线程只拿 `UIImage`——
一页十张图在主线程解码就是十次掉帧。

已知约束：
- 缩略图只用于显示；「另存为 / 打开原文件」还没接（`source` 字段已经在回包里了）。
- 图片宽度是百分比三档（50/75/100），没有拖动改宽。
- file 块只显示名字与大小，点开不预览（要 `QLPreviewController`，属于 M5 的后半段）。

**还没做的，和 compose 的 “Next (not started)” 完全一致**：

- **M3 数据库/表格视图** —— iOS 侧一行都没有，最大的空白。桥接层也还没有任何 `db*` 请求
  （core 的 `core::database` / `storage::database_store` 是齐的，缺的是 UI 那半边）。
- **M6 局域网只读 Markdown 分享（5877）** —— 同步（5878/5879）做了，分享那半没做；
  core 的 `LanServer` 与 `export_service::export_page` 都现成，缺的是桥接与「分享」页。
- 组织器尾巴：重复任务完成后向前滚、笔记正文富渲染、看板吃标签筛选。

## 6. 复现命令

```bat
:: 1) Rust 静态库（改了 rust/ 才需要跑）
set SDKROOT=C:\ios\ipab\sdks\iPhoneOS26.5.sdk
set IPHONEOS_DEPLOYMENT_TARGET=16.0
set CC_aarch64_apple_ios=C:\msys64\ucrt64\bin\clang.exe
set CFLAGS_aarch64_apple_ios=-target arm64-apple-ios16.0 -isysroot C:\ios\ipab\sdks\iPhoneOS26.5.sdk
cargo build --target aarch64-apple-ios --release
copy rust\target\aarch64-apple-ios\release\libquire_bridge.a lib\

:: 2) 主机测试（不动 iOS 工程）
cargo test --release

:: 3) 契约检查
python tools\check-bridge-contract.py

:: 4) 出包
ipab build C:\Users\ted\Desktop\project\quire\quire-swift --release
ipab info  build\QuireIOS.ipa
```

环境本身的坑（代理、mirror、Swift 冷缓存、`xcrun`/`SDKROOT`）见
`docs/ipab-windows-toolchain.md`。
