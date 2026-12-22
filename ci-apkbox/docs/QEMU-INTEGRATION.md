# 把 QEMU 引擎接进 APKBox（A 路线落地手册）

目标：APKBox 从「能管理 APK」变成「能真的在 iPhone 上跑 APK」。
本文是按 utmapp/UTM 的路子写的实操步骤，每一步都有验收标准。

---

## 0. 先确认硬件与签名

| 项目 | 要求 |
|---|---|
| 设备 | A12 及以上（iPhone XS 之后），iOS 16+ |
| 签名 | 必须能开 **JIT**，否则 TCG 只能解释执行，开机十几分钟。推荐 SideStore / StikDebug |
| 内存 | iOS 单 App 上限约 3GB（机型不同），`memoryMB` 别超 3072 |
| 体积 | QEMU.framework ≈ 60–150MB，App 总量会明显变大 |

验收：`RuntimeRegistry.shared.hasJIT == true`（App 里「运行环境」页会显示 JIT 可用）。

---

## 1. 拿到 QEMU.framework

```bash
./scripts/fetch-qemu-sysroot.sh
```

脚本会从 UTM 最新 release 的 IPA 里抽 `QEMU.framework` 放到 `Frameworks/`，顺带拷 `QEMU_EFI.fd`。
如果 API 限流或抽不到，用源码构建：

```bash
git clone --depth 1 https://github.com/utmapp/UTM
cd UTM
./scripts/build_utm.sh       # 产出 sysroot-ios-arm64/Frameworks/QEMU.framework
```

---

## 2. 符号导出（决定能不能启动）

APKBox 侧用 `dlopen` + `dlsym` 找入口，候选名：`qemu_main` / `_qemu_main` / `qemu_init`。

```bash
nm -gU Frameworks/QEMU.framework/QEMU | grep -E "qemu_main|qemu_init"
```

- **有 `qemu_main`** → 直接可用。
- **只有 `qemu_init` + `qemu_main_loop`** → 在工程里加一个 C 桥接文件（需要 QEMU 头文件目录）：

```c
// APKBox/Bridge/qemu_bridge.c
#include <stdlib.h>
extern void qemu_init(int argc, char **argv, char **envp);
extern int qemu_main_loop(void);
extern void qemu_cleanup(int);

int apkbox_qemu_main(int argc, char **argv) {
    qemu_init(argc, argv, environ);
    int rc = qemu_main_loop();
    qemu_cleanup(rc);
    return rc;
}
```

然后在 `QEMUEngine.entrySymbols` 里把 `apkbox_qemu_main` 加到第一位。

验收：App 里「引擎状态」从「引擎缺失」变成「引擎已就位」。

---

## 3. Xcode 工程设置

1. 把 `Frameworks/QEMU.framework` 拖进 target（**Embed & Sign**）。
2. `QEMU_EFI.fd` 放 `APKBox/Resources/`，确认在 Copy Bundle Resources 里（代码用 `Bundle.main.path(forResource:"QEMU_EFI", ofType:"fd")` 找）。
3. 关掉 bitcode（已废弃），`Build Settings → Other Linker Flags` 一般无需改动。
4. 如需 QEMU 的 C 头文件：`HEADER_SEARCH_PATHS` 指向 UTM 的 `sysroot-*/include`。

---

## 4. 准备 Android 镜像（raw 格式）

QEMU 这边是 `virt` 机器 + UEFI 启动，需要一个 aarch64 的 Android 镜像：

```bash
# 以 LineageOS 通用 aarch64 镜像为例，把 qcow2 转成 raw（QEMU on iOS 用 raw 更稳）
qemu-img convert -O raw lineage-21-aarch64.qcow2 android.img
```

把 `android.img` 通过「文件」App 拷进 APKBox 的 `Documents/Images/`（App 里「运行环境 → 导入镜像」就是干这个）。

首次开机记得在 Android 里：
1. 打开开发者选项 → **USB 调试**；
2. 允许 APKBox 的调试授权（屏幕上会弹一次「允许 USB 调试吗」）。

验收：App 里「ADB 自检」返回 `已连接 · <机型> · SDK <版本>`。

---

## 5. 生成的命令行长什么样

App 里「QEMU 引擎 → 启动命令行」能实时看到，核心参数：

```
qemu-system-aarch64 \
  -M virt,highmem=on -cpu max -smp 4 -m 3072 \
  -drive if=pflash,format=raw,unit=0,readonly=on,file=QEMU_EFI.fd \
  -drive file=android.img,if=none,id=hd0,format=raw,cache=writeback \
  -device virtio-blk-pci,drive=hd0 \
  -device virtio-gpu-pci -device usb-kbd -device usb-tablet -display none \
  -nic user,model=virtio-net-pci,hostfwd=tcp::5555-:5555 \
  -accel tcg,thread=multi,tb-size=2048
```

`hostfwd=tcp::5555-:5555` 是关键：它把 Mac/iOS 侧的 5555 指到 guest 的 adbd，APKBox 的 `ADBClient` 就靠这条通道装机。

---

## 6. 装机链路（已经写完的部分）

```
点「启动应用」
  → QEMURuntime.prepare()     启动虚拟机，轮询 adbd
  → ADBClient.handshake()     CNXN → AUTH(SHA1 签名) → CNXN
  → ADBClient.install()       OPEN exec:pm install -S <size> → 流式 WRTE
  → shell:monkey -p <pkg> -c android.intent.category.LAUNCHER 1
```

首次连接设备不认我们的 RSA 公钥，会自动发公钥并在 Android 屏幕上弹授权框，点「允许」即可，之后永久记住。

---

## 7. 画面与触摸（1.2.0 已实现）

`-display none` 只是让 QEMU 不自己开窗口，画面由我们自己接管：

```
QEMU virtio-gpu scanout
   → Bridge/apkbox_bridge.c   （DisplayChangeListener 回调，碰结构体的活全在 C 里）
   → apkbox_frame()           （稳定 ABI：data / w / h / stride / seq / is_bgra）
   → QEMUDisplayBridge.swift  （dlsym 取函数，60Hz 拉帧，拷贝一份防撕裂）
   → AndroidRenderView.swift  （Metal 纹理上传 + aspect-fit 显示）
   → AndroidScreenView.swift  （全屏播放器 + 触摸换算 + 三大金刚键）
```

### 7.1 让 C 桥切到真实现

工程里 `apkbox_bridge.c` 默认编译成「桩」（全部返回 -1），要打开真实现：

1. Xcode → target → Build Settings → `HEADER_SEARCH_PATHS`
   加入 UTM sysroot 的头文件目录，例如
   `$(SRCROOT)/qemu-sysroot/include`（UTM 构建产物在 `sysroot-ios-arm64/include`）；
2. 确保能 `#include "ui/console.h"`、`"ui/input.h"`；
3. 重新编译，`apkbox_bridge.c` 会自动走 `APKBOX_QEMU_REAL` 分支。

验收：进「运行环境 → 引擎设置 → 启动虚拟机」后点运行应用，播放器里出现 Android 桌面，左上角 fps 有数字。

### 7.2 触摸与按键

- 触摸：`touchesBegan/Moved/Ended` → `guestPoint(from:)` 换算成 guest 像素 → `qemu_input_queue_abs(X/Y)` + `qemu_input_queue_btn(LEFT)` + `qemu_input_event_sync()`。
- 按键：`qemu_input_event_send_key_number()`，linux keycode：BACK=158 / HOME=102 / APP_SWITCH=580 / POWER=116 / VOLUME±=115/114。

### 7.3 已知限制

- **只做了单点触摸**：双指缩放、长按拖拽这类多点手势还没接（要扩成多 `InputMultiTouch` 队列）。
- **画面格式**：32 位直接过；16 位（r5g6b5）在 C 里就地转成 RGBA，已处理。
- **帧拷贝**：每帧 `Data(bytes:count:)` 拷贝一次，1179×2556 约 12MB/帧、60fps 时带宽吃紧；后续可改成 CVPixelBuffer/IOSurface 零拷贝。
- 分辨率切换后会重建纹理，其余情况复用。

---

## 8. 常见坑

| 现象 | 原因 | 处理 |
|---|---|---|
| 「引擎缺失」 | framework 没 Embed，或路径不是 `Frameworks/QEMU.framework/QEMU` | 检查 `.app/Frameworks/` 里有没有 |
| 启动就闪退 | 内存超限被 Jetsam 杀 | `memoryMB` 降到 2048 再试 |
| 一直「等待 adbd」 | 镜像里 adbd 没开 / 网络没配 | Android 里开 USB 调试；确认参数里有 hostfwd |
| ADB 认证被拒 | 没在屏幕上点允许 | 点「允许 USB 调试」，重试 |
| 安装 Success 但打不开 | `monkey` 找不到 Launcher Activity | 详情页看「启动 Activity」是否正确 |
| 卡到无法使用 | 无 JIT | 用 SideStore / StikDebug 打开 JIT |
