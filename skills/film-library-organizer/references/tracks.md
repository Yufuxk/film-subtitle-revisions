# 轨道、字幕与标签

## 音视频及字幕轨

视频排在最前，其次音频、字幕。主视频名按 `编码.分辨率`，例如 `HEVC.2160P`、`AVC.1080P`、`x265.1080P`。在多角度或画中画中如何保留，先明确主视频及每条辅助视频用途。

默认保留所有音频，包括兼容轨、正式语言配音、评论与视觉障碍解说。最高质量的原语主混音排第一。比较来源、声道、无损、对象音频、采样率、位深和音轨实际用途。自动排序可用语言及规格，原版混音与兼容混音冲突时通过 `preferred` 或 `order` 明确。音轨名为 `Japanese.FLAC`、`English.TrueHD.Atmos` 等，确认的评论轨后接 `.AC`，视觉障碍解说后接 `.AD`。其他语言用英文名称。

正片字幕顺序为简体双语、简体单语、原语官方字幕、其他。命名如 `ASS.简日双语`、`ASS.简英双语`、`ASS.简体中文`、`SRT.简体中文`、`PGS.BD.日本语`、`PGS.BD.英语`、`PGS.中文`。保留片源原语外的字幕由任务范围决定。

- 普通现成视频的 `subtitlePolicy: "keep"` 保留既有字幕。用户要求按库规范筛原盘时用 `"disc"`，先核实官方原语 PGS 或 DVD VobSub，默认保留一条完整官方原语轨，去掉繁体和短时轴轨。显式保留的简体中文等可另外列出。
- 对 PGS/VobSub 先看事件数、首末时间与正文覆盖，区分完整字幕、强制画面字、SDH、评论或歌词。语言标签无法证明简繁和双语。需要辨别时可提取图像，按多个时间点抽样用已可用的 Tesseract OCR，并用 Subtitle Edit 辅助核验，保留原图像字幕格式。证据不足时不要标成已确认的字幕。原盘确实没有完整原语时，在报告说明。
- 对 ASS/SSA 逐条审阅全部 `Dialogue`。区分正文、注释、绘图、画面字、歌词。日文仅出现在 OP/ED 时不能据此把正文归为简日双语。简繁或双语不能完全从原文件名或 `chi` 判断。

每种类型第一轨 `default=yes`，其余默认关闭。唯一视频或音轨 `forced=no`；多轨时该类型第一轨 `forced=yes`。第一字幕轨默认兼强制，哪怕只有一条。轨道用 MKVToolNix 的 `-J` Track ID 选择，用 ffprobe 查物理码流。既有视频名和 M2TS 的 PID 不是 Track ID。

## 开始内封前

读取本机 `process-subtitles-safely`。涉及 ASS/SSA 时另外读取 `ASS 字幕工程制作` 的格式和验证规范。清理对象限于正文外可见字幕事件，不清理工程 Comment、模板、元数据中的原制作署名、作品自身片头片尾演职员表或片中艺术内容。

1. 对确定用于内封的每个 ASS/SSA/SRT 执行全事件审计。已有封装里的目标轨可以先用 `mkvextract` 提取，再通过明确的 Track ID 换入审阅后副本。
2. 读全部事件和候选周围至少 3–5 条，必要时对时间轴或画面。只标记明确是字幕组成员表、制作/发布/免责声明或无关水印的事件。对混合正文与署名、疑似剧情文本、OP/ED、屏幕翻译和不确定项保留并说明。候选标记用于定位，脚本无关键词自动删除。
3. 按审计 JSON 填审阅清单，写出收据。无删除项时使用空数组，封装引用原件。存在删除项时写到新的工作副本，保留源编码、BOM、换行与其他原字节。
4. 用 `reviewReceipt` 内封。若需字体附件，按 ASS 实际样式和 `\fn` 引用核对字体内部名称，避免仅凭文件名。写后核对附件名、大小、章节、目标字幕与显示效果。

```powershell
.\scripts\Prepare-FilmSubtitle.ps1 Audit -Path 'D:\字幕\E01.ass' -Audit 'D:\工作\E01-audit.json'
.\scripts\Prepare-FilmSubtitle.ps1 Prepare -Path 'D:\字幕\E01.ass' -Review 'D:\工作\E01-review.json' -Output 'D:\工作\E01-clean.ass' -Receipt 'D:\工作\E01-receipt.json'
```

审核清单使用下列字段。哈希和事件行号均从审计 JSON 原样复制，`ambiguous` 可列出疑点。无 BOM 的旧编码须在两步传同一个可靠的 `-CodePage`，例如 GB18030 为 `54936`。文件格式不规范且无法按完整事件边界解析时，依据字幕技能作最小人工审阅与修正后再检测。

```json
{
  "version": 1,
  "reviewed": true,
  "sourceSha256": "从审计 JSON 复制 sourceSha256",
  "remove": [
    {"line": 513, "sha256": "从相应事件复制 sha256", "reason": "已确认独立成行的字幕组发布说明"}
  ],
  "ambiguous": []
}
```

## 无损封装清单

```json
{
  "version": 1,
  "outputRoot": "D:/影片/待入库",
  "libraryLayout": true,
  "jobs": [
    {
      "source": "D:/影片/来料/E01.mkv",
      "mode": "remux",
      "kind": "Series",
      "title": "作品",
      "year": 2020,
      "season": 1,
      "episode": 1,
      "sourceType": "BlueRay",
      "processing": ["BDRip"],
      "videoLabel": "x265",
      "originalLanguage": "jpn",
      "tracks": [{"id": 1, "preferred": true}, {"id": 2, "role": "AC"}],
      "subtitles": [{"reviewReceipt": "E01-receipt.json", "class": "简日双语"}],
      "fonts": ["D:/字体/已核对.otf"]
    }
  ]
}
```

现有 MKV 附件及章节默认保留。可提供章节 XML 的 `chapters` 路径。`tracks` 支持显式指定 `drop`、`name`、`language`、`languageName`、`audioLabel`、`videoLabel`、`resolution`、`role`、`class`、`preferred`、`order`、`default`、`forced`。字幕可用同样的命名和标记字段。容器有时包含非 AVS 数据轨，明确核对其用途和是否可省略，再使用 `allowUnmappedData`。通用格式可正常盘点和改名。特定容器的流转换须确认 MKVToolNix 兼容，切勿用转码伪装 REMUX。

## MKV 标签

新重封装默认清空 Segment Title、全局 Tag 和 Track Tag，`clearTags: false` 用于需要保留的任务。轨道显示名、语言、默认/强制位、章节名、字体附件，以及容器的封装工具信息属于不同字段。

已有 MKV 只清理标签可使用 `Clear-FilmMkvTags.ps1 -Path 'D:\成品\影片.mkv'`。核对后加 `-Execute` 才原地修改。多个路径可传数组；目录默认仅当前层，需要时传 `-Recurse`。脚本复核清理结果及音视频、字幕、章节和附件结构。
