---
name: film-library-organizer
description: 按用户的影视库规范整理电影、剧集和特典。用于盘点和批量改名、归档、无损重封装、轨道与 MKV 标签整理、内封字幕、已可读取的 BD/UHD/DVD 提取，以及明确要求的蓝光 ISO 打包。支持 WEB-DL、BDRip、电视录制、自有视频等多种来源。
---

# 影片资源整理

先确定此次操作和输入范围。读 [影视库规范](references/library.md) 确认片名、年份、目录、来源和命名。用户本次指示优先，保留既有成品的可靠信息。无法从元数据、内容或库样本确认的决定，通过提问框询问。

| 请求 | 入口 |
| --- | --- |
| 盘点视频、批量改名、复制、移动归档 | [PowerShell 用法](references/workflow.md) · `Organize-Film.ps1` |
| 无损封装、字幕字体、轨道排序、默认/强制、标题和 Tag | [轨道与字幕](references/tracks.md) · `Organize-Film.ps1`、`Prepare-FilmSubtitle.ps1`、`Clear-FilmMkvTags.ps1` |
| 特典分类、TMDB 特别篇与双层编号 | [特典](references/specials.md) · `New-SpecialsManifest.ps1` |
| BD/UHD/DVD 识别和提取，明确要求时制作 ISO | [原盘与镜像](references/disc.md) · `Invoke-FilmDisc.ps1` |

常规批次先探测，再写 JSON 清单，生成旧名到新名及轨道预览，核对后执行冻结计划并复核成品。普通正片任务不扫描特典。用户只要求特典改名时保留原扩展名与码流。需要审核特典改名映射，用户明确要求直接执行时可连续生成和应用计划。

REMUX 只使用码流复制，原盘和原字幕作为只读输入。用户要求内封时，先逐条检查目标字幕，按 `process-subtitles-safely` 及 ASS/SSA 适用的 `ASS 字幕工程制作` 规则处理。审阅并剔除明确的非正文制作、发布等标注，保留正文、画面翻译、OP/ED 和有歧义的内容。仅内封已审阅原件或验证后的工作副本。

OpenList 和同库作品作为命名依据。读取当前任务所需目录，使用用户授权的连接，不在技能或清单保存凭据。结尾交付实际产物、映射、轨道或字幕处理结果及仍待验证的项目。
