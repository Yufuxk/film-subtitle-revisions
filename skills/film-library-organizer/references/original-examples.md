# 原始命名示例

以下为用户原始样例。整理新文件时，规则及操作见影视库规范。

```text
视频轨道命名：
HEVC.1080P
HEVC.2160P
AVC.1080P
AVC.2160P
...

音频轨道命名：
Japanese.LPCM
Japanese.DTS-HD
Japanese.DTS-HD.MA
Japanese.AC-3
Japanese.TrueHD
Japanese.AAC
Japanese.TrueHD.Atmos
English.LPCM
English.DTS-HD
English.DTS-HD.MA
English.AC-3
English.TrueHD
English.AAC
English.TrueHD.Atmos
...

字幕轨道命名：
PGS.BD.日本语
PGS.BD.英语
PGS.BD.中文
PGS.日本语
PGS.英语
PGS.中文
ASS.简体中文
ASS.简日双语
ASS.简英双语
SRT.简体中文
SRT.简日双语
SRT.简英双语

关于轨道保留情况：
1.字幕我习惯保留一个原盘（BD）官方的原产地字幕 比如电影是英国厂商做的 就保留英文BD PGS字幕 命名为 PGS.BD.英语 并且不需要保留任何繁体字幕
2.音轨一般全部保留 
3.关于轨道的排序问题 视频轨道优先 音频其次 字幕最后 章节随意；音频轨道排序 原产地的最高质量轨道排在所有音轨的最上方；字幕轨道优先排简体双语字幕，其次简体单语字幕，最后原产地语言
4.所有在同类型轨道中排序最高的轨道都设置为强制默认轨道（视频轨道和音频轨道如果都只有一个就不用设置强制 保持默认即可；字幕轨道优先把强制默认的轨道设为排序最高的那一个中文字幕；如果字幕轨道只有一个，就把那一个设置为强制默认轨道）

关于视频命名规范
1.影片名.发布时间.季数集数.视频来源类型.视频封装类型.视频分辨率.视频特殊参数.视频编码类型.音频编码类型1.音频编码类型2.音频编码类型N.视频容器格式
2.片名优先采用TMDB数据库的中文片名 发布时间采用TMDB数据库的原产地发布时间 音频编码类型要写上视频文件里所有已有的编码类型 有几个就写几个 只有一个就只写一个
3.示例片名：
未麻的部屋.1998.BlueRay.REMUX.1080P.AVC.DTS-HD.AC-3.mkv
剧场版 CLANNAD.2007.BlueRay.BDRip.2160P.AI-U.HEVC.DTS-HD.mkv
夏日大作战.2009.UHD.BlueRay.REMUX.2160P.HDR.HEVC.DTS-HD.MA.5.1.mkv
新·奥特曼.2022.UHD.BlueRay.REMUX.HDR10.2160P.HEVC.AC-3.DTS-HD.TrueHD.Atmos.mkv
进击的巨人剧场版：完结篇 · 最后的进击.2024.UHD.BlueRay.REMUX.2160P.HDR10.HEVC.TrueHD.Atmos.AC-3.LPCM.mkv
神无月的巫女.2004.S01E01.DVD.REMUX.480P.MPEG-2.LPCM.AC-3.mkv
罪恶王冠.2011.S01E01.BlueRay.REMUX.1080P.AVC.LPCM.mkv

4.额外解释：
视频来源类型指 DVD BlueRay UHD这些（BlueRay和UHD可以同时存在 如果视频是4K BD的话 UHD在前BlueRay在后）
视频特殊参数指 DV HDR HDR10这些
```
