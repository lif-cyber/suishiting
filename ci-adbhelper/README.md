# ADB 助手（iOS 版）

用 iPhone 直接通过 Wi-Fi 连接安卓手机，做四件事：

1. **推送安装 APK**（从「文件」App 选包，流式安装，带进度）
2. **读取已安装应用**（第三方应用列表，可搜索、可本地改名）
3. **打开应用 / 看详情**（版本名、版本号、SDK、安装时间、APK 路径；支持强制停止、卸载）
4. **跑 ADB shell 命令**（内置常用命令快捷条）

不做图标（用首字母色块 + 内置应用名映射表代替），不做投屏、不做文件管理。

---

## 一、怎么跑起来

### 1. 打开工程

双击 `ADBHelper.xcodeproj`，Xcode 15 或更新版本。

### 2. 配置签名（必须改两处）

- 选中工程 → **Signing & Capabilities**
- `Team` 选你的 Apple ID（没有就 Xcode → Settings → Accounts 添加）
- 把 `Bundle Identifier` 改成一个别人没用过的，比如 `com.你的名字.adbhelper`

### 3. 装到手机

- 手机用数据线连 Mac
- 顶部设备选你的 iPhone → 点 ▶️ 运行
- 手机上：设置 → 通用 → VPN与设备管理 → 信任你的开发者证书
- 首次打开 App 会弹「允许访问本地网络」，点**允许**（不点连不上局域网）

### 4. 签名有效期

| 账号类型 | 有效期 | 说明 |
|---|---|---|
| 免费 Apple ID | **7 天** | 到期要重新运行一次 Xcode；同时最多 3 个 App |
| 付费开发者（¥688/年） | 1 年 | 想在手机上长期用就买这个 |

也可以把编译好的 `.app` 用 Sideloadly / AltStore 侧载，签名逻辑一样。

---

## 二、手机端准备（一次性）

App 走的是 ADB 的 **TCP 5555** 经典直连，所以要先让手机把 5555 端口打开：

1. 手机：设置 → 关于手机 → 连点「版本号」7 次，打开开发者选项
2. 开发者选项 → 打开「USB 调试」
3. **用数据线把手机连到一台电脑**，电脑上执行：

```bash
adb devices          # 确认能看到设备
adb tcpip 5555       # 让 adbd 监听 5555
```

4. 拔掉数据线。手机和 iPhone 连同一个 Wi-Fi
5. 查手机 IP：设置 → WLAN → 当前网络 → IP 地址
6. App 里填 IP，端口 5555，点连接
7. **手机上会弹「是否允许 USB 调试」，勾选「一律允许」并确定**

> 为什么必须先插一次电脑：Android 11 及以上默认关掉了 5555，只提供「无线调试 + 配对码」，而配对码走的是 TLS + SPAKE2 协议，本版本没实现（见「已知限制」）。
> 手机重启后 5555 会失效，需要重新插电脑执行一次 `adb tcpip 5555`。

---

## 三、使用提示

- **应用名认不出来**：内置了 100+ 常见应用的中文名映射（`ADB/AppNameMap.swift`）。没收录的显示包名，进详情页点「改个名字」，改完存在本机，下次直接显示。
- **安装大包**（几百 MB 以上）时别锁屏，iOS 会挂起进程；进度条走完前保持 App 在前台。
- 安装失败会直接回显设备端的原始报错，比如 `INSTALL_FAILED_VERSION_DOWNGRADE`、`INSTALL_FAILED_INSUFFICIENT_STORAGE`，照着查就行。
- 「命令」页是纯 `adb shell`，不是 `adb` 客户端命令，所以写 `pm list packages` 而不是 `adb shell pm list packages`。

---

## 四、代码结构

```
ADBHelper/
├── ADBHelperApp.swift          App 入口
├── AppModel.swift              全局状态：连接状态、应用列表、安装进度、终端记录
├── Models.swift                AppEntry / AppDetailInfo / TerminalLine
├── ADB/
│   ├── ADBWire.swift           24 字节帧头编解码、命令常量、CRC(简单求和)
│   ├── TCPClient.swift         BSD socket 封装：带超时的 connect、readExact、writeAll
│   ├── ADBKey.swift            RSA 2048 生成/Keychain 持久化、AUTH 签名、524 字节 adb 公钥结构
│   ├── ADBEngine.swift         握手 + 认证 + stream 多路复用 + 流控(OKAY) + 超时保护
│   ├── ADBCommands.swift       shell/exec、应用列表、详情、打开、停止、卸载、流式安装
│   └── AppNameMap.swift        常见包名 → 中文名
└── UI/
    ├── RootView.swift          三个页签
    ├── ConnectView.swift       IP/端口、连接状态、首次使用说明
    ├── AppsView.swift          应用列表、搜索、选 APK 安装、进度浮层
    ├── AppDetailView.swift     详情 + 打开/停止/卸载/改名
    └── TerminalView.swift      ADB 命令终端
```

### 协议实现要点（二次开发必看）

- **帧头**：`command | arg0 | arg1 | data_length | checksum | magic`，全小端，magic = command ^ 0xFFFFFFFF
- **认证**：设备发 `AUTH(1, token)` → 我们回 `AUTH(2, SHA1withRSA 签名)`；设备不认就发 `AUTH(3, 公钥)`，手机上点允许即可
- **公钥格式**：不是常见的 PEM，而是 adb 的 524 字节结构 `len | n0inv | n[64] | rr[64] | exponent`，再 base64 + `\0`。`n0inv` 是 `-1/n[0] mod 2^32`，`rr` 是 `R² mod n`（用连续翻倍 4096 次求，够快也够简单）
- **多路复用**：`OPEN(service)` → `OKAY`（拿 remoteId）→ `WRTE` → 每次收到数据必须回 `OKAY` 做流控 → `CLSE` 双向各发一次
- **服务名**：`shell:<命令>` 拿合并输出；`exec:<命令>` 是双向管道，安装 APK 靠把字节写进 `exec:cmd package install -S <字节数>` 的 stdin

---

## 五、已知限制

| 限制 | 原因 | 能不能解 |
|---|---|---|
| 不支持 Android 11+「无线调试配对码」 | 需要 TLS + SPAKE2（椭圆曲线共享密钥），iOS 上要自己桥 BoringSSL | 能，约 3–4 天工作量，二期做 |
| 不能 USB 插线直连安卓 | iOS 没有公开 USB Host API，ExternalAccessory 只认 MFi 设备 | 非越狱基本不可能 |
| 没有应用图标 | 要解析 Android 的二进制 resources.arsc + AXML | 能，暴力扫图 1–2 天，正规解析 1 周 |
| 后台不能持续跑 | iOS 会挂起后台 socket | 只能引导用户保持前台 |
| 只能装单个 `.apk` | `.xapk` / `.apks` 要走 install-create/write/commit 会话 | 能，2 天左右 |

---

## 六、下一步想加什么，从哪下手

- **加 Android 11 配对**：新写一个 `ADBPairing.swift`，在连接前先连配对端口（pairing code 那个随机端口）跑 SPAKE2 换证书，再连 5555 走 TLS 升级（会收到 `STLS` 包，代码里已预留提示）
- **加图标**：`ADBCommands.swift` 里加 `pullAPK(package:)`，把 APK 拉到临时目录，用 zip 解压取 `res/mipmap-*` 里最大的 png
- **加投屏**：推 scrcpy-server 到 `/data/local/tmp` → `app_process` 启动 → 读 H.264 流 → VideoToolbox 解码
- **加文件管理**：实现 ADB 的 sync 子协议（`STAT`/`LIST`/`SEND`/`RECV`），帧是 `sync` 命令 + 4 字节长度 + 数据

---

工程文件 `ADBHelper.xcodeproj/project.pbxproj` 由 `gen_project.py` 生成，以后加删源文件可以改脚本重跑，也可以直接在 Xcode 里拖文件。
