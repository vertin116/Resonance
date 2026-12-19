# 构建与安装

## 0.7.1 · CI 分步验证

本机在 macOS 上运行 `bash scripts/ci.sh`。Actions 在同一台标准运行器上按顺序执行 generate、resolve、build、unit、ui、export、package，共用同一份 DerivedData 和模拟器标识。单测与 UI 测试分别运行整个测试目标，结果为 UnitTests.xcresult 和 UITests.xcresult，另存各自的 JSON 摘要。main 推送包含真实 LRCLIB 探测，最低 77 项单测和 8 项 UI 测试。其他事件沿用原来未编译在线探测的配置，最低 76 项单测。任一测试失败、跳过或缺项都阻止打包。

UI 失败仍尝试导出截图，录屏随 UI 阶段启停。只有测试和导出成功才构建设备包。检查主程序和三份框架的架构与签名加载命令，再对 IPA 复查 CRC、Info.plist、后台音频、资源与许可，输出 IPA 的 SHA-256。它与上传归档的摘要不同。

## 0.7.0 (14)

[第 6 次公开构建](https://github.com/vertin116/Resonance/actions/runs/49521020903)使用标准 macos-26、Xcode 26.6、Swift 6.3.3 与 iOS 26.5 SDK，提交 eb4ad09。保留 iOS 18、Swift 6 严格并发和 dev.example.Resonance。第一次编译发现队列时长误引用进度草稿，修正后通过 Debug 测试构建和 Release 设备构建。

未签名 IPA 的 SHA-256 为 8757101835228a137b0dbf41d7fdcda35f400791b25e79efa514eb1765923598。核对两份归档的 Actions 摘要与内部 CRC，主程序及三份框架均为 arm64，无签名加载命令。保留后台音频、局域网说明和三个许可，未打入测试样本 JSON。按[真机清单](DEVICE-0.7.0.md)签署后再安装。

## 0.6.0 (13)

[公开工作流 #3](https://github.com/vertin116/Resonance/actions/runs/49499311313) 在标准 macos-26 节点运行成功，提交 863e5c8。Xcode 26.6、Swift 6.3.3、严格并发、iOS SDK 26.5、最低 iOS 18。测试和 iPhoneOS Release 均通过，Bundle Identifier 沿用 dev.example.Resonance。生成物为未签名 IPA，SHA-256 为 dc08920924e6073e2a95dea5af3f2742ec6accaf101c94314b57b2be2ed29b84。

已验证主程序、ogg、vorbis、opus 均为 arm64 且未签名，后台声明包含 audio。ZIP 完整，内嵌的三份许可与源码一致，四个测试样本文件均未打包。检查只覆盖包结构，不代表可直接安装或在真实设备通过验收。手动 workflow_dispatch 不启用仅 push 执行的 LIVE_LYRIC_PROBE。此前 Intel 模拟器超时，公开工作流改回标准 ARM64 并允许最多 60 分钟。

scripts/gain_samples.py 使用开发机 Mutagen 给合成的测试素材写入增益标签，输出仅供 XCTest。scripts/dsp_bench.c 可用 gcc -std=gnu11 -O2 scripts/dsp_bench.c -lm -o bench 编译。不向应用加入这两项工具。

## 0.5.1 (12)

保持 dev.example.Resonance、iOS 18、Swift 6 与既有框架。Tests/SyncSamples.json 仅供 XCTest。使用 imageio-ffmpeg 0.6.0 在项目根目录执行 python scripts/sync_samples.py 即可重新生成自制脉冲。DEBUG 界面测试通过专用启动参数采集行切换误差。交付时额外检查 IPA 无测试音频资源，记录原始日志与校验值。

## 0.5.0 (11)

保持 iOS 18、Swift 6 完整并发检查和原应用标识。XcodeGen 增加 [ZIPFoundation 固定提交](https://github.com/weichsel/ZIPFoundation/tree/e7048f0569f0ba37df26f8357f560b9d25e9a284)，构建时 SwiftPM 需要访问 GitHub。MIT 许可随 Resources/ZIPLicense.txt 打包。其余新能力来自 Network、Darwin、Core Image、SwiftUI、CryptoKit 和系统文件选择器。浏览器资源为应用内 Transfer.html，WebKit 验收视图仅编译入 DEBUG。Info.plist 增加 NSLocalNetworkUsageDescription，无额外后台模式、Bonjour 声明、证书或公网服务。

Windows 验证 python scripts/check.py、python -m unittest discover -s scripts 和 python scripts/inspect_ipa.py dist/0.5.0/Resonance-0.5.0-unsigned.ipa。解包另核对 Transfer.html、ZIPLicense.txt、权限说明、audio 后台声明与 4 个 arm64 未签名二进制。升级时先保存可用原始音频，沿用原签名和标识覆盖安装。使用恢复切换过库目录后，旧版本不识别 CurrentLibrary，勿直接降级。

## 0.4.2 (10)

保持原 Bundle ID、iOS 18、Swift 6 完整并发检查和内嵌框架。使用系统 Translation、NaturalLanguage 和 CryptoKit，未新增软件包、付费 API、密钥、商用歌词样本或预置翻译模型。模拟器编译和运行 UI 测试，Release 使用 iphoneos 设备 SDK 编译系统语言可用性分支。iOS 26 的显式取消带系统版本判断。真实翻译使用支持的 Apple 设备与用户选择下载的系统资源。

交付位置 dist/0.4.2。校验命令为 python scripts/inspect_ipa.py dist/0.4.2/Resonance-0.4.2-unsigned.ipa。请用同一签名配置签署内嵌 ogg、vorbis、opus 和主程序，保留应用标识，覆盖安装，不要卸载旧版。升级不会自动开启歌词翻译或下载模型。

## 0.4.1 (9)

最低系统 iOS 18.0，沿用 Bundle ID、SwiftData V2 和三个 Xiph 框架。未增加第三方运行库、ATS 例外或签名配置。Windows 先运行 python scripts/check.py 和 python -m unittest discover -s scripts。Actions 的 push 模拟器测试会额外报告两首固定样本的 LRCLIB 实测，单独检查 LIVE_LRCLIB 记录。手动工作流、PR、普通本地测试与设备 Release 不启用该探测。

交付目录 dist/0.4.1。使用 python scripts/inspect_ipa.py dist/0.4.1/Resonance-0.4.1-unsigned.ipa 校验。安装需沿用原有签名配置签署三个内嵌框架与主程序，保留旧版应用和数据，切勿先卸载。

## 0.4.0 (8)

保留 0.3.1 的三个 Xiph 框架及其版本和摘要，歌词渲染、XML、文件读写及 HTTP 仅使用系统框架。无 JavaScript 运行时、WebView 或新 Swift Package。测试目录及 DEBUG 演示响应不随 Release 分发。联网使用 HTTPS，不需要 API 密钥或放宽 ATS。

交付目录 dist/0.4.0/。使用 python scripts/inspect_ipa.py dist/0.4.0/Resonance-0.4.0-unsigned.ipa 检查。安装前需签名嵌入框架和主程序，请使用与旧版一致的有效签名身份和标识进行升级。历史包分别保存在各版本目录。

## 0.3.1 (7)

第 12 次构建实测三个内嵌 arm64 二进制共 1,395,352 字节。整包压缩后比 0.3.0 多 671,372 字节，包含其他功能增量。Windows 可用 python scripts/inspect_ipa.py dist/0.3.1/Resonance-0.3.1-unsigned.ipa 校验包。UI-screenshots 同时保留模拟器录屏，XCTest-results 为原始测试结果。

使用 bash scripts/generate.sh 获取 XcodeGen 及 sbooth 发布的 [ogg 0.1.3](https://github.com/sbooth/ogg-binary-xcframework)、[vorbis 0.1.2](https://github.com/sbooth/vorbis-binary-xcframework)、[opus 0.3.0](https://github.com/sbooth/opus-binary-xcframework)。归档 SHA-256 固定在脚本内。build/codecs 仅用于本地生成和链接。更新时需复核二进制来源、架构、依赖、维护状态、许可和安全修复，重新运行两个解码器和设备包检查。应用携带 Xiph 许可声明，设置可查看。FFmpeg 仅用于开发机合成测试资源。

签名安装时需要有效证书和匹配的描述文件，先签名 Frameworks 内嵌动态框架，再签主程序。保留相同 Team、应用标识和数据容器进行覆盖升级，不要先卸载旧版。V2 数据库请勿直接降级到旧版程序。未签名 IPA 无法直接安装。

## 0.3.0 发布记录

alpha.1、alpha.2 与正式版共用数字营销版本 0.3.0，通过 CFBundleVersion 和交付文件名区分。构建 3 先提供后台播放测试，构建 4 增加播放器与多格式测试，构建 5 起集成歌单及队列编辑。版本号不含签名信息。用同一个签名身份和配置测试升级，避免误删旧库。

工程在 Config/Info.plist 显式声明 UIBackgroundModes 的 audio 项。Xcode 合并自动生成的其他键，脚本在打包前检查 Release 设备产物，宿主 XCTest 检查 Debug 产物。签名后仍需检查包内容未被第三方工具改变，并实测真实播放跨越锁屏和曲目切换的情况。

UI 测试和音频测试的测试数据保存在测试目标，运行时生成的场景由 DEBUG 宏隔离。查看运行结果时请使用同次作业的 XCTest-results、UI-screenshots 和 Resonance-unsigned。屏幕截图按 manifest 中的附件名归档。IPA 只在完成全部测试后打包。

## Windows

0.2.0 的本地验证命令为 `python scripts/inspect_ipa.py dist/0.2.0/Resonance-0.2.0-unsigned.ipa`。保留第一阶段根目录下的旧包。CI 还会从 Tests.xcresult 导出附件并独立上传 UI-screenshots。

在项目根目录执行 [本地检查](TESTING.md)。Windows 不具备本工程所需的 iOS SDK。工程定义、脚本、资源与 Swift 文件一起纳入版本管理，生成的 xcodeproj 不提交。不要将 Apple ID、令牌、证书、私钥、描述文件或包含它们的配置放入仓库。

## macOS

需要完整 Xcode 26.6、可用的 iPhone 模拟器运行时、Python 3 和 GitHub 发行文件下载权限。最低系统 18.0 与编译 SDK 是不同设置。使用 26 系列 SDK 编译受可用性判断保护的玻璃按钮。

```bash
export DEVELOPER_DIR=/Applications/Xcode_26.6.app/Contents/Developer
xcodebuild -version
xcrun simctl list devices available
bash scripts/generate.sh
open Resonance.xcodeproj
```

生成脚本将 XcodeGen 2.49.1 解压至临时目录并校验 SHA-256，保留相邻 SettingPresets。下载或校验失败时停止，升级时同步复核发行包和哈希。工程目标、版本、资源与共享方案以 [project.yml](../project.yml) 为准，重新生成会覆盖工程内手动更改。

完整构建在根目录执行 `bash scripts/ci.sh`，会重新生成并解析包依赖，ZIPFoundation 使用固定的 Swift Package 提交。自动选择最高可用 iOS 版本的 iPhone，先构建测试，再复用构建执行 XCTest。没有合适设备时先在 Xcode 安装运行时并创建模拟器。成功后构建 Release-iphoneos，检查可执行文件、Assets.car、Info.plist 平台和 ZIP 内路径。每次构建输出独立的 build/run.* 目录。

## GitHub Actions

[工作流](../.github/workflows/ios.yml) 在公开仓库的 main 推送、目标为 main 的 PR 和手动运行时使用标准 macos-26。私有仓库跳过任务。纯文档推送与 PR 跳过。相同 PR 或同一分支的新任务取消旧任务。只读权限，不保存检出凭据，不使用大型运行器或第三方云服务。

仅 main 非 PR 任务使用缓存及上传产物。缓存仅含 XcodeGen 和三个公共框架的原始 ZIP，键随生成脚本变化，每次解压前重新校验 SHA-256。下载失败或新包校验失败会停止生成。没有缓存 DerivedData、用户目录、签名材料或测试库。不要提高默认缓存限额，保持账户超额阻断。详见 [GitHub 计费说明](https://docs.github.com/en/billing/concepts/product-billing/github-actions)。

下载 Resonance-unsigned 后先对照 GitHub 的 SHA-256 校验外层 ZIP。实际归档含一层 run.* 目录。将其中的 IPA 保存到 dist 后执行 `python scripts/inspect_ipa.py dist/Resonance-unsigned.ipa`。脚本按当前工程标识和最低版本校验，修改配置后需同步更新预期值。

固定 macos-26、Xcode 26.6 以及 checkout 和 upload-artifact 的提交。若 [镜像](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-Readme.md) 移除该 Xcode，核实可用版本后同步调整本地和 CI，不能假设托管镜像始终不变。非取消的主分支任务将 XCTest-results 与 UI-screenshots 保留 1 天，成功时另传 Resonance-unsigned 保留 7 天。工作流没有签名或发布权限。

## 如何判断产物

| 产物 | 用途 |
| --- | --- |
| 模拟器 Debug | 在模拟器运行和测试，不能作为 iPhone 安装包 |
| 未签名 Release / Resonance-unsigned.ipa | 设备架构的应用及 Payload 压缩包，缺少可信签名和配置，不能直接安装 |
| 开发签名构建 | 在 Signing & Capabilities 选择有权使用该 App ID 的团队，在允许的设备上运行。覆盖升级须沿用原标识和签名身份 |
| 可安装的分发包 | 用有效身份和匹配的配置 Archive，再按授权渠道导出或分发。设备、权限与渠道限制仍适用 |

参考 Apple 的[运行指南](https://developer.apple.com/documentation/xcode/running-your-app-in-simulator-or-on-a-device)和[分发指南](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases)。
