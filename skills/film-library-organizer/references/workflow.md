# PowerShell 工作流

要求 PowerShell 7.2+。以下命令在技能目录运行。也可以用脚本绝对路径从其他目录调用。相对素材路径按所属清单解析，生成的预览保存绝对路径。

## 扫描、清单、预览与执行

```powershell
Get-Help .\scripts\Organize-Film.ps1
.\scripts\Organize-Film.ps1 Inspect -Path 'D:\影片\来料' -Plan 'D:\工作\素材.json'
.\scripts\Organize-Film.ps1 Manifest -Path 'D:\影片\来料' -Manifest 'D:\工作\批次.json' -OutputRoot 'D:\影片\待入库' -Title '作品中文名' -Year 2020 -Kind Series -Mode copy -SourceType WEB-DL -LibraryLayout
.\scripts\Organize-Film.ps1 Plan -Manifest 'D:\工作\批次.json' -Plan 'D:\工作\预览.json'
.\scripts\Organize-Film.ps1 Apply -Plan 'D:\工作\预览.json'
.\scripts\Organize-Film.ps1 Apply -Plan 'D:\工作\预览.json' -Execute -HashCopies
```

省略 `-Recurse` 时只看当前目录。快捷电影清单需选单个文件。分集快捷清单读取现有明确的 `SxxExx`，或用已验证的 `-Season 1 -FirstEpisode 4` 按自然序生成。混合来源、版本、未连续分集、不同轨道处理、不同季名适合直接编辑 JSON。已经存在可靠成品名时可填完整 `outputName`。技术字段或者来源尚未确认时，在报告里标注，必要时使用 `nameTech: false` 暂时只整理身份和已知部分。

| 清单字段 | 作用 |
| --- | --- |
| 顶层 `version: 1`、`outputRoot`、`libraryLayout`、`jobs` | 指定根目录和待处理文件。启用库布局即从 `0.MoviesData` 或 `1.EpisodeData` 开始组织 |
| `source`、`mode`、`kind` | 文件路径、`copy` / `move` / `remux`、`Movie` / `Series` |
| `title`、`year`、`season`、`episode`、`seasonTitle` | 作品与季集；季和集用于剧集 |
| `sourceType`、`processing`、`edition`、`videoLabel`、`features`、`resolution` | 实际来源、处理历史数组、版本及已确认的技术命名覆写 |
| `titleFolder`、`specialFolder`、`relativeOutput`、`inPlace` | 作品目录覆写、特典子目录、输出根下相对目录、原地改名。原地只用于 `move` |
| `companions` | 数组，如 `[{"path":"E01.zh.ass","suffix":".简体中文.ass"}]`。默认与主文件同行。使用伴随项的 `relativeOutput` 可从批次根另写到 `2.SubtitleData/1.EpisodeSubtitleData/《作品》/正片` 等位置。也可用 `outputName` 保留字体或资料原名 |
| `outputName` | 明确指定目标叶子名及真实扩展名，可用于 STRM、旧名称、特殊版本 |

生成计划时检验同名、来源重叠及素材大小；写前重新检查大小和最后修改时间。归档时绝不覆盖现有文件。冲突旧名若恰好也是另一个目标，优先先输出到空目录，再按核对后的映射迁移。若只剩大小写变化，保留 Windows 当前路径大小写并在计划中说明。复制可用 `-HashCopies` 做 SHA-256 对照。封装走同盘暂存，检查通过后才发布最终名，失败的暂存件和对应日志保留排查。

续跑前按清单核对所有已完成产物，给未完成项另建预览。避免用打开已存在输出的方式重试。超过数 GB 的批次从独立终端运行，保留日志并轮询进程、产物和空间。每个分集、轨道或版本的不确定状态都记入计划。

软件路径集中在 `scripts/Profile.psd1`。设置中的有效路径优先，其次 PATH。只确认当前任务所需工具。发现旧版 MKVToolNix 对现代编解码规格支持不足时，登记已验证的兼容版本；改名和复制仍可独立运行。脚本不会自动下载字幕、媒体、应用或字体。

## 验证脚本

```powershell
.\scripts\Test-FilmWorkflow.ps1 -Output 'D:\工作\影片脚本回归-01' -Count 64 -Seed 5244
```

测试依赖本机 FFmpeg、ffprobe 和 MKVToolNix。使用新的工作目录，生成短测试图和合成测试音，输出源哈希、各批次计划、封装日志与 `test-report.json`。
