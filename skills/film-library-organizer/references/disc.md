# 原盘提取与镜像

脚本接受可直接读取的 BD/UHD/DVD 目录或可直接读取的 ISO。原盘目录只读。不同 Disc 一律单独扫描，核对标题候选、MPLS、段落顺序、时长、章节、视频、语言、集号和排除原因。同一系列的盘片规格相同也要重做分集映射。单靠最长或最大的文件无法可靠判定正片。

```powershell
.\scripts\Invoke-FilmDisc.ps1 Scan -Source 'D:\来料\Disc01' -ReadableSource -ScanFile 'D:\工作\Disc01.json'
.\scripts\Invoke-FilmDisc.ps1 Extract -ScanFile 'D:\工作\Disc01.json' -TitleId 0,1 -Output 'D:\工作\Disc01-MKV'
.\scripts\Invoke-FilmDisc.ps1 Extract -ScanFile 'D:\工作\Disc01.json' -TitleId 0,1 -Output 'D:\工作\Disc01-MKV' -Execute
```

MakeMKV 按已选 Title 提取为 MKV，支持 DVD、已读取镜像及多段 playlist。对本地蓝光目录，自动交叉检查对应 MPLS 的轨道。单主视频的 MPLS 识别到更多实际音频或字幕时，使用 MKVToolNix 直接读播放列表，保留章节。也可用 `-Engine Playlist` 明确选择。对比两边元数据并确认目标轨道。扫描的轨道数可能包含依附或兼容轨，确认真实差异后才可在映射设置 `allowAudioDifference` 或 `allowSubtitleDifference`。

直接处理裸 M2TS 时，先按选定 MPLS 的 PlayItems 与 Mark 正确映射，相对分集时间写入独立章节 XML。追加片段时确认轨道一致或使用明确映射。禁止以视频片段的文件名顺序假定分集、章节或拼接顺序。UHD Dolby Vision 或复杂轨道默认由兼容工具处理，验收重点包含动态元数据。

重复或接近时长的剪辑、集号与播放列表不吻合、语言不完整等，先保留候选安排复核。必要时在有证据的基础上问用户。避免同时创建多份完整中间件。

也可用映射生成后续通用封装清单。每条 `job` 复用 [轨道与字幕](tracks.md) 的字段，`source` 与 `mode` 由提取脚本填写。合理复用已检验的提取件。确认完成后再清理已授权的暂存件。

```json
{
  "outputRoot": "D:/影片/待入库",
  "libraryLayout": true,
  "titles": [
    {"id": 0, "job": {"kind": "Series", "title": "作品", "year": 2020, "season": 1, "episode": 4, "sourceType": "BlueRay", "originalLanguage": "jpn"}}
  ]
}
```

```powershell
.\scripts\Invoke-FilmDisc.ps1 Extract -ScanFile 'D:\工作\Disc01.json' -Map 'D:\工作\Disc01-场次.json' -Output 'D:\工作\Disc01-MKV' -Manifest 'D:\工作\Disc01-成品.json' -Execute
```

## 只在用户明确要求时制作 ISO

一个 Disc/SP 对应一个 ISO。用终端工具封装原目录，包括 `BDMV`、`CERTIFICATE`、索引、章节、媒体和可读的附属目录。镜像为 UDF 2.50，与 REMUX 轨道操作独立。输出盘必须有容纳完整镜像的空间。

```powershell
.\scripts\Invoke-FilmDisc.ps1 Iso -Source 'D:\来料\Disc01' -Output 'D:\成品\Disc01.iso' -VolumeLabel 'TITLE_DISC01' -Execute
```

Windows 上使用 `New-UdfIso.ps1` 调用系统 IMAPI 2。优先调用 `Profile.psd1` 中登记的 F 盘命令行工具，未登记时使用技能随附副本。工具在终端报告 UDF 版本、卷标、进度、字节数和结果，脚本另外记录日志。写后只读挂载，核验 UDF、卷标、`CERTIFICATE`、MPLS 和 M2TS 数量，卸载后发布最终名。播放器的完整菜单导航作为必要时另验的使用结果。 [Microsoft IMAPI 文件系统镜像接口](https://learn.microsoft.com/en-us/windows/win32/api/imapi2fs/nn-imapi2fs-ifilesystemimage)

独立运行已安装的工具时，ISO 的父目录须已存在。

```powershell
pwsh -File 'F:\02_MediaTools\BluRayTools\Applications\UdfIsoCli\New-UdfIso.ps1' -Source 'D:\来料\Disc01' -Output 'D:\成品\Disc01.iso' -VolumeLabel 'TITLE_DISC01'
```
