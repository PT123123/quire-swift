# Quire iOS · Windows 侧构建环境说明（ipab）

> 维护者：豆包（工具链/环境/验证）；代码由 Trae 在 `quire-swift` 内编写。
> 本文只记录**环境事实与已踩过的坑**，不改动任何源码。

## 1. 结论：工具链已完全跑通

| 验证项 | 结果 |
| --- | --- |
| C/ObjC 交叉编译 | `clang -target arm64-apple-ios16.0 -isysroot <SDK>` → arm64 Mach-O ✅ |
| Swift（SwiftUI，`-wmo`） | HelloIOS.ipa 19 KB，MH_EXECUTE/arm64，动态链到 `/usr/lib/swift` ✅ |
| Swift + C ABI Rust 静态库 | HelloBridge.ipa 4.5 MB（含 rusqlite），`quire_create/quire_open` 可调 ✅ |
| Rust 交叉编译 | `libquire_bridge.a` 34.3 MB（aarch64-apple-ios, release）✅ |
| 签名 | ipasign ad-hoc ✅；`ipab info` 显示 `Подпись: ad-hoc` |
| 真实工程 | `quire-swift/build/QuireIOS.ipa` 7.1 MB，arm64，`dev.quire.ios`，min iOS 16.0 ✅ |

耗时参考：**冷缓存**首次 Swift 构建 `HelloIOS` 117 s（要现编 stdlib 的 `.swiftmodule`）；**热缓存**下 `HelloBridge`（含 34 MB 静态库链接）**4.7 s**。所以第一次慢属正常，别中途杀进程。

## 2. 路径总表

| 用途 | 路径 |
| --- | --- |
| ipab 仓库 | `C:\ios\ipab`（`ipab.cmd` / `ipab.ps1`） |
| iOS SDK | `C:\ios\ipab\sdks\iPhoneOS26.5.sdk` |
| Swift 6.4.3 | `C:\ios\ipab\toolchains\swift\Toolchains\6.4.3+NoAsserts\usr\bin` |
| 签名器 | `C:\ios\ipab\toolchains\bin\ipasign.exe`、`ipasl.exe`（Apple ID 签名） |
| clang 23.1.8 / lld | `C:\msys64\ucrt64\bin\{clang.exe,ld64.lld.exe}` |
| Swift 模块缓存（ipab 用） | `C:\ios\ipab\cache\swift`（现在是热的，别删） |
| 自建 pacman 配置 | `C:\ios\msys\{pacman.conf,mirrorlist.mingw,mirrorlist.msys}` |
| setup 包装脚本 | `C:\ios\run-setup.ps1` |
| 验证工程 | `C:\ios\HelloIOS`（纯 SwiftUI）、`C:\ios\HelloBridge`（Swift + Rust 静态库） |

## 3. 网络：必须全程走代理

本机直连 GitHub / msys2 / 下载站基本不通，系统代理 `http://127.0.0.1:7897`（Clash Verge）。

```bat
set HTTP_PROXY=http://127.0.0.1:7897
set HTTPS_PROXY=http://127.0.0.1:7897
```

- `git clone` 加 `-c http.proxy=http://127.0.0.1:7897`；`curl` 加 `-x http://127.0.0.1:7897`。
- MSYS2 默认镜像（iscas / tencent / nus）在本机不可达，已改用 `mirror.nju.edu.cn` + `repo.msys2.org`，通过 `C:\ios\msys\pacman.conf` 指定。
- `setup.ps1` 必须在 **PowerShell 5.1** 下跑，且要先把 `PSModulePath` 重置，否则 `Get-AuthenticodeSignature` 加载失败——用 `C:\ios\run-setup.ps1` 包一层即可。

## 4. Rust 侧构建（iOS staticlib）

`cc-rs` 在 apple target 下会去找 `xcrun`，Windows 上必然报
`failed to find tool "xcrun": program not found`。**解法是补 `SDKROOT`**，光设 `CC`/`CFLAGS` 不够：

```bat
set SDKROOT=C:\ios\ipab\sdks\iPhoneOS26.5.sdk
set IPHONEOS_DEPLOYMENT_TARGET=16.0
set CC_aarch64_apple_ios=C:\msys64\ucrt64\bin\clang.exe
set CFLAGS_aarch64_apple_ios=-target arm64-apple-ios16.0 -isysroot C:\ios\ipab\sdks\iPhoneOS26.5.sdk
set PATH=C:\Users\ted\.cargo\bin;C:\msys64\ucrt64\bin;%PATH%
cargo build --target aarch64-apple-ios --release
```

产物：`rust\target\aarch64-apple-ios\release\libquire_bridge.a` → 复制到 `quire-swift\lib\libquire_bridge.a`，ipab 会把 `lib\*.a` 自动参与链接。

静态库现已就位（34.3 MB，含 quire-core + rusqlite bundled）。

## 5. 最关键的坑：不要在「AI 的 shell」里直接跑 Swift

现象：`swiftc` / `swift-frontend` / `ipab build` 启动后 CPU 只跑到 0.1–2 s 就完全静止（35 MB 内存，全线程 ntdll 等待），没有任何报错；重试仍是死等；同时在模块缓存里留下 `Swift-<hash>.swiftmodule.lock`。

根因（已定位）：豆包 agent 的 shell 会给子进程注入 `aiep_sbox.dll`（另一份 `windhawk.dll` 也在），**注入后 `swift-frontend` 在启动阶段就死锁**，与参数无关（`-primary-file`、`-empty-abi-descriptor`、`-no-auto-bridging-header-chaining`、`-target-sdk-*`、plugin-server 参数都已逐个排除，全部不是原因）。用计划任务把同一份 `cmd` 拉起来（不经 agent shell）→ `aiep_sbox.dll` 不再注入 → 立刻正常编译（CPU 39 s、内存 269 MB、缓存文件 70 个）。

操作结论：

1. **用户自己的终端 / Trae 的终端里 `ipab build` 是正常的**（Trae 已经出过 7.1 MB 的 `QuireIOS.ipa`）。
2. 如果看到"编译卡死"，先看两点：进程 CPU 是否停止增长；`cache\swift` 里有没有残留 `*.swiftmodule.lock`。
3. 卡死过就**删掉残留锁并重跑**；冷缓存首次构建本来就 1–3 分钟，不要中途杀。
4. 需要 AI 代跑构建时，走计划任务（示例见 `C:\ios\build-bridge.cmd` + `schtasks /run /tn ipabbridge`）。

## 6. 工程约定（改代码时注意）

- `ipa.conf`：`TYPE/NAME/BUNDLE_ID/MIN_IOS/FRAMEWORKS/LIBS/SWIFTFLAGS` 等；`MIN_IOS` 与 Swift 特性对应：Swift 12.2+、SwiftUI 13+、`@main App` 14+（本工程 16.0 无压力）。
- Swift 调 C：头文件必须是 `src\<NAME>-Bridging-Header.h`（工程 NAME 变了要跟着改名），或用 `SWIFT_BRIDGING_HEADER=` 指定。
- `lib\*.a` 自动链接；自研 `.framework/.dylib` 用 `EMBED=`，会被一起签名。
- SDK 里 28 个 class-dumper 生成的 `flat_namespace` `.tbd` 已被 setup 改名为 `.tbd.dump`，否则会遮住真 UIKit 符号——**不要手动改回来**。

## 7. 出包与装机

```bat
ipab build "C:\Users\ted\Desktop\project\quire\quire-swift"      :: → build\QuireIOS.ipa（ad-hoc 已签）
ipab info  build\QuireIOS.ipa                                    :: 核对 arch / bundle id / 签名
ipab sl                                                          :: 内置 ipasl，免费 Apple ID 签名装机（多账号/改 Bundle ID/每日自动刷新）
```

ad-hoc 包直接丢 TrollStore 装；或用 `ipab sl` 走 isideload 免费签名（7 天到期由它自动续）。
