# Resonance 0.7.1 (15) · CI 故障复盘

[完整验证 #15](https://github.com/vertin116/Resonance/actions/runs/50445504463) 在 ee5e467 上通过。公开仓库标准 macos-26，Xcode 26.6、Swift 6.3.3、iPhone 17e 模拟器 iOS 26.5。8 项 Python 检查、77 项 XCTest、8 项 XCUITest 均通过，两个 Xcode 目标均零跳过。未签名 Release 完成打包和上传。

| 运行 | 观察与处理 |
| --- | --- |
| [#10，第二次](https://github.com/vertin116/Resonance/actions/runs/50313932660) | 进入响度页后，测试在滚动前就等待 scan-gain 存在，20 秒后失败。表单首屏以外的行可能尚未生成。3036551 已把扫描操作移到歌曲详情上方。 |
| [#11](https://github.com/vertin116/Resonance/actions/runs/50328381361) | 3036551 的 77 项单测通过。点歌词后 60 秒收不到空闲通知，查询暂停按钮超时。点击启动传歌后立即查询浏览器，未确认监听器已发布地址。 |
| [#12](https://github.com/vertin116/Resonance/actions/runs/50334626588) | 首次未分配运行器。4026614 将暂停提前并把 DEBUG 浏览器入口移到二维码上方。重试在被新提交取代前通过了双语用例，未计为完整通过。 |
| [#13](https://github.com/vertin116/Resonance/actions/runs/50439442685) | 93f0374 拆分 CI。已确认播放暂停，进入歌词后查询管理按钮仍超时。发生在歌词视图首次呈现期间，单改查询与暂停顺序不足。传歌和扫描通过。 |
| [#14](https://github.com/vertin116/Resonance/actions/runs/50442632851) | 359488e 合并初次发布，短歌词直接排版以获取实际行高，避免首行已可见时入场滚动。快照、双语文本及行高间距断言通过。新增隐藏检查发现启动参数 -lyTranslation YES 会优先于界面写入的偏好。 |
| [#15](https://github.com/vertin116/Resonance/actions/runs/50445504463) | ee5e467 在 DEBUG 双语样本库初始化可写偏好。译文来源和正文均检查隐藏与恢复。所有阶段成功。 |

## 修复边界

- 歌词初次加载原来在原文、人工缓存、机器缓存到达时连续发布三次，每次更换显示版本并触发异步投影。现在合并发布，读取异常时保留原文和已读取的人工译文，禁止自动覆盖。12 行及以内使用 VStack，其余继续惰性加载。没有修改媒体时钟、时间戳、逐字算法或翻译服务。未捕获主线程堆栈，不能证明存在锁死，也不能把首次布局中某一个操作判定为唯一原因。
- 传歌按钮只在 DEBUG 且回环地址就绪时出现。现在依次验证导航标题、停止按钮、127.0.0.1 地址、可点击的浏览器、WebView、上传完成和导入数。原始失败没有记录地址状态，无法从日志区分监听未就绪与屏外行未实例化。未改网络服务或放开访问范围。
- ReplayGain 先核对目的页，在已知表单内有限滚动，等待可点击再启动扫描，并要求结果为“已处理 1/1 · 失败 0”。#13 至 #15 传歌与扫描均连续通过。
- 移除通用截图延时及 ZIP、浏览器、扫描等固定睡眠。保留实际同步测量及动态效果的时间采样。可确定类型时直接查询按钮或文本，组合歌词行、可选文本和部分工具栏保留带标识的跨类型查询。
- CI 分离生成、依赖、模拟器构建、单测、UI、附件和 Release。两个目标整套执行，无单例排除或失败重试掩盖。保留失败结果包，失败不打包。详见 [构建手册](BUILD.md)。

## 验证与风险

| 第 15 次关键用例 | 时长 | 结果 |
| --- | ---: | --- |
| testBilingualLyrics | 190.918 秒 | 通过 |
| testMotionAndManagement | 231.803 秒 | 通过 |
| testSoundCenter | 147.941 秒 | 通过 |

Release 包 3,648,282 字节，SHA-256 为 `b39da95c8967f7434ef1e02f5493bc93307074e2ef51d785849a2725ba0fb5d3`。已比对 GitHub 外层 ZIP 摘要与 CI 输出的包内 IPA 摘要。CRC、许可证、dev.example.Resonance、最低 iOS 18、后台 audio 和 processing 均已核验。主程序和 ogg、vorbis、opus 均为 arm64，无签名加载命令。第 15 次仍有 vorbis 头文件注释和未引用 AppIntents 的元数据提取警告。

已核对三份 Actions 归档的 SHA-256 和 CRC，并从结果包复查两个 JSON 摘要。导出 89 张 PNG 和约 20 分 39 秒的 H.264 无声模拟器录屏。双语截图展示首行，较长的下一行只有部分进入视口。长行高度和相邻行间距由测试断言验证。

这次只验证 CI。完整修复后单次通过无法排除全部时序问题。双语翻译用测试响应，传歌走模拟器回环。没有验证 Apple 真机翻译、物理 Wi-Fi、iOS 18 实机、锁屏后台和同签名覆盖安装。原有功能回归仅以现有测试覆盖为限。

## 文件清单

本轮相对 4026614 修改如下。

- `.github/workflows/ios.yml`、`scripts/ci.sh`、`scripts/check_results.py`、`scripts/test_check_results.py`、`scripts/inspect_ipa.py`
- `Resonance/App/ResonanceApp.swift`、`Resonance/Features/Player/LyricsStage.swift`、`Resonance/Features/Player/SoundCenter.swift`、`Resonance/Services/LyricTranslation.swift`
- `Tests/BilingualTests.swift`、`UITests/ResonanceUITests.swift`
- `docs/BUILD.md`、`docs/PROGRESS.md`、`docs/TESTING.md`、`docs/CI-0.7.1.md`

参考提交 3036551 之后已有的 4026614 还调整了 `Resonance/Features/Settings/TransferView.swift`，本轮沿用该入口位置。
