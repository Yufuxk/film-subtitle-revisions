#Requires -Version 7.2
Import-Module (Join-Path $PSScriptRoot 'FilmTools.psm1')
$ErrorActionPreference = 'Stop'

function Get-TrackSignature {
    param($Stream)
    [ordered]@{
        codec=$Stream.codec_name; profile=$Stream.profile; width=$Stream.width
        height=$Stream.height; channels=$Stream.channels; sampleRate=$Stream.sample_rate
        colorTransfer=$Stream.color_transfer; colorPrimaries=$Stream.color_primaries
        features=@(Get-FilmFeatures $Stream)
    }
}

function New-FilmTrack {
    param($Stream, $Track, $Edit, $Profile, $Job, [int]$InputNumber, [string]$ExternalPath)
    $type = $Stream.codec_type
    $language = Get-FilmLanguage ($Edit.language ?? $Stream.tags.language ?? $Track.properties.language) $Profile
    $codec = $null
    $name = $null
    $class = $Edit.class
    $role = $Edit.role
    $sourceName = $Stream.tags.title ?? $Track.properties.track_name
    switch ($type) {
        'video' {
            $codec = Get-FilmVideoLabel $Stream $Profile ($Edit.videoLabel ?? $Job.videoLabel)
            $name = "$codec.$($Edit.resolution ?? "$($Stream.height)P")"
        }
        'audio' {
            $codec = Get-FilmAudioLabel $Stream $Profile $Edit.audioLabel
            if (!$role -and $sourceName -match '\.(AC|AD)$') { $role = $Matches[1].ToUpperInvariant() }
            if ($role -and $role -notin 'AC','AD') { throw "未知音轨用途：$role" }
            $languageName = $Edit.languageName ?? $Profile.LanguageNames[$language]
            if (!$languageName) { $languageName = [Globalization.CultureInfo]::GetCultures('NeutralCultures') |
                Where-Object ThreeLetterISOLanguageName -eq $language | Select-Object -First 1 -ExpandProperty EnglishName }
            if (!$languageName -and !$Edit.name) { throw "请为 $language 的音轨填写 languageName 或 name。" }
            $name = @($languageName; $codec; if ($role) { $role }) -join '.'
        }
        'subtitle' {
            $codec = $Profile.SubtitleLabels[$Stream.codec_name] ?? $Stream.codec_name.ToUpperInvariant()
            if (!$class -and $sourceName -match '简日双语|简英双语|简体双语|简体中文|繁体中文') { $class = $Matches[0] }
            if ($class -and $class -notin @($Profile.SubtitleOrder + @('繁体中文','短时轴'))) { throw "未知字幕分类：$class" }
            if ($class -in '简体中文','简日双语','简英双语','简体双语','繁体中文' -and !$Edit.language) { $language = 'chi' }
            $languageLabel = switch ($language) {
                'jpn' { '日本语' }; 'eng' { '英语' }; 'chi' { '中文' }
                default { $Profile.LanguageNames[$language] ?? $language }
            }
            if ($class -eq '官方原语' -and $codec -eq 'PGS') { $name = "PGS.BD.$languageLabel" }
            elseif ($class -in '简体中文','简日双语','简英双语','简体双语','繁体中文') { $name = "$codec.$class" }
            elseif ($sourceName) { $name = $sourceName }
            else { $name = "$codec.$languageLabel" }
            if ($ExternalPath -and $language -eq 'und') { throw "外部字幕须填写实际语言或已确认的中文分类：$ExternalPath" }
        }
    }
    [ordered]@{
        input=$InputNumber; inputPath=$ExternalPath; id=$Track.id; probeIndex=$Stream.index; type=$type
        codecLabel=$codec; name=($Edit.name ?? $name); language=$language; class=$class; role=$role
        rank=($Edit.order ?? 0); preferred=[bool]$Edit.preferred
        defaultOverride=$Edit.default; forcedOverride=$Edit.forced; codecId=$Track.properties.codec_id
        signature=(Get-TrackSignature $Stream)
        lossless=($codec -match '^(FLAC|ALAC|LPCM|TrueHD|MLP|WavPack|DTS-HD\.MA)(\.|$)')
        channels=[int]$Stream.channels; bitDepth=[int]$Stream.bits_per_raw_sample; sampleRate=[int]$Stream.sample_rate
    }
}

function New-FilmRemux {
    param($Job, $Probe, $Profile, [string]$Source, [string]$Base, [string]$FFprobe, [string]$MkvMerge)
    $mkv = Get-FilmMkvInfo $Source $MkvMerge
    $inputs = [Collections.Generic.List[object]]::new()
    $tracks = [Collections.Generic.List[object]]::new()
    $dropped = [Collections.Generic.List[object]]::new()
    $inputs.Add((Get-FilmStamp $Source))
    $original = Get-FilmLanguage $Job.originalLanguage $Profile
    $policy = $Job.subtitlePolicy ?? 'keep'
    if ($policy -notin 'keep','disc') { throw "subtitlePolicy 只支持 keep 或 disc：$Source" }
    if ($policy -eq 'disc' -and $original -eq 'und') { throw "原盘字幕策略需要已确认的 originalLanguage：$Source" }
    $edits = @{}
    foreach ($edit in $Job.tracks) {
        if ($null -eq $edit.id -or $edits.ContainsKey([int]$edit.id)) { throw "缺少或重复的 mkvmerge Track ID：$Source" }
        if (@($mkv.tracks | Where-Object id -eq $edit.id).Count -ne 1) { throw "轨道 ID $($edit.id) 不在输入中：$Source" }
        $edits[[int]$edit.id] = $edit
    }
    $streams = @(Get-FilmStreams $Probe)
    $pictureStreams = @($Probe.streams | Where-Object { $_.disposition.attached_pic -or $_.disposition.timed_thumbnails })
    if ($pictureStreams.Count -gt 0) { throw "含有封面或缩略图流，请先明确其保留方式：$Source" }
    $unmapped = @($Probe.streams | Where-Object { $_.codec_type -notin 'video','audio','subtitle','attachment' })
    if ($unmapped.Count -gt 0 -and !$Job.allowUnmappedData) { throw "存在不能自动映射的数据轨，请核对后用 allowUnmappedData 明确放弃：$Source" }
    foreach ($type in 'video','audio','subtitle') {
        $probeTracks = @($streams | Where-Object codec_type -eq $type)
        $mkvType = if ($type -eq 'subtitle') { 'subtitles' } else { $type }
        $mkvTracks = @($mkv.tracks | Where-Object type -eq $mkvType)
        if ($mkvTracks.Count -ne $probeTracks.Count) { throw "ffprobe 与 mkvmerge 的 $type 轨道数不一致，请先核对输入格式：$Source" }
        for ($i=0; $i -lt $mkvTracks.Count; $i++) {
            $track = $mkvTracks[$i]
            $stream = $probeTracks[$i]
            if ($track.properties.program_number -and $null -ne $track.properties.stream_id) {
                $samePid = @($probeTracks | Where-Object {
                    $_.id -match '^0x[0-9a-f]+$' -and [Convert]::ToInt32($_.id.Substring(2),16) -eq $track.properties.stream_id
                })
                if ($samePid.Count -ne 1) { throw "传输流 PID 无法唯一对应轨道 $($track.id)：$Source" }
                $stream = $samePid[0]
            }
            $edit = $edits[[int]$track.id]
            if ($edit.drop) { $dropped.Add(@{ id=$track.id; codec=$stream.codec_name; reason='清单明确排除' }); continue }
            $item = New-FilmTrack $stream $track $edit $Profile $Job 0
            if ($policy -eq 'disc' -and $type -eq 'subtitle') {
                if ($item.class -in '繁体中文','短时轴') {
                    $dropped.Add(@{id=$track.id; codec=$stream.codec_name; reason=$item.class}); continue
                }
                if (!$item.class -and ($item.language -eq 'chi' -or $item.language -eq $original)) {
                    throw "先确认字幕轨道 $($track.id) 的正文类别、完整性和来源，或在清单中明确排除：$Source"
                }
                if (!$item.class) {
                    $dropped.Add(@{id=$track.id; codec=$stream.codec_name; reason='原盘字幕筛选'}); continue
                }
            }
            $tracks.Add($item)
        }
    }
    $official = @($tracks | Where-Object class -eq '官方原语')
    if ($policy -eq 'disc' -and ($official.Count -gt 1 -or @($official | Where-Object {
        $_.language -ne $original -or $_.codecLabel -notin 'PGS','VobSub'
    }).Count -gt 0)) { throw "原盘字幕策略最多保留一条经确认的原语官方 PGS 或 DVD VobSub：$Source" }
    foreach ($sub in $Job.subtitles) {
        if (!$sub.reviewReceipt) { throw '内封字幕须先通过 Prepare-FilmSubtitle.ps1 审核，并填写 reviewReceipt。' }
        $receiptPath = Get-FilmPath $sub.reviewReceipt $Base
        $receipt = Read-FilmJson $receiptPath
        if ($receipt.version -ne 1 -or $receipt.reviewed -ne $true -or !$receipt.path) { throw "字幕审核收据无效：$receiptPath" }
        $path = Get-FilmPath ($sub.path ?? $receipt.path) $Base
        if ($path -ine $receipt.path -or (Get-FileHash -LiteralPath $path).Hash -ne $receipt.sha256) {
            throw "内封字幕与已审核文件不一致：$path"
        }
        if ([IO.Path]::GetExtension($path) -notin '.ass','.ssa','.srt') { throw "外部字幕须为 ASS、SSA 或 SRT：$path" }
        $inputStamp = Get-FilmStamp $path
        $subMkv = Get-FilmMkvInfo $path $MkvMerge
        $subProbe = Get-FilmProbe $path $FFprobe
        if ($subMkv.tracks.Count -ne 1 -or $subMkv.tracks[0].type -ne 'subtitles' -or $subProbe.streams.Count -ne 1) {
            throw "无法唯一识别外部字幕轨道：$path"
        }
        if (!$sub.class -and $sub.language -in 'chi','zho','zh') { throw "请先分类中文外部字幕：$path" }
        $item = New-FilmTrack $subProbe.streams[0] $subMkv.tracks[0] $sub $Profile $Job $inputs.Count $path
        if ($receipt.bomBytes -eq 0 -and $receipt.codePage -and $receipt.codePage -ne 65001) {
            $item.charset = switch ($receipt.codePage) {
                54936 { 'GB18030' }; 936 { 'GBK' }; 950 { 'BIG5' }; 932 { 'SHIFT_JIS' }
                1252 { 'WINDOWS-1252' }; default { throw "需要在清单中登记此字幕编码的名称：$($receipt.codePage)" }
            }
        }
        if ($policy -eq 'disc' -and $item.class -in '繁体中文','短时轴','官方原语') { throw "外部字幕类别与原盘字幕策略冲突：$path" }
        $tracks.Add($item)
        $inputs.Add($inputStamp)
    }
    $video = @($tracks | Where-Object type -eq 'video' | Sort-Object { !$_.preferred },rank,probeIndex)
    if (!$video.Count -or ($video.Count -gt 1 -and @($video | Where-Object preferred).Count -ne 1)) {
        throw "请保留主视频。存在多视频轨道时，指定一条 preferred 或明确排除其他视频：$Source"
    }
    $audio = @($tracks | Where-Object type -eq 'audio' | Sort-Object { !$_.preferred },rank,
        { [bool]$_.role }, { $original -ne 'und' -and $_.language -ne $original },
        @{Expression='lossless';Descending=$true}, @{Expression='channels';Descending=$true},
        @{Expression='bitDepth';Descending=$true}, @{Expression='sampleRate';Descending=$true},probeIndex)
    $subtitle = @($tracks | Where-Object type -eq 'subtitle' | Sort-Object { !$_.preferred },rank,
        { $index = [array]::IndexOf($Profile.SubtitleOrder, $_.class)
          if ($index -lt 0) { $Profile.SubtitleOrder.Count } else { $index } },input,probeIndex)
    foreach ($group in @(@{items=$video}, @{items=$audio}, @{items=$subtitle})) {
        for ($i=0; $i -lt $group.items.Count; $i++) {
            $item = $group.items[$i]
            $item.default = $item.defaultOverride ?? ($i -eq 0)
            $item.forced = $item.forcedOverride ?? ($i -eq 0 -and ($item.type -eq 'subtitle' -or $group.items.Count -gt 1))
        }
    }
    $chapterFile = $null
    if ($Job.chapters) {
        $chapterFile = Get-FilmStamp (Get-FilmPath $Job.chapters $Base)
        $inputs.Add($chapterFile)
        [xml]$xml = Get-Content -LiteralPath $chapterFile.path -Raw -Encoding utf8
        if (!$xml.SelectNodes('//ChapterAtom').Count) { throw "章节 XML 缺少 ChapterAtom：$($chapterFile.path)" }
        $chapterCount = $xml.SelectNodes('//ChapterAtom').Count
    } else { $chapterCount = @($Probe.chapters | Where-Object { $null -ne $_ }).Count }
    $fonts = @(
        foreach ($font in $Job.fonts) {
            $stamp = Get-FilmStamp (Get-FilmPath $font $Base)
            $mime = switch ([IO.Path]::GetExtension($stamp.path).ToLowerInvariant()) {
                '.ttf' { 'application/x-truetype-font' }; '.ttc' { 'application/x-truetype-font' }
                '.otf' { 'application/vnd.ms-opentype' }; default { throw "未知字体附件格式：$($stamp.path)" }
            }
            $inputs.Add($stamp)
            @{path=$stamp.path; name=[IO.Path]::GetFileName($stamp.path); size=$stamp.bytes; mime=$mime}
        }
    )
    $attachmentSource = @($mkv.attachments | Where-Object { $null -ne $_ } | ForEach-Object {
        @{name=$_.file_name; size=$_.size; mime=$_.content_type}
    })
    foreach ($font in $fonts) {
        if (@(($attachmentSource + $fonts) | Where-Object name -ieq $font.name).Count -gt 1) {
            throw "附件同名，请核对后只保留一项字体：$($font.name)"
        }
    }
    [ordered]@{
        inputs=$inputs.ToArray(); tracks=($video + $audio + $subtitle); dropped=$dropped.ToArray()
        chapterFile=$chapterFile.path; chapterCount=$chapterCount; sourceChapters=@($Probe.chapters)
        fonts=$fonts; attachments=($attachmentSource + $fonts); duration=$Probe.format.duration
        clearTags=($Job.clearTags ?? $true)
    }
}

function Invoke-FilmRemux {
    param($Plan, [string]$MkvMerge, [string]$FFprobe, [string]$Temporary, [string]$Log)
    $argsFile = "$Log.args.json"
    $order = ($Plan.tracks | ForEach-Object { "$($_.input):$($_.id)" }) -join ','
    $arguments = @('-o', $Temporary, '--track-order', $order)
    if ($Plan.clearTags) { $arguments += @('--title','','--disable-track-statistics-tags') }
    if ($Plan.chapterFile) { $arguments += @('--chapters',$Plan.chapterFile) }
    foreach ($font in $Plan.fonts) {
        $arguments += @('--attachment-name',$font.name,'--attachment-mime-type',$font.mime,'--attach-file',$font.path)
    }
    $inputs = @($Plan.inputs[0].path)
    $inputs += @($Plan.tracks | Where-Object input -gt 0 | Sort-Object input | ForEach-Object inputPath)
    for ($i=0; $i -lt $inputs.Count; $i++) {
        $local = @($Plan.tracks | Where-Object input -eq $i)
        if ($Plan.clearTags) { $arguments += @('--no-global-tags','--no-track-tags') }
        if ($i -eq 0 -and $Plan.chapterFile) { $arguments += '--no-chapters' }
        foreach ($type in 'video','audio','subtitle') {
            $ids = @($local | Where-Object type -eq $type | ForEach-Object id)
            $plural = if ($type -eq 'audio') { 'audio' } elseif ($type -eq 'subtitle') { 'subtitles' } else { 'video' }
            if ($ids.Count) {
                $selector = if ($type -eq 'subtitle') { '--subtitle-tracks' } else { "--$type-tracks" }
                $arguments += @($selector,($ids -join ','))
            } else { $arguments += "--no-$plural" }
        }
        foreach ($track in $local) {
            $prefix = "$($track.id):"
            if ($track.charset) { $arguments += @('--sub-charset',($prefix + $track.charset)) }
            $arguments += @('--track-name',($prefix + $track.name),'--language',($prefix + $track.language),
                '--default-track',($prefix + $(if ($track.default) { 'yes' } else { 'no' })),
                '--forced-track',($prefix + $(if ($track.forced) { 'yes' } else { 'no' })))
        }
        $arguments += $inputs[$i]
    }
    Write-FilmJson $argsFile $arguments
    & $MkvMerge "@$argsFile" 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $Log | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "mkvmerge 返回 $LASTEXITCODE，请查看 $Log。暂存件：$Temporary" }

    $final = Get-FilmMkvInfo $Temporary $MkvMerge
    $probe = Get-FilmProbe $Temporary $FFprobe
    $streams = @(Get-FilmStreams $probe)
    if ($final.container.type -ne 'Matroska' -or $final.tracks.Count -ne $Plan.tracks.Count -or $streams.Count -ne $Plan.tracks.Count) {
        throw "成品容器或轨道数量与计划不一致：$Temporary"
    }
    for ($i=0; $i -lt $Plan.tracks.Count; $i++) {
        $expected = $Plan.tracks[$i]
        $actual = $final.tracks[$i].properties
        $actualSignature = Get-TrackSignature $streams[$i]
        $type = $streams[$i].codec_type
        if ($type -ne $expected.type -or ($expected.codecId -and $expected.codecId -ne $actual.codec_id) -or
            $actual.track_name -cne $expected.name -or $actual.language -ne $expected.language -or
            [bool]$actual.default_track -ne $expected.default -or [bool]$actual.forced_track -ne $expected.forced) {
            throw "第 $($i+1) 条成品轨道的类型、编码或属性与计划不一致：$Temporary"
        }
        foreach ($field in 'codec','profile','width','height','channels','sampleRate','colorTransfer','colorPrimaries','features') {
            # MKV 将 SSA 封装在 ASS 轨道族，ffprobe 可能用 ass 标识同一码流。
            if ($field -eq 'codec' -and $expected.signature.codec -eq 'ssa' -and $actualSignature.codec -eq 'ass') { continue }
            if (($actualSignature[$field] -join ',') -ne ($expected.signature[$field] -join ',')) {
                throw "第 $($i+1) 条轨道的 $field 与源不一致：$Temporary"
            }
        }
    }
    $chapterCount = if ($Plan.chapterFile) {
        [int](($final.chapters | Measure-Object -Property num_entries -Sum).Sum)
    } else { @($probe.chapters | Where-Object { $null -ne $_ }).Count }
    if ($chapterCount -ne $Plan.chapterCount) { throw "章节数量与计划不一致：$Temporary" }
    if (!$Plan.chapterFile) {
        for ($i=0; $i -lt $chapterCount; $i++) {
            if ([math]::Abs([double]$probe.chapters[$i].start_time - [double]$Plan.sourceChapters[$i].start_time) -gt 0.002) {
                throw "第 $($i+1) 章起点偏离源时间轴：$Temporary"
            }
        }
    }
    $foundAttachments = @($final.attachments | Where-Object { $null -ne $_ } | ForEach-Object { "$($_.file_name):$($_.size)" } | Sort-Object)
    $expectedAttachments = @($Plan.attachments | ForEach-Object { "$($_.name):$($_.size)" } | Sort-Object)
    if (($foundAttachments -join '|') -cne ($expectedAttachments -join '|')) { throw "附件名称或大小与计划不一致：$Temporary" }
    if ($Plan.clearTags -and ($final.container.properties.title -or $final.global_tags.Count -or $final.track_tags.Count)) {
        throw "成品仍含标题、全局标签或轨道 Tag：$Temporary"
    }
    if ($Plan.duration -and $probe.format.duration -and [math]::Abs([double]$probe.format.duration - [double]$Plan.duration) -gt 1) {
        throw "成品与源的容器时长相差超过 1 秒，请核对轨道时间覆盖：$Temporary"
    }
}

Export-ModuleMember -Function New-FilmRemux,Invoke-FilmRemux
