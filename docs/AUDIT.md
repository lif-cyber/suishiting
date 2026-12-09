# 随身听 iOS · 全面体检清单

> 体检时间：2026-12-09
> 方法：先扫代码取证（grep 定量），再拿 GitHub 上的成熟项目逐项对照。
> 分级：**P0** 会直接影响使用 / **P1** 明显影响体验 / **P2** 欠债，放着会变贵

---

## 复检：本轮已修（2026-12-09 12:30）

| 原编号 | 状态 | 做法 |
|---|---|---|
| L1 真逐字 | ✅ | 接 AMLL TTML 词库（`api.amll.dev/v1/lyrics/search` + `/get`），解析 `<p>`/`<span>` 得到字级时间；拿不到才退化成行内均分 |
| L2 LRC offset | ✅ | 解析 `[offset:±ms]` 并整体平移时间轴 |
| L3 歌词缓存无上限 | ✅ | 改成 LRU，上限 40 首 |
| U1/U2 播放页转场 | ✅ | 去掉 fullScreenCover，改 overlay + `scale(0.92, anchor:.bottom)` + 淡入弹簧 |
| U3 Tab 硬切 | ✅ | 内容加 `.transition(.opacity)` + 0.18s easeInOut |
| S6 图片无缓存 | ✅ | `URLCache` 内存 64MB / 磁盘 512MB |
| S7 榜单无缓存 | ✅ | `Charts` 加 10 分钟 TTL 缓存 + 锁 |

**本轮改动引入的新风险（复检发现）**

| 编号 | 问题 | 处理 |
|---|---|---|
| N1 | 播放页改成 overlay 后，底部胶囊会压在播放页上 | ✅ 已修：`showPlayer` 时隐藏 DockBar |
| N2 | AMLL 查询让首句歌词晚 0.2~0.8s 出现 | 待办：可先渲染 LRC 再无缝替换成逐字 |
| N3 | TTML 按「歌名+歌手」匹配，同名翻唱可能拿错词 | 待办：接入 `qqMusicIds` / `isrcs` 精确匹配 |
| N4 | 播放页整页 DragGesture 与歌词 ScrollView 手势竞争 | 待观察：实测下拉是否还灵敏 |
| N5 | 逐字强依赖第三方 API | 已有降级链，但如果它整站挂掉，逐字会全部退回行内均分 |

**仍未做（按优先级）**：搜索分页/取消/并发上限（S1/S2/S3）、失败负缓存（S4）、AVQueuePlayer 预载（P1）、离线缓存、单元测试（E1）、日志落盘（E2）、**PAT revoke（E4）**。

---

## 一、歌词

| # | 问题 | 级别 | 取证 / 根因 |
|---|---|---|---|
| L1 | **不是真逐字**，是按行时长 ÷ 字数均分 | P0 | `MusicEngine.progressInLine()` 注释已写明；QQ/网易 yrc 实测取不到（`yrc` 字段为空） |
| L2 | **忽略 LRC 的 `[offset:]` 标签** | P0 | `grep offset Sources/Direct/Lyrics.swift` → 0 结果。整首歌会整体偏早/偏晚，且用户无法校正 |
| L3 | 歌词缓存无上限 | P1 | `Lyrics.cache[song.dedupeKey] = lines`，只写不清，长时间使用内存只增 |
| L4 | 没有翻译 / 音译 | P2 | 网易接口本来带 `tlyric`，我们没取 |
| L5 | 点击某句 seek 后，高亮要等下一个 0.25s tick 才跳 | P2 | `seek()` 不主动刷新 `lineIndex` |
| L6 | 没有「歌词偏移校准」入口 | P2 | 网页版有 offset 调整，iOS 没有 |
| L7 | 本地 `.lrc` 只在导入时挂载，后期补进来的不会自动匹配 | P2 | `LocalImport.add()` 一次性判断 |
| L8 | 歌词与歌曲匹配可能错版本 | P1 | 兜底按「歌名 歌手」重搜，同名翻唱会拿到别人的词 |

## 二、音源与网络

| # | 问题 | 级别 | 取证 / 根因 |
|---|---|---|---|
| S1 | 搜索**没有分页**，`rn=40` 写死 | P1 | `KuwoClient.search` 里 URL 硬编码；再往下翻不了 |
| S2 | 搜索**不可取消**，连打三个词会有三次请求同时跑 | P1 | 无 `Task` 持有与 cancel |
| S3 | 混播 **8 角度 × 5 源 ≈ 40 个请求同时打** | P1 | `withTaskGroup` 无并发上限，容易被限流、耗流量 |
| S4 | **失败无负缓存**：某首歌取址失败，下次播放还从头重试整条链 | P1 | `resolve()` 每次重走 本源→聚合站→咪咕→酷我 |
| S5 | 无「音源优先级 / 权重」配置，只有开关 | P2 | `Prefs.enabledSources` 只有布尔 |
| S6 | 所有封面走 `AsyncImage`，**没有内存缓存** | P1 | `grep -r "URLCache\|NSCache" Sources/` → 0 结果 |
| S7 | 榜单数据**每次进入都重新请求**，只缓存了封面 | P1 | `Charts` 里只有 `coverCache`，无 `songsCache` + TTL |
| S8 | 热更新配置只能描述「类 REST」，签名/加密接口无解 | P2 | 已知设计边界 |

## 三、交互与转场

| # | 问题 | 级别 | 取证 |
|---|---|---|---|
| U1 | **全项目 0 处自定义转场**：`matchedGeometryEffect` / `contentTransition` / `navigationTransition` 全部 0 次命中 | P0 | 三处 grep 均为 0 |
| U2 | 播放页是 `fullScreenCover` 默认上滑，**不是从迷你条放大** | P0 | Apple Music 的观感差距主要来自这里 |
| U3 | 三个 Tab 切换是硬切，无淡入/位移过渡 | P1 | `RootView.content` 直接 switch |
| U4 | 收藏点击只有图标变色，**无触感、无缩放反馈** | P2 | `toggleFavorite` 直接调用 |
| U5 | 加载态样式不统一（有的 `ProgressView`，有的纯文字） | P2 | 全项目混用 |
| U6 | 设置浮层每次打开都重建探测状态 | P2 | `@State probe` 随 sheet 重建 |
| U7 | 播放页整页下拉手势与系统 `fullScreenCover` 手势可能打架 | P1 | 自定义 `DragGesture` 覆盖全屏 |

## 四、播放内核

| # | 问题 | 级别 | 说明 |
|---|---|---|---|
| P1 | 单 `AVPlayer` + `replaceCurrentItem`，换歌必断 | P1 | 换 `AVQueuePlayer` 预载可做到接近无缝 |
| P2 | 无离线/缓存播放 | P1 | 弱网下基本不可用 |
| P3 | 无失败重试策略（只跳下一首） | P1 | 已加手动重试按钮，但没有「退避重试 N 次」 |
| P4 | 无播放速度持久化以外的音效能力 | P2 | 无 EQ（在线流也做不了） |
| P5 | 实时活动 0.9s 更新一次，可能撞系统预算 | P2 | 长时间播放大屏卡片可能被系统降频 |

## 五、工程与运维

| # | 问题 | 级别 | 说明 |
|---|---|---|---|
| E1 | **零单元测试**，语法体检 ≠ 编译 | P0 | 每次靠 CI 3~4 分钟才发现编译错误 |
| E2 | 无崩溃上报、无日志落盘 | P1 | 用户说「闪退了」，只能靠猜（今天那个字典并发就是这么找的） |
| E3 | 免费签名 7 天到期 | P1 | 机制问题，非代码 |
| E4 | PAT 明文在对话里 | P0 | 必须 revoke |
| E5 | 无 CI 缓存，每次 `brew install xcodegen` | P2 | 构建慢 |

---

## 六、对照方案（GitHub 上的成熟做法）

### 1. 逐字歌词 → **AMLL TTML DB（已实测可用）**

- 项目：`amll-dev/applemusic-like-lyrics`（2.2k★）
- 配套：`amll-dev/amll-ttml-db`（社区逐字词库）+ `amll-dev/amll-ttml-api`
- **实测结果**（刚刚跑通）：
  - `GET https://api.amll.dev/v1/lyrics/search?musicName=晴天&artistName=周杰伦` → 200，返回 TTML 条目
  - `GET https://api.amll.dev/v1/lyrics/get?id=7192686136682066` → 200，29KB TTML
  - TTML 结构：`<p begin end>` 段落 + `<span begin end>字</span>` 字级时间，晴天共 **62 段 / 494 个字级 span**
- 它还带 `qqMusicIds` / `ncmMusicIds` / `appleMusicIds` / `spotifyIds` / `isrcs`，可以精确匹配而不是靠歌名撞
- **落地方式**：先用 `musicName+artistName` 搜 → 取 `lyrics` → 解析 `<p>/<span>` → 得 `[(字, 起, 止)]`；拿不到再退回 LRC。这才是真逐字

### 2. 音源架构 → **MusicFree 的插件协议**

- 项目：`maotoumao/MusicFree`（AGPL）
- 核心思想：**播放器本身不含任何音源**，全部通过插件；插件只实现 `search` / `getMediaSource` / `getLyric`，**分页、缓存、并发全部由主程序管**
- 对我们的启示（不用换语言也能抄）：
  - 我们现在是「源逻辑散在各 Client 里」→ 应该抽 `MusicSource` 协议：`search(q,page)` / `resolve(song)` / `lyric(song)`，远程 JSON 源、内置源、将来的 JS 源都实现它
  - **分页、缓存、并发上限、失败退避**统一由 `SourceRegistry` 负责，源自己不管
  - 这正好补上 S1/S3/S4

### 3. 转场动画 → 系统原生两件套

- iOS 18+：`.navigationTransition(.zoom(sourceID:in:))` + `.matchedTransitionSource(id:in:)`，**迷你播放条 → 全屏播放页**就是官方支持的那个放大转场，跟 Apple Music 一致
- iOS 17 兜底：`matchedGeometryEffect` 手写
- Tab 切换：`contentTransition(.opacity)` + `.animation(.smooth)`，或给每个 tab 内容加 `.transition(.opacity)`

### 4. 图片缓存 → `Nuke` 或 `Kingfisher`

- 现在 `AsyncImage` 无内存缓存，榜单页 14 张封面每次进都重下
- `kean/Nuke`（Swift，轻量）或 `onevcat/Kingfisher`，都能给 `URLCache` + 内存 LRU

### 5. 音频 → `AVQueuePlayer` 或 `tanhakabir/SwiftAudioPlayer`

- 只换 `AVQueuePlayer` 就能拿到预载/无缝；要流式缓存再上 SwiftAudioPlayer

---

## 七、建议的三轮路线

**第一轮（P0，直接改善观感）**
1. AMLL TTML 逐字接入（L1）
2. LRC `[offset:]` 解析 + 手动校准（L2）
3. 播放页 zoom 转场 + Tab 淡入（U1/U2/U3）
4. PAT revoke、加最小单元测试（E4/E1）

**第二轮（P1，稳住可用性）**
5. `MusicSource` 协议重构 + 分页/并发上限/失败负缓存（S1/S3/S4）
6. 图片 + 榜单缓存（S6/S7）
7. 歌词缓存 LRU、翻译歌词（L3/L4）
8. `AVQueuePlayer` 预载（P1）

**第三轮（P2，长期）**
9. 离线缓存（带策略：仅 Wi-Fi、上限 500MB）
10. 日志落盘 + 崩溃上报
11. 音源权重配置、JS 插件引擎
