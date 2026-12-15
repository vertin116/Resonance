# 第三方组件与分发检查

项目本身的授权见 [LICENSE](../LICENSE)。第三方许可只适用于相应组件。音频、图片、歌词及数据库的使用权需要另外核对。

## 应用内组件

| 组件 | 固定来源 | 发布时保留的材料 |
| --- | --- | --- |
| Ogg | [sbooth 0.1.3](https://github.com/sbooth/ogg-binary-xcframework/blob/0.1.3/LICENSE.txt) | [CodecLicenses.txt](../Resonance/Resources/CodecLicenses.txt) 中的版权、BSD 条款及免责声明 |
| Vorbis | [sbooth 0.1.2](https://github.com/sbooth/vorbis-binary-xcframework/blob/0.1.2/LICENSE.txt) | 同上 |
| Opus | [sbooth 0.3.0](https://github.com/sbooth/opus-binary-xcframework/blob/0.3.0/LICENSE.txt) | 同上，包括 Opus、opusfile、libopusenc 的单独声明及专利许可链接 |
| ZIPFoundation | [固定提交](https://github.com/weichsel/ZIPFoundation/blob/e7048f0569f0ba37df26f8357f560b9d25e9a284/LICENSE) | [ZIPLicense.txt](../Resonance/Resources/ZIPLicense.txt) 中的 MIT 版权及许可全文 |

[Xiph 的 BSD 条款](https://www.xiph.org/licenses/bsd/)允许在符合条件时分发源码和二进制。源码保留原版权、条件及免责声明。二进制随文档或其他分发材料提供相同信息。未经允许不得用原机构及贡献者名义背书。单独查阅 [Opus 专利许可](https://opus-codec.org/license/)，尤其是专利诉讼相关条件。

三个框架 ZIP 的 SHA-256 固定在 [generate.sh](../scripts/generate.sh)，ZIPFoundation 在 [project.yml](../project.yml) 按提交固定。设置中的「开源许可」读取两份第三方声明和项目 MIT 许可。每次发布前核验三份文件确实在应用内且可读，升级依赖须重新核对原文、专利说明及新引入组件。

## 开发工具与测试数据

- [XcodeGen 2.49.1](https://github.com/yonaskolb/XcodeGen/blob/2.49.1/LICENSE) 采用 MIT，仅生成工程。仓库及 IPA 不附带其可执行文件。
- [FFmpeg](https://ffmpeg.org/legal.html)、[imageio-ffmpeg](https://github.com/imageio/imageio-ffmpeg) 与 [Mutagen](https://github.com/quodlibet/mutagen) 在开发机生成测试素材。不要把本地工具目录、缓存或二进制打进应用或源码归档。分发工具本身前需按实际版本和编译选项另行核查。
- [音频样本](../scripts/audio_fixtures.py)、[Ogg 样本](../scripts/ogg_fixtures.py)、[同步脉冲](../scripts/sync_samples.py)及[响度标签](../scripts/gain_samples.py)由合成脚本生成。四份 JSON 只属于测试目标。演示歌词、曲目与几何图形见 [DemoLibrary](../Resonance/App/DemoLibrary.swift)。
- Apple 系统框架由系统提供。没有打包 AudioKit、SFBAudioEngine、AutoEq 测量库、AMLL 渲染器及 TTML 数据库。

在线搜索服务及数据条款见[调研记录](RESEARCH.md)。第三方代码许可不授予复制商业录音、歌词或封面的权利。请勿将真实曲库、备份和带有个人信息的调试记录加入仓库。
