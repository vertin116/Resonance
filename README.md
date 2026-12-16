# Resonance · 共鸣

一款面向 iPhone 的本地音乐播放器。把音频导入应用后，即使没有网络，也能管理歌单、播放音乐、阅读和校准歌词。无需账号、订阅或广告。

**iOS 18+ · Swift 6 · SwiftUI · SwiftData**

**0.7.0 (14)** 已完成[模拟器回归和未签名 Release 构建](https://github.com/vertin116/Resonance/actions/runs/49521020903)。69 项 XCTest 和 7 项 XCUITest 通过。真机升级、后台和外部音频路由仍需验收。详见[验证记录](docs/TESTING.md)。

## 实际界面

| 音乐库 | 黑胶播放器 | 双语歌词 |
| :---: | :---: | :---: |
| ![本地音乐库和迷你播放器](docs/screenshots/Library.png) | ![播放中的黑胶唱片和控制按钮](docs/screenshots/VinylPlaying.png) | ![日文原文与中文译文](docs/screenshots/JapaneseChinese.png) |

| 音效中心 | 十段均衡器 | 实时频谱 |
| :---: | :---: | :---: |
| ![处理链状态与调音入口](docs/screenshots/SoundCenter.png) | ![图形 EQ 和组合频响](docs/screenshots/GraphicEQ.png) | ![真实 PCM 频谱与电平](docs/screenshots/Spectrum.png) |

来自 [0.7.0 模拟器回归](https://github.com/vertin116/Resonance/actions/runs/49521020903)。音频、封面与歌词由 [DEBUG 示例库](Resonance/App/DemoLibrary.swift) 生成。截图已去除元数据。

## 从第一首歌开始

1. 在音乐库点加号，从「文件」选择音频。可同时导入同名歌词，或在可信局域网内打开 Wi-Fi 传歌。关闭传歌页或切到后台会停止服务。
2. 点歌曲播放，点底部迷你播放器展开。点顶部标题切换封面与黑胶，点「歌词」进入沉浸界面。长按歌曲可管理歌词、修改资料或加入歌单。
3. 歌词偏慢时，在「管理歌词 → 歌词同步校准」选择提前。整首逐渐偏移时可用双点校准。不同耳机可单独保存偏移。0.5.1 仍有轻微歌词延迟反馈。

## 功能

- **0.7.0 界面**　[外观与播放器](docs/UI-0.7.0.md)提供主题、封面背景、默认布局和歌词对齐。专辑网格适配屏宽，可在本地搜索歌单，搜索历史默认关闭。

- **音乐库**　支持文件夹及 ZIP 导入、搜索、收藏、歌单、队列、批量管理、备份与恢复。应用操作本地副本，重新扫描保留用户编辑。轻量备份需要另备原音频。
- **播放**　使用 AVPlayer 和系统媒体控制，支持后台播放。Ogg Vorbis 和 Opus 可回退到本机 PCM 缓存。锁屏、蓝牙及 AirPlay 仍需按版本实机复测。
- **歌词**　支持 LRC、增强 LRC 和部分 TTML、原文与译文、歌词编辑和导出。真实逐字与估算效果分开。可按需使用 Apple 系统翻译，语言和模型可用性由设备决定。
- **0.6.0 音效**　「设置 → 音效中心」提供十段 EQ、参数 EQ、前级、预设、可选软保护、ReplayGain、响度扫描、频谱、输出信息与睡眠定时。音效默认关闭。处理范围和实测结果见[使用说明](docs/AUDIO-0.6.0.md)及 [DSP 测试](docs/DSP-0.6.0.md)。暂不提供跨曲无缝播放或交叉淡化。

## 数据和网络

在线补全默认关闭。启用后，LRCLIB、MusicBrainz 和 Cover Art Archive 可根据检索字段或发行标识提供候选。检索不上传本地音频。Wi-Fi 传歌使用局域网 HTTP，内容未加密，请只在可信网络中使用。请仅导入、保存和分享有权使用的内容。

## 构建

需要 macOS、Xcode 26.6、已安装的 iPhone 模拟器运行时和 Python 3。首次构建需联网下载 XcodeGen、三个编解码框架及 ZIPFoundation。在仓库根目录运行下列命令。

```bash
export DEVELOPER_DIR=/Applications/Xcode_26.6.app/Contents/Developer
bash scripts/generate.sh
open Resonance.xcodeproj
```

选择 Resonance 方案和 iPhone 模拟器，按 ⌘R 启动。工程由 [project.yml](project.yml) 生成。要运行 XCTest、XCUITest 并在测试通过后生成未签名 iPhoneOS 包，执行 `bash scripts/ci.sh`。输出位于 `build/run.*/`。

在 Windows 或 macOS 上可先用 Python 3 执行以下检查。它们不编译 Swift。

```bash
python -m pip install PyYAML Pillow
python scripts/check.py
python -m unittest discover -s scripts -v
```

## 真机安装与升级

未签名 IPA 无法直接安装。用 Xcode 打开生成的工程，连接并选择已授权的 iPhone，在 Signing & Capabilities 选择可用的开发团队和签名配置，再运行。设备可能需要开启开发者模式。详见 [Apple 设备运行指南](https://developer.apple.com/documentation/xcode/running-your-app-in-simulator-or-on-a-device)。

覆盖升级前，先导出完整备份到应用外并校验。保留原签名身份和应用标识 `dev.example.Resonance`，不要先卸载。更换应用标识可能导致新安装无法访问旧库。详见[构建与签名](docs/BUILD.md)和[真机验收单](docs/DEVICE-0.7.0.md)。

## 文档与授权

[项目进度](docs/PROGRESS.md) · [架构](docs/ARCHITECTURE.md) · [设计](docs/DESIGN.md) · [引擎选型](docs/ENGINE-0.6.0.md) · [技术调研](docs/RESEARCH.md)

项目原创代码采用 [MIT 许可证](LICENSE)。第三方组件按[各自的许可证](docs/DEPENDENCIES.md)使用。仓库不提供商业曲库、歌词库或专辑封面合集。
