# Resonance 0.8.0 alpha.1 · Phase 1

**已产出真机候选包，等待验收。停止扩展开发。** 旧版 0.7.1 (15) 的初步试用未发现异常，旧版交接中关于暂停和下一任务的说明已由本节取代。

## 实现和验证

唯一开发目录为 E:/Resonance/public-repo。独立公开仓库 main 的 6241b37、3521ab3 将版本推进到 0.8.0 (16)。保留 iOS 18、原应用标识、三个框架、SwiftData V2 和备份结构。没有新增签名权限。默认离线。

- 设置 → 音乐库资源管理。复用 ImportModel、MetadataScanner、BatchSearch、Discovery 和 LyricsPipeline。新增 ResourceMatch 和 ResourceJournal。支持文件名和多歌手查询、本地歌词及图片关联、旧库重扫、覆盖统计、单独授权、选曲、暂停恢复、候选预览、拒绝与自动保存撤销。
- [第 16 次运行](https://github.com/vertin116/Resonance/actions/runs/50483052910) 通过 82 项单测后由新提交取代。[第 17 次运行](https://github.com/vertin116/Resonance/actions/runs/50483900783) 在 3521ab3 完整通过 8 项脚本、85 项 XCTest、8 项 XCUITest，零跳过，未签名 Release 成功。八种合成容器均读到图片及两行时间轴歌词。测试库截图 Batch.png 显示 6 首、真实封面 5 首、歌词 2 首、真实逐字 1 首。
- Windows 查询牵丝戏和孤勇者等案例，LRCLIB 有同名异唱，MusicBrainz 发生过 503，牵丝戏对应发行的 CAA 前图返回 404。没有采集用户音频。新增歌词平台、商业封面再分发及未经核实的缓存用途暂缓。
- 交付目录 E:/Resonance/dist/0.8.0-alpha.1。Resonance-0.8.0-alpha.1-unsigned.ipa 共 3816225 字节，SHA-256 为 0d7a01a69db6708965bccdf4d9d6147ea3aaa52e832e71116194f1e67aa8684a。三份 Actions 归档摘要及 CRC 已验证，主程序与框架 arm64 且未签名。另含原始日志、结果摘要、89 张截图及约 23 分 51 秒模拟器录屏。

## 下一步

先完成[真机清单](DEVICE-0.8.0-alpha.1.md)。备份并校验后沿用原签名覆盖安装，切勿卸载。优先检查旧库与手动资源保护、真实网络下的误配、切换网络与重启、播放中的批量操作。1000 首短 WAV 扫描约 107 毫秒，导入 3.987 秒，较 0.7.1 的 2.955 秒慢约 35%，需同机多轮比较。候选内容不跨重启保存，评分阈值尚缺大规模真实曲库校准。真机反馈前不启动下一阶段 UI 工作。

详见 [元数据审计](METADATA-0.8.0.md)、[资源引擎](RESOURCE-ENGINE-0.8.0.md)、[来源与实测](PROVIDERS-0.8.0.md)、[性能和验证范围](PERFORMANCE-0.8.0.md)。

## 上一版交接（历史记录）

# Resonance（共鸣）· 0.7.1 (15) 项目交接

## 1. 项目目标

开发无需账号、离线优先的原生 iPhone 本地音乐播放器。联网补全默认关闭。当前版本重点是大批量导入、资源占用、导航与队列操作、中文歌词匹配。**CI 已通过，待真机验收。暂停新功能开发。**

## 2. 技术架构

- **工程**　Swift 6 严格并发、SwiftUI、SwiftData、XcodeGen。最低 iOS 18，iOS 26 按可用性启用 Liquid Glass 和持续处理任务。Bundle ID 固定为 `dev.example.Resonance`。
- **数据**　沿用 SwiftData V2。`Music.store` 存索引，`Media/<UUID>/` 存音频副本、封面、歌词与译文。升级、重扫和清缓存必须保留原始文件、歌曲 UUID、收藏、歌单、历史、用户编辑、校准和音效配置。
- **导入**　`ImportModel` 调度 2–3 个并发任务，内存紧张时降至 1 个。流式复制并计算 SHA-256，主执行器每批最多提交 16 项。`ImportTask.json` 记录恢复进度，联网补全在本地提交后执行。
- **播放**　唯一的 `PlaybackCoordinator` 管理 AVPlayer、队列、系统媒体控制与音频 Tap。Ogg Vorbis 和 Opus 必要时由 Xiph 解码为 PCM 缓存。歌词跟随媒体时钟，真实逐字时间与视觉估算分开标注。

## 3. 已完成功能

- **音乐库**　文件、文件夹、ZIP 和 Wi-Fi 传歌，去重、暂停、恢复、失败重试和报告。支持本地搜索、标签编辑、收藏、播放历史、普通与智能歌单、存储分类、备份恢复。
- **播放与界面**　四个 Tab 切换回根页，迷你播放器独立占位。支持封面、黑胶、沉浸歌词、频谱、主题、后台播放、锁屏控制和 AirPlay。队列支持顺序、列表循环、单曲循环、随机，以及重复条目、拖拽、移除、清空待播和重启恢复。
- **音效**　十段 EQ、参数 EQ、前级、软保护、ReplayGain 扫描、实时分析、信号链和睡眠定时。
- **歌词与补全**　支持内嵌歌词、TXT、LRC、增强 LRC 和部分 TTML，提供版本管理、双点校准、简繁显示、双语和已有音译。支持多级检索、试听、按选曲批量补全和可选精确匹配自动保存。Apple 译文按歌曲、版本、原文校验值和目标语言缓存。可选用 MusicBrainz 和 Cover Art Archive 补全标签与封面。

[Actions #15](https://github.com/vertin116/Resonance/actions/runs/50445504463) 对 `ee5e467` 完成未签名 Release 构建。77 项 XCTest、8 项 XCUITest、8 项脚本测试通过，无跳过。已核验 IPA、89 张模拟器截图及录屏。后续提交 `cc568a2` 仅更新文档。

## 4. 关键文件位置

**唯一开发目录为 `E:\Resonance\public-repo`**，对应 [vertin116/Resonance](https://github.com/vertin116/Resonance) 的 `main` 分支，MIT 许可。旧私库已删除，外层 `E:\Resonance` 仅管理本地资料。保留 `dist` 下全部历史 IPA，严禁上传 `archive` 离线备份、私有历史、个人媒体、凭据或签名材料。

| 工作范围 | 入口 |
| --- | --- |
| 启动、导航、旧库兼容 | [RootView](../Resonance/App/RootView.swift) · [数据模型](../Resonance/Models/Library.swift) · [LibraryRepository](../Resonance/Repositories/LibraryRepository.swift) |
| 导入、断点、传歌 | [ImportModel](../Resonance/Features/Library/ImportModel.swift) · [ImportService](../Resonance/Services/ImportService.swift) · [ImportSession](../Resonance/Services/ImportSession.swift) · [LocalTransfer](../Resonance/Services/LocalTransfer.swift) |
| 存储、封面、备份 | [SpaceView](../Resonance/Features/Settings/SpaceView.swift) · [Cover](../Resonance/Shared/Components/Cover.swift) · [LibraryArchive](../Resonance/Services/LibraryArchive.swift) |
| 播放、队列、音效 | [PlaybackCoordinator](../Resonance/Services/PlaybackCoordinator.swift) · [音频核心](../Resonance/Core/Audio/) · [PlayerView](../Resonance/Features/Player/PlayerView.swift) · [SoundCenter](../Resonance/Features/Player/SoundCenter.swift) |
| 歌词、匹配、翻译 | [歌词核心](../Resonance/Core/Lyrics/) · [LyricSearch](../Resonance/Services/LyricSearch.swift) · [LyricTranslation](../Resonance/Services/LyricTranslation.swift) · [LyricsStage](../Resonance/Features/Player/LyricsStage.swift) |
| 构建与回归 | [工程配置](../project.yml) · [工作流](../.github/workflows/ios.yml) · [CI 脚本](../scripts/ci.sh) · [规模测试](../Tests/ScaleTests.swift) · [导入测试](../Tests/ImportSessionTests.swift) · [UI 测试](../UITests/ResonanceUITests.swift) |
| 技术资料 | [架构](ARCHITECTURE.md) · [导入](IMPORT-0.7.1.md) · [歌词](LYRICS-0.7.1.md) · [构建](BUILD.md) · [测试](TESTING.md) · [CI 复盘](CI-0.7.1.md) |

交付目录为 `E:\Resonance\dist\0.7.1`。安装包为 `Resonance-0.7.1-unsigned.ipa`。同目录有 `Tests.txt`、`build.log`、`IPA-check.json`、`SHA256SUMS.txt`、`screenshots/` 和 `recordings/`。

## 5. 当前问题

- **真机验证缺口**　iPhone 17e 模拟器运行 iOS 26.5，翻译使用模拟响应，传歌走本机回环。真机系统翻译、局域网传输、歌词延迟和外部音频路由仍待复测。
- **性能验证缺口**　模拟器导入 1,000 个合成短 WAV 约 2.95 秒。5,000 和 10,000 条仅测元数据。真实曲库的内存峰值、磁盘增长、重复封面、分页和长时播放仍待核实。
- **系统与格式限制**　iOS 26 持续任务由系统调度，iOS 18 仅能限时收尾。外部文件可能需要重新授权。离开传歌页或退后台会停止监听。在线歌词仅接入 LRCLIB，批量候选不跨重启保留。音译依赖输入文件，不支持加密 MGG。

## 6. 下一个任务

**先核对 0.7.1 真机反馈，按[真机清单](DEVICE-0.7.1.md)完成回归，再收尾交付。**

1. 先导出并校验完整备份。沿用原签名和应用标识，签署三个框架与主程序后覆盖升级。不要卸载或清库。核对旧库数据与用户配置。
2. 优先复测播放中批量导入、锁屏中断与重启恢复。记录机型、系统、曲库规模、耗时、内存、磁盘增长和残留文件。再测小屏底部控件、队列重排、蓝牙、AirPlay、传歌和双语歌词。
3. 优先修复数据丢失、崩溃或播放中断。代码改动后保留全部断言，使用公开仓库免费标准 macOS 运行器重跑完整 CI。
4. 补齐 `PERFORMANCE-0.7.1.md` 和 `BUGFIX-0.7.1.md`，连同导入、歌词、真机清单放入交付目录。更新校验清单，未实测项标为待验。
