# 0.8.0 资源来源与实际查询

联网默认关闭。开启后，检索可能发送歌名、歌手、专辑和从文件名推断的歌名或歌手。时长和年份在本地比对。封面请求使用发行 UUID。应用不发送音频、目录、完整路径、播放历史或歌词正文。仅保存有权离线使用的内容。审核记录显示来源。发布、商用或再分发时需单独核实作品授权。

| 来源 | 核实结果与取舍 |
| --- | --- |
| [MusicBrainz API](https://musicbrainz.org/doc/MusicBrainz_API) | 非商业调用免费，商业使用联系服务方。[限速](https://musicbrainz.org/doc/MusicBrainz_API/Rate_Limiting)为每客户端平均每秒一次，要求可识别的 User-Agent。[核心数据 CC0](https://musicbrainz.org/doc/About/Data_License)，补充数据涉及署名、非商业和相同方式共享。只取录音及发行匹配字段。 |
| [Cover Art Archive](https://musicbrainz.org/doc/Cover_Art_Archive/API) | 按具体发行查询 front-500，可能重定向、404 或 503。未确认固定配额。图片有独立[版权与移除规则](https://musicbrainz.org/doc/Copyright_and_DMCA_Compliance)，未核实普遍的永久离线、商用或再分发许可。保留来源，自动保存另行开关，限用户有权保存的内容。 |
| [LRCLIB](https://lrclib.net/docs) | 继续使用匿名检索，可能限流并返回 429。来源可关闭，歌词响应不进 HTTP 磁盘缓存。未确认所有歌曲、翻译及商用的统一授权。保留 LRCLIB 名称。 |
| [iTunes Search](https://developer.apple.com/library/archive/documentation/AudioVideo/Conceptual/iTuneSearchAPI/index.html) | [存档查询说明](https://developer.apple.com/library/archive/documentation/AudioVideo/Conceptual/iTuneSearchAPI/Searching.html)列出约每分钟 20 次的历史限制。宣传素材用途、商店链接及展示条件不能推导出本地播放器永久保存封面的许可，未接入。 |
| [LDDC](https://github.com/chenmozhijin/LDDC)、[AMLL TTML DB](https://github.com/amll-dev/amll-ttml-db) | GPL 工具与 CC0 仓库的许可不能证明每首歌词及译文的授权。缺少已核实的统一内容授权、版本映射及稳定商用查询约定。未移植私有接口。继续支持合法本地 TTML。 |

## Windows 实际探测

使用公开关键词进行独立 HTTPS 请求，未读取用户音频。每项为一次观测，和应用结构化查询的排序可能不同。

| 查询词 | LRCLIB 通用搜索 | MusicBrainz 录音通用搜索 |
| --- | --- | --- |
| 牵丝戏 | 20 条，首条排骨教主，另有银临、Aki阿杰组合 | HTTP 503 |
| 牵丝戏 银临 Aki阿杰 | 20 条，出现歌手顺序互换及标题歌手错位 | 首条银临和 Aki阿杰，另有 DJ 版。发行 5e3ed98f-2586-468e-88d6-9eb01103a96e 的 front-500 实测 404 |
| 孤勇者 | 20 条，首三条含简繁体和英文歌手名，均约 256 秒 | 前两项是其他演唱者 |
| Yellow Coldplay | 20 条，前几项时长约 268–273 秒 | 首两项未匹配目标歌手 |

四组 LRCLIB 的前三项均有同步字段，未检出增强 LRC 尖括号时间戳。未验证逐字准确性、专辑图像内容或与私人录音的同步。iTunes 中国区 song 查询四组请求成功但结果数均为 0。本机网络出口不能代表中国大陆真机可达性。没有据此计算中文曲库覆盖率。

结构化复测中，录音名牵丝戏加歌手银临命中 1 条，时长 239305 毫秒，合作者 Aki阿杰，同一发行的封面仍为 404。Yellow 加 Coldplay 和 Parachutes、孤勇者加陈奕迅两次结构化查询均遇到 HTTP 503，未据此认定没有作品。
