# 共鸣 0.6.0 · 音频引擎选型

## 基线与决策

0.5.1 真机有轻微歌词延迟，用户反馈可日常使用。检查 PlaybackCoordinator、AudioPlaybackEngine、MusicQueue、SystemPlayback、OggPlayback、Calibration、LyricsStage、PlayerView 和 SyncTests。唯一队列决定曲目和歌单行为，播放器持有 AVAudioSession，系统命令复用协调器。歌词来自 AVPlayer.currentTime，暂停与连续 Seek 需要冻结和重新锚定。Ogg 可回退到原采样率的 PCM CAF。保持所有权边界有助于减少重复的时钟、音频焦点和锁屏状态。

| 路径 | 兼容与时钟 | 处理能力及过渡 | 费用、维护与风险 |
| --- | --- | --- | --- |
| AVPlayer 原路径 | 系统资产与现有 Xiph 备用文件，原媒体时间、系统命令、后台能力不变 | 可做播放器音量渐变，不提供可直接配置的十段 EQ | 默认选用，不安装 Tap 时无额外 PCM 处理 |
| AVPlayer + MTAudioProcessingTap | 同一 AVPlayer、路由和队列。只接单音轨 Float32 单声道或双声道 | PCM 滤波、前级、标准化和抽样分析，不负责跨项目排程 | 选用。Objective-C 持有系统引用，C11 处理，Swift 6 管控制。系统可能提前读取，外部路由须复核 |
| AVAudioEngine + AVAudioPlayerNode | 需要 AVAudioFile / 解码转换和 sampleTime → 歌曲时间映射，Seek、断开、后台重启需自管 | 原生 EQ、预排 PCM 与双路混音有优势 | 无附加包。需要重测所有格式、重采样、蓝牙、AirPlay 及锁屏；双路同时解码增加内存峰值 |
| SFBAudioEngine | 多解码器，队列和无缝条件依赖格式。需封装 Objective-C++ 时钟和播放状态 | 可接音频图、可排队 | MIT 主库及多种依赖。未做 Swift 6 全套构建，迁移和许可证审计成本较高 |
| AudioKit | 基于音频图，仍需处理 Ogg、位置、路由重建及系统控制 | 节点组合和分析方便 | MIT，Swift 工具版本不等于严格并发验证，未引入第二层图对象 |

其他候选没有在同一硬件实测 CPU、峰值内存或电量，表中为工程风险评估。各项目、标准、源码路径及使用条款见 [RESEARCH.md](RESEARCH.md)。

## 最小验证

测试构建 424801d 通过真实 AVPlayer 和 post-effects Tap 播放 44.1 kHz 自制单声道 1 kHz WAV。收到 18895 帧，处理前后峰值 0.019989016 → 0.010018239，符合 −6 dB。该轮整体失败，旧 Ogg 暂停测试读数相差约 0.28 ms。修复为暂停时使用最后采样且忽略暂停后的异步观察回调，保留原精确相等断言。最小验证后才接入产品路径。

## 暂缓的能力

- 不把单个 PCM 流分块处理的连续性等同于跨文件 Gapless。当前 AVPlayerItem 切换无共享逐帧排程，不能保证消除编码填充、过渡静音或路由重采样间隙。跨文件间隔尚未测量。
- 等功率双路混合在同相满幅中点可达 1.414 倍。保留一个播放源，不交付交叉淡化。淡入、应用内暂停淡出、睡眠渐弱属于单源音量控制。
- 变速保调、耳机预设自动绑定、AutoEq 文本格式及跨设备自动补偿暂缓。避免破坏已有歌词单曲与设备校准。
