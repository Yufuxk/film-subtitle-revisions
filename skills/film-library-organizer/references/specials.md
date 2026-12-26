# 特典

只有本次请求包含特典整理时才扫描特典。特典脚本默认生成原地改名清单，按需要可指定独立归档目录或 `-Mode remux`。内部轨道规则和字幕预审依然适用。

## 大集数

剧集优先核对 [TMDB Season 0](https://developer.themoviedb.org/reference/tv-season-details)。按内容匹配 TMDB 条目，原盘的短片序号和片名只能辅助核对。已确认的对应文件直接使用 TMDB 集号，为尚未取得的 TMDB 特别篇保留对应号码。已入库时沿用经验证且与 TMDB 无冲突的编号。其他文件从起始号补入空号。

| 余项优先级 | 文件夹及文件名 |
| --- | --- |
| 1 | `《OVAs》`、`《OADs》`，剧集只有 `S00Exx`，无 `.OVA.01` 或 `.OAD.01`。电影保留类型和小集数 |
| 2 | `《SPs》` 中经内容确认的正片型特别篇，映射设 `category: "StorySP"`，文件名写 `.SP.xx` |
| 3 | `《NCOP&ED》`，从第一首 OP 开始按 OP 与 ED 交替，任一类排完后接另一类余项。OP、ED 归属依已核对内容的原名，文件时长和大小不是判据 |
| 4 | 普通 `《SPs》` 及子类，使用 `.SP.xx` 或 `.SP.IV.xx` |
| 5–8 | `《PVs》` → `《MENUs》` → `《INFOs》` → `《NEXT》`，写 `.PV.xx`、`.MENU.xx`、`.INFO.xx`、`.NEXT.xx` |

电影特典全部省略 `S00E`，包含影像和已明确要求处理的 ISO。对每个实际书写类型分别分配小集数。`SP.IV` 和 `SP` 独立从 01 开始，正片型 SP 与普通 SP 共用 `SP` 小集数。脚本内默认是自然数顺序，可以为实际播出或盘片顺序覆写 `order`。使用 `-Renumber` 才重算已有大/小集数。

《路人女主 Fine》的 `IV` 对应首映日舞台问候，发行方列有约 30 分钟版本。VCB-Studio 也使用 `IV` 泛指真人节目、采访、舞台活动或制作花絮。明确是预告、MV 或 NC 片段仍按真实内容识别。没有确认入库习惯的子类先收录证据，不批量创造符号。 [Aniplex 发行说明](https://www.aniplex.co.jp/news/detail/?id=54713) · [VCB-Studio 整理规范](https://github.com/vcb-s/VCB-S_Collation/blob/master/%E8%A7%86%E9%A2%91%E5%92%8C%E5%AD%97%E5%B9%95%E6%95%B4%E7%90%86%E8%A7%84%E8%8C%83.md)

`《CDs》`、`《Scans》` / `《SCANs》`、Booklets、Fonts 和字幕库存排除出视频改名。未知目录中的影片需要明确映射。已整理的旧目录和罕见编号如进击的巨人 OAD 小目录，先沿用可靠绑定。自定义目录中多个文件不能用相近时长猜集数。

## 示例

```text
月色真美.2017.S00E01.BlueRay.BDRip.REMUX.1080P.x265.FLAC.mkv
月色真美.2017.S00E17.NEXT.01.BlueRay.BDRip.REMUX.1080P.x265.DTS.mkv
路人女主的养成方法 Fine.2019.SP.IV.01.BlueRay.BDRip.REMUX.1080P.x265.AAC.mkv
蓦然回首.2024.SP.01.BlueRay.iso
```

示例展示新规则。素材技术字段以探测及已确认来源为准，旧名只读对照。没有确认已重封装的文件不自动写 `REMUX`。同批可以混有 MP4、MKV、M2TS 等，逐条保留扩展名，已确认的来源与编码器可逐条覆写。

```powershell
.\scripts\New-SpecialsManifest.ps1 -Root 'D:\影片\0.《Specials》' -Manifest 'D:\工作\特典.json' -Title '剧集名' -Year 2020 -SourceType BlueRay -Map 'D:\工作\匹配.json' -TmdbSeasonFile 'D:\工作\tmdb-season-0.json'
.\scripts\Organize-Film.ps1 Plan -Manifest 'D:\工作\特典.json' -Plan 'D:\工作\特典计划.json'
```

电影使用 `-Kind Movie` 并省去 Season 0。用 `-IncludeIso` 明确包括已存在的镜像文件，更改镜像文件名与创建镜像是各自独立的操作。用 `-OutputRoot` 可以归档到另一目录。`-TmdbSeasonFile` 接收官方 Season 0 JSON，也可在映射中填写经核对的保留集号。映射中的 `path` 相对于特典根。

```json
{
  "reservedEpisodes": [6],
  "files": [
    {"path": "《OVAs》/附录.mkv", "tmdbEpisode": 2},
    {"path": "《SPs》/正片加映.mkv", "category": "StorySP"},
    {"path": "《SPs》/映像特典.mkv", "subtype": "IV", "order": 1},
    {"path": "《NCOP&ED》/00006.m2ts", "category": "NCED"},
    {"path": "《PVs》/联网宣传.mp4", "sourceType": "WEB-DL"}
  ]
}
```
