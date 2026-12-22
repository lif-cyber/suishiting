# APKBox · iOS 上的 APK 运行盒子

一个原生 SwiftUI 的 iOS App，用来在 iPhone / iPad 上**导入、解析、管理 APK**，并把它们交给虚拟机引擎启动。
界面为深色玻璃拟态风格：应用库网格、应用详情、运行环境设置、系统设置。

---

## 一、先说结论：iOS 上跑 APK 的真实情况

APK 是 Android 包格式，iOS 不能原生安装。能跑的只有三条路，GitHub 上对应三个成熟工程：

| 工程 | Star（2026-12） | 技术路线 | 能否跑 APK | 说明 |
|---|---|---|---|---|
| [utmapp/UTM](https://github.com/utmapp/UTM) | 37.4k | QEMU 全系统虚拟机（TCG 解释执行，可挂 JIT） | ✅ 自备 Android ARM64 镜像 | 最通用，自己配 CPU/内存/分辨率，慢但兼容性最好 |
| [Leviidev/Husk](https://github.com/Leviidev/Husk) | 3.8k | 直接把 DEX + .so 加载进 iOS 进程（原生翻译层），另带 QEMU 全系统模式 | ✅ 直接导入 APK/XAPK/APKM/APKS | 启动快（秒级进屏），兼容的是「受支持的应用」，不是全部 |
| [LiveContainer/LiveContainer](https://github.com/LiveContainer/LiveContainer) | 15.7k | iOS 容器 + 多开 + JIT 注入 | ❌ 跑的是 IPA | 但它解决了两件关键事：**免费签名下的 3 App 限制**、**给模拟器开 JIT** |
| [ish-app/ish](https://github.com/ish-app/ish) | 20.9k | x86 用户态 Linux 模拟 | ❌ | 只能跑命令行程序 |

**本项目 = UTM 的引擎位置 + Husk 的 APK 导入体验 + LiveContainer 的 JIT 思路。**

> 必须说清的一点：真正「跑起来」的那一层（QEMU 二进制 / DEX 翻译层 + Android 镜像）体量在几十万行 C/C++，不能靠一次对话生成。本工程已经把**除引擎以外的所有东西**做完并可编译安装，引擎按下面说明接入即可。

---

## 二、已实现的功能（不是占位图）

- **APK 真解析**：自己写的 ZIP 读取器（中央目录 + raw DEFLATE 解压）直接打开 `.apk`，再解析 **AndroidManifest 二进制 XML**，取出包名、versionName/versionCode、minSdk/targetSdk、权限列表、启动 Activity、ABI。
- **图标提取**：从 `res/mipmap-*` 里挑最大的 ic_launcher 图，落盘为应用图标（找不到时用首字母渐变占位）。
- **应用库**：网格布局、搜索、同包名升级覆盖、长按卸载、总占用统计。
- **应用详情**：包信息、权限流式标签、启动按钮、卸载确认。
- **运行环境**：vCPU / 内存 / 存储 / 分辨率调节并持久化，系统镜像导入与管理，能力开关（后台保活、定位、麦克风）。
- **JIT 探测**：真实尝试 `mmap` + `mprotect(PROT_EXEC)`，判断当前签名是否具备 JIT（决定性能是否可用）。
- **完全离线**，无网络权限、无统计 SDK。
- 支持深色 / 浅色 / 跟随系统；支持 .apk/.xapk 文件直接「用 APK 盒子打开」（已注册 UTI）。

## 三、目录结构

```
APKBox/
├── project.yml                     # XcodeGen 工程定义（唯一工程来源）
├── .github/workflows/build-ipa.yml  # 云端自动出未签名 IPA
└── APKBox/
    ├── APKBoxApp.swift             # 入口
    ├── Info.plist                  # 含 APK 的 UTI 注册、文件共享
    ├── Core/
    │   ├── ZipArchive.swift        # ZIP 读取 + raw DEFLATE 解压
    │   ├── BinaryXML.swift         # Android 二进制 XML（AXML）解析
    │   ├── APKParser.swift         # 元信息 / 图标 / ABI 提取
    │   ├── AppStore.swift          # 应用库、持久化、导入、启动
    │   ├── Models.swift            # APKInfo / VMProfile / EngineState
    │   └── Engine.swift            # AndroidRuntime 协议 + QEMU 占位 + JIT 探测
    ├── Theme/Theme.swift           # 玻璃卡片、渐变、按钮样式
    ├── Views/                      # 应用库 / 详情 / 运行环境 / 设置
    └── Resources/Assets.xcassets   # App 图标、AccentColor
```

## 四、怎么出 IPA

### 方式 A：GitHub Actions（不需要 Mac，推荐）

1. 新建仓库，把本目录全部推上去（含 `.github`）。
2. Actions 会自动跑 `Build unsigned IPA`，产物在 Artifacts：`APKBox-unsigned-ipa`。
3. 下载后用它签名安装：
   - **Sideloadly / AltStore / SideStore**：用你自己的 Apple ID 签（免费号 7 天有效，付费开发者 1 年）；
   - **TrollStore**：A12 以下且系统版本符合的机型可直接装；
   - 有企业证书就直接重签。

### 方式 B：本机 Mac

```bash
brew install xcodegen
cd APKBox
xcodegen generate
open APKBox.xcodeproj
# 选中 target → Signing & Capabilities → 填自己的 Team → 真机 Run
```

打未签名 IPA：

```bash
xcodebuild -project APKBox.xcodeproj -scheme APKBox -configuration Release \
  -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO build
mkdir -p Payload && cp -R build/Build/Products/Release-iphoneos/APKBox.app Payload/
zip -qr APKBox-unsigned.ipa Payload
```

> 工程用 XcodeGen 而不是提交 .xcodeproj，是为了避免手写 pbxproj 出错；`project.yml` 就是完整工程定义，一条命令生成。

## 五、接引擎（把「能管理」变成「能运行」）

`Core/Engine.swift` 里的协议已经把边界定好：

```swift
protocol AndroidRuntime {
    var name: String { get }
    func prepare(profile: VMProfile) async throws
    func launch(_ app: APKInfo) async throws
    func shutdown()
}
```

两条接入路线，二选一：

1. **QEMU 路线（兼容性最好）**
   - 拉 [utmapp/UTM](https://github.com/utmapp/UTM)，把 `sysroot-*` 下的 QEMU 静态库和 `UTMQemuSystem` 启动器编进 target；
   - `prepare()` 里加载 `Documents/Images/*.img`，按 `VMProfile` 设置 `-m / -smp / -device virtio-gpu`；
   - `launch()` 里通过内置 adb（或 virtio 串口）执行 `pm install`，再把 QEMU 的渲染视图挂到 `UIViewRepresentable`。
2. **Husk 路线（启动快）**
   - 参考 [Leviidev/Husk](https://github.com/Leviidev/Husk)：解出 APK 的 `classes.dex` 与 `lib/arm64-v8a/*.so`，用 ART 的精简实现 + JNI 桥在 iOS 进程内跑；
   - 优点：秒开、无需镜像；缺点：只覆盖受支持的应用子集。
3. 两条路线都建议配 **JIT**：用 SideStore 或 StikDebug 打开 JIT，否则 QEMU 只有解释执行，安卓开机要好几分钟。

## 六、已知限制（诚实版）

- 引擎未内置，当前点「启动应用」会提示「运行引擎尚未内置」，这是设计内的行为，不是 bug。
- 应用名如果写成资源引用（`@0x7f...`），会退化为包名末段（要显示真名需要解析 `resources.arsc`，后续可补）。
- 免费 Apple ID 签名 7 天过期，且最多 3 个 App、10 个 App ID（LiveContainer 可以绕过 App 数量限制）。
- 未签名 IPA 不能直接双击安装，必须过重签工具。

## 七、A 路线：QEMU 真实接入（1.1.0 新增）

这一版把「引擎接入层」全部写完了，不是占位：

| 模块 | 文件 | 干了什么 |
|---|---|---|
| 引擎加载 | `Core/QEMU/QEMULauncher.swift` | `dlopen` + `dlsym` 动态找 `qemu_main`，8MB 栈线程里跑；**不强链接**，缺引擎也能编译运行 |
| 命令行生成 | `Core/QEMU/QEMUConfig.swift` | 按 CPU/内存/镜像/ADB 端口生成 `qemu-system-aarch64` 完整 argv，App 里可实时查看 |
| ADB 客户端 | `Core/QEMU/ADBClient.swift` | 自己实现的 ADB 协议：CNXN / AUTH（RSA-2048 SHA1 签名）/ OPEN / WRTE / CLSE + crc32，`pm install -S` **流式装机** |
| 运行时 | `Core/QEMU/QEMURuntime.swift` | 开机 → 轮询 adbd → 安装 APK → `monkey` 拉起主界面，全流程日志 |
| 界面 | `Views/QEMUView.swift` | 引擎状态、启动、ADB 自检、命令行预览、传输进度、运行日志 |
| 落地手册 | `docs/QEMU-INTEGRATION.md` | 从 UTM release 抽 framework、符号导出处理、镜像转换、7 个常见坑 |
| 拉取脚本 | `scripts/fetch-qemu-sysroot.sh` | 自动下载 UTM 最新 IPA 并抽出 `QEMU.framework` |

装机链路（首次会弹「允许 USB 调试」）：

```
启动应用 → prepare(开机 + 等 adbd) → ADB CNXN/AUTH → exec:pm install -S <size>
        → 流式推送 APK → Success → monkey -p <pkg> -c LAUNCHER 1
```

**画面在 1.2.0 已经补上了**，见下一节。

## 八、画面与触摸（1.2.0 新增）

链路：`virtio-gpu scanout → C 桥 → Swift 拉帧 → Metal 纹理 → 全屏播放器`

| 模块 | 文件 | 干了什么 |
|---|---|---|
| C 桥 | `Bridge/apkbox_bridge.c/.h` | 实现 `DisplayChangeListener`（refresh/gfx_update/gfx_switch → 帧号自增），把 `DisplaySurface` 拆成稳定 ABI：`data/w/h/stride/seq/is_bgra`；16 位 r5g6b5 就地转 RGBA；触摸走 `qemu_input_queue_abs/btn` + `qemu_input_event_sync`，按键走 `qemu_input_event_send_key_number` |
| 帧模型 | `Core/Display/FrameBuffer.swift` | 帧结构 + 线程安全双缓冲 `FramePool`（按 sequence 去重） |
| Metal 渲染 | `Core/Display/AndroidRenderView.swift` | MTKView 子类；**着色器运行时编译**（不需要 .metal 文件）；aspect-fit 缩放；按 BGRA/RGBA 自动选纹理格式；FPS 统计；`guestPoint(from:)` 做触摸坐标换算 |
| 显示桥 | `Core/Display/QEMUDisplayBridge.swift` | `dlsym` 取 C 接口（找不到就降级为「无画面信号」）；60Hz 拉帧；返回/主页/多任务/音量/电源键码表 |
| 播放器 | `Views/AndroidScreenView.swift` | 全屏画面 + fps/分辨率角标 + 一键隐藏控件 + 常驻控制条 |

**为什么要这层 C 桥**：`DisplaySurface`、`DisplayChangeListener` 的字段布局随 QEMU 版本变化，Swift 按偏移读内存迟早炸。所以把碰结构体的活压在 C 里，Swift 只调 `apkbox_frame()` 这类稳定签名；没有 QEMU 头文件时这份 C 自动编译成桩，工程照样过编译。

打开真实现只需两步：`HEADER_SEARCH_PATHS` 指向 UTM sysroot 的 `include`，重新编译（细节见 `docs/QEMU-INTEGRATION.md` 第 7 节）。

## 九、版本

- 1.0.0：APK 解析、应用库、详情、运行环境、设置、JIT 探测、IPA 流水线。
- 1.1.0：QEMU 引擎动态加载、命令行生成、ADB 协议客户端与流式装机、引擎配置页、拉取脚本与集成文档。
- 1.2.0：显示层（C 桥 + Metal 渲染 + 帧池）、触摸与按键注入、全屏播放器、无信号降级。
