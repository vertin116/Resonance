# Resonance · 项目交接

## 2026-12-15 · 0.6.0 (13) 等待构建验证

- 当前没有 0.6.0 IPA。第 31 次运行未启动 macOS 构建。发布前检查的原始记录仅在本地保存。项目原创代码采用 MIT 许可证。
- 第 30 次 在 Intel 上完成 Debug 测试编译，63 项单测通过。6 项 UI 中 2 通过、3 失败、音效中心测试超时前刚开始。原始结果保存在 build/check30，部分实测材料见 dist/0.6.0。详见 [验证记录](TESTING.md) 和 [DSP 报告](DSP-0.6.0.md)。
- 本轮延长 DEBUG 首曲和校准时间轴，修正 SyncTests 最大值日志，保留断言。尚未用 Xcode 复测。Windows 工程检查、4 个脚本测试和扩展的 C 测试已通过。仅保存本轮改动，不对被拦截的任务反复重试。
- 在公开仓库 main 上运行 iOS 工作流。确认 63 项 XCTest、6 项 XCUITest、DSP_LIVE、SYNC_END 与 iPhoneOS Release。重点复查元数据匹配页可访问性快照超时。下载并核验 UI-screenshots 和 Resonance-unsigned，保留 run30 原始证据。完成 IPA-check.json、截图、录屏、构建日志与 SHA256SUMS.txt，更新对照指标和本页。真机、耳机输出、后台及锁屏仍待验证。

**0.6.0 (13) · 本地音效与信号链 · 0.5.1 用户反馈轻微歌词延迟，未确认消除。**

## 1. 项目目标

为 iPhone 开发原生、离线优先的本地音乐播放器「共鸣」。无需账号即可管理和播放本地音乐。联网补全默认关闭，用户确认后才保存候选。继续在现有工程上迭代，保护原始文件、旧版音乐库和用户编辑内容。

## 2. 技术架构

- **工程**　Swift 6 严格并发、SwiftUI、最低 iOS 18，iOS 26 视觉效果按可用性启用。Bundle ID 为 `dev.example.Resonance`。XcodeGen 以 `project.yml` 生成工程。
- **存储**　SwiftData V2 延续 V1 歌曲 UUID。应用支持目录的 `Music.store` 存索引和手动修改，`Media/<UUID>/` 存音频副本、封面、可选播放缓存及 `lyrics.json`。重扫复用原歌曲，保留收藏、歌单、历史和手动编辑。
- **播放**　应用持有唯一的 `PlaybackCoordinator`，统一驱动 AVPlayer、队列、音频会话与系统媒体控制。Ogg 优先系统解码，探测失败或时长不符时用 Xiph 生成 PCM 缓存，仍由同一播放器播放。歌词按真实媒体时间二分定位，逐字高亮区分真实时间和可关闭的视觉估算。
- **构建**　仓库 [vertin116/Resonance](https://github.com/vertin116/Resonance) 的 `main` 分支。新版 CI 仅在公开仓库使用标准运行器。上次使用 macOS 26、Xcode 26.6、iOS SDK 26.5。仅用免费额度，付费资源或证书申请需先征得用户同意。不得上传用户音乐、凭据或签名材料。

## 3. 已完成功能

- **音乐库**　文件选择器单首及批量导入、取消、去重、元数据与内嵌封面解析、搜索分类、收藏、歌单、编辑、重扫。已用自制样本测试 MP3、FLAC、WAV、AAC、M4A、ALAC、AIFF、Ogg Vorbis 和 Opus。
- **播放器**　迷你与全屏播放、封面与黑胶、动态背景、队列编辑、循环与随机、进度跳转、重启后暂停恢复。已接入后台播放、锁屏、控制中心、耳机指令、中断处理和 AirPlay 入口。
- **歌词**　TXT、LRC、Enhanced LRC、常用 TTML 和内嵌歌词。同名批量关联、粘贴、编辑、版本切换、偏移、导出、逐行与逐字同步、翻译及音译显示、点行跳转、滚动后恢复跟随。
- **可选联网**　LRCLIB 查歌词，MusicBrainz 查歌曲信息，Cover Art Archive 取封面。支持批量扫描、候选评分、预览、逐字段确认、取消和离线读取。0.4.1 增加多级歌词查找、中文清洗、版本降权、候选去重、试听和可选首次播放查找。原始标签保持不变。
- **0.4.2 双语**　保留手动、文件与系统翻译选择，按歌曲、版本、原文校验值与目标语言离线保存。音译仅读取文件。
- **0.5.0**　新增五种歌词主题、按行回退、重叠角色、长音和间奏。临时 Wi-Fi 网页、文件夹和 ZIP 共用导入流程。按内容去重，支持显式保留两份。提供 11 组预设及组合条件、多选、缓存管理、轻量及完整备份。
- **0.6.0**　沿用单 AVPlayer 和媒体时钟。新增可选 Tap、十段或参数 EQ、前级与软保护、ReplayGain 和响度扫描、实时分析、信号链、单源过渡及睡眠定时。见[使用说明](AUDIO-0.6.0.md)和[技术验证](ENGINE-0.6.0.md)。真正无缝播放与 Crossfade 暂缓。
- **0.5.1**　媒体时钟、跳转和滚动分离，单曲版本偏移、设备偏移、双点与逐行修订、诊断和 TTML 导出。入口为管理歌词 → 歌词同步校准。核心文件 Core/Lyrics/Calibration.swift、Features/Player/SyncPanel.swift、Tests/SyncTests.swift。
- **0.5.1 验证**　Actions 对 f922f59 通过 56 项 XCTest、5 项 XCUITest、4 项脚本及 Release。模拟器 32 次选行平均迟到 8.45 ms，最大 15.61 ms。见[精度报告](SYNC-0.5.1.md)。真实演唱偏差未确认。
- **0.5.0 验证**　GitHub Actions 通过 52 项 XCTest、4 项 XCUITest、4 项脚本测试及 iPhoneOS Release 构建。保留 62 张模拟器截图和原始运行录屏。见[设备清单](DEVICE-0.5.0.md)。
- **0.4.2 验证**　Actions #17 对 275a397 通过 45 项 XCTest、3 项 XCUITest、4 项脚本测试及 Release。真实语言识别和 LRCLIB 探测通过。翻译 UI 使用受控译文，系统翻译未实测。
- **0.4.1 验证**　源码 8c404d9 的 Actions #15 通过 39 项 XCTest、2 项 XCUITest、4 项脚本测试和 Release 构建。iPhone 17 Pro Max 模拟器（iOS 26.5）真实 LRCLIB 查询两首分别得到 20、2 条可解析记录，均为去重前数量。界面测试使用受控响应。
- **上一版基线**　源码 a2aac3f 的 Actions #14 通过 33 项 XCTest、2 项 XCUITest、4 项脚本测试及 Release 构建。模拟器为 iPhone 17 Pro Max、iOS 26.5，已验证 Ogg 备用播放时钟。保留 35 张截图和运行录屏。

## 4. 关键文件位置

以下路径相对项目根目录。源码路径从 `Resonance/` 开始。

| 修改范围 | 入口 |
| --- | --- |
| 动态歌词 | `Core/Lyrics/Karaoke.swift`、`Features/Player/KaraokeStyle.swift`、`Features/Player/LyricsStage.swift` |
| 局域网与归档 | `Services/LocalTransfer.swift`、`Resources/Transfer.html`、`Services/Packages.swift`、`Services/LibraryArchive.swift` |
| 管理 | `Features/Library/SmartLibrary.swift`、`Features/Settings/` 下的 TransferView、SpaceView、BackupView |
| 应用组装与导航 | `App/ResonanceApp.swift`、`App/RootView.swift` |
| 模型、迁移与持久化 | `Models/Library.swift`、`Models/TagProfile.swift`、`Repositories/LibraryRepository.swift`、`Repositories/MetadataChanges.swift` |
| 导入、标签与封面 | `Services/ImportService.swift`、`Features/Library/ImportModel.swift`、`Core/Metadata/`、`Shared/Components/Cover.swift` |
| 播放与系统控制 | `Services/PlaybackCoordinator.swift`、`Core/Audio/` 下的 `AudioPlaybackEngine.swift`、`SystemPlayback.swift`、`MusicQueue.swift`、`OggPlayback.swift` |
| 歌词与播放界面 | `Core/Lyrics/`、`Services/LyricTranslation.swift`、`Repositories/LyricsRepository.swift`、`Features/Player/`、`Features/Library/LyricsManager.swift` |
| 在线匹配及设置 | `Services/LyricSearch.swift`、`Services/Discovery.swift`、`Features/Library/MatchView.swift`、`Features/Settings/DiscoverySettings.swift` |

- **根目录工程与验证**　`project.yml`、`Config/Info.plist`、`.github/workflows/ios.yml`、`scripts/ci.sh`、`Tests/`、`UITests/`。按需查阅[构建](BUILD.md)、[测试](TESTING.md)、[架构](ARCHITECTURE.md)、[设计](DESIGN.md)和[调研](RESEARCH.md)。
- **目标交付（未完成）**　`dist/0.6.0/Resonance-0.6.0-unsigned.ipa`。完成后同目录应有 `screenshots/`、`recordings/`、`Tests.txt`、`build.log`、`IPA-check.json`、`SHA256SUMS.txt` 和许可说明。历史包保留在 `dist/`，不要覆盖。

## 5. 当前问题

- **真机验证缺口**　用户曾在 0.3.0 验证后台、锁屏播放、切歌、飞行模式、蓝牙、耳机断开和来电中断。0.4.0 初测反馈为两首歌曲搜不到歌词。Windows 实测第一首原始查询为空，改为正确歌名、歌手后有 20 条，第二首仅按歌名有 2 条。详见[检索实测](RESEARCH.md)。旧版锁屏标题、歌手、封面及黑胶暂停问题已有代码修复，仍待复测。旧 Ogg 样本实测约 254.14 秒，未确认显示 332 秒的截图对应同一文件和播放记录。
- **联网验证缺口**　Windows 公共接口探测成功过，也遇到 503、404 和 TLS 失败。模拟器搜索、候选及超时界面使用受控响应。真机网络和本地音频对齐、文件授权、旧库覆盖升级、长期播放和资源消耗待验证。
- **功能边界**　TTML 只支持常用子集，不解析加密歌词。译文可从文件、手动修订或者 Apple 设备端翻译获取。音译依赖输入文件。导出标准 LRC 会丢失逐字及部分角色数据，需保真时导出原文。未确认的批量候选只在当前进程中保留。Ogg 备用解码会增加存储占用。

## 6. 下一个任务

0.4.1 真机《远航星的告别》英文歌词成功。下一步先按[音频真机清单](DEVICE-0.6.0.md)对比启用前后歌词、后台和输出路由。再按 0.5.0 清单验证旧库升级、真实局域网、系统翻译和独立备份。恢复切换成功后保留旧库，会占用额外空间，存储页只统计活动库。不要直接降级。沿用原签名和标识，签署三个内嵌框架及主程序，覆盖升级，不卸载。未签名 IPA 不能直接安装。

按[专项清单](TESTING.md)先验证两首歌、错误标签、候选试听和离线保存，再查覆盖升级、锁屏与 Ogg。记录机型、iOS、三个查询字段、报错和时长。优先修复数据丢失、崩溃或播放中断。保留严格并发检查与现有断言。仅有 LRCLIB 一个上线歌词源，新增来源须独立核实授权和可用性。
