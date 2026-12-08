# 随身听 · SwiftUI 版（8.0.0）

按设计稿 20 屏重写的 SwiftUI 工程。结构照 Primuse 那套拆：

```
Sources/
  SSTDesign.swift   设计系统：动态色、玻璃、主色雾、WCAG 对比度、封面平均色
  SSTModel.swift    数据层：Song / Playlist / Library（单一曲库，Codable 持久化）
  SSTSources.swift  音源驱动：Source 枚举注册 + 统一 resolve + 体积换时长校验 + 封面缓存
  SSTPlayer.swift   播放核心：AVPlayer + 中断/路由/锁屏 + 队列持久化（与 UI 完全解耦）
  SSTViews.swift    首页、排行榜、我的音乐、搜索
  SSTViews2.swift   列表页（批量选择/长按菜单）、播放页（封面↔逐字歌词）、队列
  SSTViews3.swift   设置五组、本地、下载、足迹热力图、音源体检
  SSTApp.swift      @main、根容器、迷你条、悬浮玻璃 Tab
```

## 出 IPA

在 macOS 上：

```bash
./build.sh
```

产物 `out/Suishiting-8.0.0-unsigned.ipa`，用 SideStore / AltStore / Sideloadly 签名安装。

没有 Mac：把仓库推到 GitHub，Actions 里手动跑 `build-ipa`，产物在 artifacts 里下载。

## 已知边界

- 液态玻璃真正的 `glassEffect` API 在 iOS 26 SDK 才声明。本工程按 iOS 16 SDK 编译，
  玻璃走 `.ultraThinMaterial` + 边框高光；若用 Xcode 26 打开，可在 `Glass` 修饰器里
  换成 `.glassEffect(.regular, in:)`，其余代码不用动。
- 免登录取链沿用已验证后端（QQ: xunhuisi / 网易: meting / 酷我: anti.s / 酷狗: kugou api），
  取链后必须过「体积换算时长」校验，试听片段直接判失败。
- 锁屏/灵动岛走 `MPNowPlayingInfoCenter`；Live Activity 需要单独的 Widget Extension target。
