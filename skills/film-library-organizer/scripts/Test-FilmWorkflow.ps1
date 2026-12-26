#Requires -Version 7.2
<#
.SYNOPSIS
在全新目录生成随机短片，覆盖整理、无损封装、特典和字幕，输出 JSON 报告。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Output,
    [ValidateRange(16,256)][int]$Count=64,
    [int]$Seed=5244
)
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$false
Import-Module (Join-Path $PSScriptRoot 'FilmTools.psm1')
$profileData=Import-PowerShellDataFile (Join-Path $PSScriptRoot 'Profile.psd1')
$organize=Join-Path $PSScriptRoot 'Organize-Film.ps1'
$specials=Join-Path $PSScriptRoot 'New-SpecialsManifest.ps1'
$subtitle=Join-Path $PSScriptRoot 'Prepare-FilmSubtitle.ps1'
$cleanTags=Join-Path $PSScriptRoot 'Clear-FilmMkvTags.ps1'
$ffmpeg=(Get-Command ffmpeg -CommandType Application | Select-Object -First 1).Source
$ffprobe=Get-FilmTool $profileData ffprobe
$root=Get-FilmPath $Output (Get-Location).ProviderPath
if (Test-Path -LiteralPath $root) { throw "测试需要新输出目录：$root" }
$inputs=Join-Path $root 'sources'
[void][IO.Directory]::CreateDirectory($inputs)
$random=[Random]::new($Seed)
$passed=[Collections.Generic.List[string]]::new()
$cases=[Collections.Generic.List[object]]::new()

function Confirm {
    param([bool]$Condition,[string]$Label)
    if (!$Condition) { throw "测试未通过：$Label" }
    $passed.Add($Label)
}

function Confirm-Fails {
    param([scriptblock]$Run,[string]$Label,[string]$Pattern)
    try { & $Run | Out-Null }
    catch {
        if ($_.Exception.Message -notmatch $Pattern) { throw "失败原因不符合 $Label：$($_.Exception.Message)" }
        Confirm $true $Label
        return
    }
    throw "预期失败而成功：$Label"
}

function New-CaseSubtitle {
    param([string]$Format,[string]$Label,[bool]$Remove,[Text.Encoding]$Encoding)
    $path=Join-Path $inputs "$Label.$Format"
    if ($Format -eq 'ass') {
        $body=@(
            '[Script Info]'
            'ScriptType: v4.00+'
            'PlayResX: 320'
            'PlayResY: 180'
            ''
            '[V4+ Styles]'
            'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding'
            'Style: Main,Arial,20,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,1,0,2,10,10,10,1'
            ''
            '[Events]'
            'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text'
            'Comment: 0,0:00:00.00,0:00:00.00,Main,,0,0,0,template,工程注释'
            'Dialogue: 0,0:00:00.00,0:00:00.20,Main,,0,0,0,,字幕组：模拟制作信息'
            'Dialogue: 0,0:00:00.24,0:00:00.64,Main,,0,0,0,,{\i1}制作是剧情的一部分,保留\Nこれは本文です'
            'Dialogue: 0,0:00:00.65,0:00:00.95,Main,,0,0,0,,{\k24}原创测试歌词'
        ) -join "`r`n"
    } else {
        $body=@(
            '1'; '00:00:00,000 --> 00:00:00,200'; '字幕组：模拟制作信息'; ''
            '6'; '00:00:00,240 --> 00:00:00,640'; '制作是剧情的一部分,保留'; ''
            '8'; '00:00:00,650 --> 00:00:00,950'; '画面文字与正文'
        ) -join "`n"
    }
    if (!$Remove) { $body=$body.Replace('字幕组：模拟制作信息','经审核的画面翻译') }
    [IO.File]::WriteAllText($path,$body,$Encoding)
    $audit=Join-Path $root "$Label.audit.json"
    $review=Join-Path $root "$Label.review.json"
    $receipt=Join-Path $root "$Label.receipt.json"
    $after=Join-Path $inputs "$Label-clean.$Format"
    & $subtitle Audit -Path $path -Audit $audit
    $report=Read-FilmJson $audit
    $events=@(if ($Remove) {
        $report.events | Where-Object { $_.visible -eq '字幕组：模拟制作信息' } |
            ForEach-Object { @{line=$_.line;sha256=$_.sha256;reason='模拟非正文制作信息'} }
    })
    Write-FilmJson $review @{version=1;reviewed=$true;sourceSha256=$report.sourceSha256;remove=$events}
    & $subtitle Prepare -Path $path -Review $review -Receipt $receipt -Output $after
    $done=Read-FilmJson $receipt
    Confirm ($done.removed -eq [int]$Remove -and (Get-FileHash -LiteralPath $path).Hash -eq $report.sourceSha256) "$Label 源字幕哈希与精确删除"
    if ($Remove) {
        $afterAudit=Join-Path $root "$Label.after.json"
        & $subtitle Audit -Path $after -Audit $afterAudit
        $final=Read-FilmJson $afterAudit
        Confirm ($final.bomBytes -eq $report.bomBytes -and $final.codePage -eq $report.codePage -and
            $final.eventCount -eq ($report.eventCount-1) -and $final.events.visible -match '制作是剧情的一部分') "$Label 正文和编码保留"
    } else { Confirm ($done.path -eq $path -and !(Test-Path -LiteralPath $after)) "$Label 零命中逐字节沿用" }
    @{reviewReceipt=$receipt;class=$(if ($Format -eq 'ass') { '简日双语' } else { '简体中文' })}
}

$ass=New-CaseSubtitle 'ass' '模拟字幕-A' $true ([Text.UTF8Encoding]::new($true))
$srt=New-CaseSubtitle 'srt' '模拟字幕-B' $true ([Text.UTF8Encoding]::new($false))
$unused=New-CaseSubtitle 'ass' '模拟字幕-C' $false ([Text.UnicodeEncoding]::new($false,$true))
$profiles=@(
    @{ext='mp4';video='libx264';audio='aac';mux=$true;source='WEB-DL';label='x264'}
    @{ext='mkv';video='libx264';audio='flac';mux=$true;source='BlueRay';label='x264';history=@('BDRip')}
    @{ext='mov';video='libx264';audio='aac';mux=$true;source='Camera';label='x264'}
    @{ext='webm';video='libvpx';audio='libvorbis';mux=$true;source='WEBRip'}
    @{ext='ts';video='mpeg2video';audio='ac3';mux=$true;source='HDTV'}
    @{ext='m2ts';video='libx264';audio='ac3';mux=$true;source='BlueRay'}
    @{ext='avi';video='mpeg4';audio='libmp3lame';mux=$false;source='DVDRip'}
    @{ext='mpg';video='mpeg2video';audio='mp2';mux=$false;source='DVD'}
    @{ext='wmv';video='wmv2';audio='wmav2';mux=$false;source='Archive'}
    @{ext='mkv';video='libx265';audio='flac';mux=$true;source='BlueRay';label='x265';history=@('BDRip')}
    @{ext='mkv';video='libaom-av1';audio='libopus';mux=$false;source='WEBRip';label='AV1'}
)
$sizes=@('160x90','240x136','320x180','352x192','384x216')
$jobs=@(
    for ($i=0; $i -lt $Count; $i++) {
        $p = if ($i -lt $profiles.Count) { $profiles[$i] } else { $profiles[$random.Next($profiles.Count)] }
        $size=$sizes[$random.Next($sizes.Count)]
        $color='{0:x6}' -f $random.Next(0xFFFFFF)
        $seconds=[string]::Format([Globalization.CultureInfo]::InvariantCulture,'{0:0.0}',1.2 + ($random.Next(13)/10.0))
        $hz=$random.Next(230,822)
        $name='[{0:D2}] 样本 ＆ 片源 S01E{0:D2}.{1}' -f ($i+1),$p.ext
        $path=Join-Path $inputs $name
        $silent=($i % 7 -eq 3 -and $p.ext -in 'mkv','mp4','mov','webm')
        $dual=(!$silent -and $i % 6 -eq 1 -and $p.ext -in 'mkv','mp4','mov')
        $args=@('-nostdin','-hide_banner','-v','error','-f','lavfi','-i',"color=c=0x${color}:s=${size}:r=24:d=$seconds")
        if (!$silent) { $args+=@('-f','lavfi','-i',"sine=frequency=${hz}:sample_rate=48000:duration=$seconds") }
        if ($dual) { $args+=@('-f','lavfi','-i',"sine=frequency=$($hz+120):sample_rate=48000:duration=$seconds") }
        $args+=@('-map','0:v:0','-threads:v','1','-c:v',$p.video)
        switch ($p.video) {
            'libx264' { $args+=@('-preset','ultrafast') }
            'libx265' { $args+=@('-preset','ultrafast','-x265-params','pools=1:frame-threads=1:log-level=error') }
            'libaom-av1' { $args+=@('-cpu-used','8','-crf','36') }
        }
        if (!$silent) { $args+=@('-map','1:a:0','-c:a',$p.audio,'-metadata:s:a:0','language=jpn') }
        if ($dual) { $args+=@('-map','2:a:0','-metadata:s:a:1','language=eng') }
        $args+=@('-metadata','title=模拟输入标题',$path)
        & $ffmpeg @args
        if ($LASTEXITCODE -ne 0) { throw "片源生成失败：$path" }
        $mode=if ($p.mux -and ($i -lt $profiles.Count -or $random.Next(4) -gt 0)) { 'remux' } else { 'copy' }
        $job=[ordered]@{
            source=$path; mode=$mode; kind='Series'; title='模拟影片 ＆ 回归'; year=2024
            season=1; episode=$i+1; seasonTitle='模拟影片 第一季'; sourceType=$p.source
            processing=@($p.history | Where-Object { $_ }); videoLabel=$p.label; originalLanguage='jpn'
            allowUnmappedData=($p.ext -in 'ts','m2ts')
        }
        if ($mode -eq 'remux' -and $i % 4 -eq 0) { $job.subtitles=@($ass,$srt) }
        if ($i -eq 0) {
            $subtitleReceipt=Read-FilmJson $ass.reviewReceipt
            $job.companions=@(@{path=$subtitleReceipt.path;suffix='.简日双语.ass';relativeOutput='2.SubtitleData/1.EpisodeSubtitleData/《模拟影片 ＆ 回归》/正片'})
        }
        $cases.Add(@{file=$path; bytes=(Get-Item -LiteralPath $path).Length; sha=(Get-FileHash -LiteralPath $path).Hash; kind=$p.ext; mode=$mode})
        $job
    }
)
$manifest=Join-Path $root 'matrix.json'
$plan=Join-Path $root 'matrix.plan.json'
$result=Join-Path $root 'organized'
Write-FilmJson $manifest @{version=1;outputRoot=$result;libraryLayout=$true;jobs=$jobs}
& $organize Plan -Manifest $manifest -Plan $plan
& $organize Apply -Plan $plan
Confirm (!(Test-Path -LiteralPath $result)) '完整计划预览未写媒体'
& $organize Apply -Plan $plan -Execute -HashCopies
$order=Read-FilmJson $plan
Confirm ($order.jobs.Count -eq $Count) '随机主文件数量'
Confirm (Test-Path -LiteralPath $order.jobs[0].companions[0].destination -PathType Leaf) '内封同时独立归档外挂字幕'
$frameChecks=0
foreach ($job in $order.jobs) {
    $record=$cases | Where-Object file -eq $job.inputs[0].path
    Confirm ((Get-FileHash -LiteralPath $record.file).Hash -eq $record.sha) "源哈希保留：$([IO.Path]::GetFileName($record.file))"
    Confirm ($job.destination -match '1\.EpisodeData.+S01E\d{2}') "目录与季集：$([IO.Path]::GetFileName($record.file))"
    if ($record.mode -eq 'copy') {
        Confirm ((Get-FileHash -LiteralPath $job.destination).Hash -eq $record.sha) "逐字节复制：$([IO.Path]::GetFileName($record.file))"
    } else {
        $after=Get-FilmProbe $job.destination $ffprobe
        Confirm (@(Get-FilmStreams $after).Count -eq $job.remux.tracks.Count -and
            $after.format.format_name -match 'matroska') "封装成品结构：$([IO.Path]::GetFileName($record.file))"
        if ($frameChecks -lt 8) {
            $decodedSource=@(& $ffmpeg -nostdin -v error -i $record.file -map 0:v:0 -f framemd5 - |
                Where-Object { $_ -notmatch '^#' } | ForEach-Object { ($_ -split ',')[-1].Trim() })
            $sourceExit=$LASTEXITCODE
            $decodedOutput=@(& $ffmpeg -nostdin -v error -i $job.destination -map 0:v:0 -f framemd5 - |
                Where-Object { $_ -notmatch '^#' } | ForEach-Object { ($_ -split ',')[-1].Trim() })
            Confirm ($sourceExit -eq 0 -and $LASTEXITCODE -eq 0 -and $decodedSource.Count -gt 0 -and
                ($decodedSource -join ',') -eq ($decodedOutput -join ',')) "解码视频帧逐帧哈希：$([IO.Path]::GetFileName($record.file))"
            $frameChecks++
        }
        if ($job.remux.tracks.type -contains 'subtitle') {
            $subtext=& $ffmpeg -nostdin -hide_banner -v error -i $job.destination -map 0:s:0 -f ass -
            Confirm ($LASTEXITCODE -eq 0 -and ($subtext -join ' ') -match '这是|これは' -and
                ($subtext -join ' ') -notmatch '模拟制作信息') "内封字幕正反差分：$([IO.Path]::GetFileName($record.file))"
        }
    }
}
Confirm-Fails { & $organize Apply -Plan $plan -Execute } '已存在目标拒绝再次写入' '目标已存在'

$unreviewed=Join-Path $root 'unreviewed.json'
$bad=@{}
foreach ($key in $jobs[0].Keys) { $bad[$key]=$jobs[0][$key] }
$bad.subtitles=@(@{path=$ass.reviewReceipt;class='简体中文'})
Write-FilmJson $unreviewed @{version=1;outputRoot=(Join-Path $root 'unreviewed');jobs=@($bad)}
Confirm-Fails { & $organize Plan -Manifest $unreviewed -Plan "$unreviewed.plan" } '拒绝未审核内封字幕' '须先通过'

$moved=Join-Path $root 'moved'
[void][IO.Directory]::CreateDirectory($moved)
$spRoot=Join-Path $root '0.《Specials》'
$spec=@(
    '《OVAs》/原版 OVA.mkv','《OADs》/OAD 2.mkv','《SPs》/剧情 SP.mkv',
    '《NCOP&ED》/OP10.mkv','《NCOP&ED》/ED2.mkv','《NCOP&ED》/OP2.mkv','《NCOP&ED》/ED10.mkv',
    '《NCOP&ED》/ED20.mkv','《SPs》/IV01.mkv','《SPs》/映像特典 02.mkv','《PVs》/01.mkv','《PVs》/10.mkv',
    '《MENUs》/Menu1.mkv','《INFOs》/Info1.mkv','《NEXT》/Next1.mkv',
    '《CDs》/此视频不在本批.mkv','《Scans》/不在本批.mkv'
)
$mkvSource=($cases | Where-Object kind -eq 'mkv' | Select-Object -First 1).file
foreach ($relative in $spec) {
    $file=Join-Path $spRoot $relative
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
    [IO.File]::Copy($mkvSource,$file)
}
[IO.File]::WriteAllText((Join-Path $spRoot '《NCOP&ED》/OP2.简体中文.srt'),'测试伴随文件')
$tmdb=Join-Path $root 'season-0.json'
Write-FilmJson $tmdb @{season_number=0;episodes=@(@{episode_number=2},@{episode_number=9})}
$spMap=Join-Path $root 'special-map.json'
Write-FilmJson $spMap @{files=@(@{path='《OADs》/OAD 2.mkv';tmdbEpisode=2},@{path='《SPs》/剧情 SP.mkv';category='StorySP'})}
$spManifest=Join-Path $root 'special-manifest.json'
& $specials -Root $spRoot -Manifest $spManifest -Title '模拟特典' -Year 2024 -SourceType BlueRay -Map $spMap -TmdbSeasonFile $tmdb
$spPlan=Join-Path $root 'special-plan.json'
& $organize Plan -Manifest $spManifest -Plan $spPlan
$allocation=Read-FilmJson $spManifest
Confirm (($allocation.jobs.episode -contains 2) -and ($allocation.jobs.episode -notcontains 9) -and $allocation.jobs.Count -eq 15) 'TMDB 编号命中和未用号保留，跳过 CDs、Scans'
Confirm (($allocation.jobs | Where-Object {$_.source -like '*剧情 SP.mkv'}).episode -eq 3) '正片型 SP 在 NCOP/NCED 之前'
$op=@($allocation.jobs | Where-Object specialTag -in 'NCOP','NCED')
Confirm ($op[0].source -like '*OP2.mkv' -and $op[1].source -like '*ED2.mkv' -and $op[4].source -like '*ED20.mkv') 'OP/ED 自然排序、交替与余项'
& $organize Apply -Plan $spPlan -Execute
Confirm (@(Get-ChildItem -LiteralPath (Join-Path $spRoot '《NCOP&ED》') -File -Filter '*NCOP.01*.srt').Count -eq 1) '特典伴随字幕跟随改名'
Confirm (Test-Path -LiteralPath (Join-Path $spRoot '《CDs》/此视频不在本批.mkv')) 'CDs 排除'
& $specials -Root $spRoot -Manifest "$spManifest.movie" -Title '模拟电影特典' -Year 2025 -Kind Movie -Mode copy -OutputRoot $moved -LibraryLayout -SourceType BlueRay
& $organize Plan -Manifest "$spManifest.movie" -Plan "$spPlan.movie"
$moviePlan=Read-FilmJson "$spPlan.movie"
Confirm (@($moviePlan.jobs | Where-Object destination -match 'S00E').Count -eq 0) '电影特典省略 S00E'

$tagFile=Join-Path $root '仅清理元数据.mkv'
Copy-Item -LiteralPath $mkvSource -Destination $tagFile
$tagBefore=(Get-FileHash -LiteralPath $tagFile).Hash
& $cleanTags -Path $tagFile
Confirm ((Get-FileHash -LiteralPath $tagFile).Hash -eq $tagBefore) '标签预览哈希不变'
& $cleanTags -Path $tagFile -Execute
$tagProbe=Get-FilmProbe $tagFile $ffprobe
Confirm (!$tagProbe.format.tags.title -and @(Get-FilmStreams $tagProbe).Count -gt 0) '容器标签清理与轨道保留'

$stale=Join-Path $root 'stale.mkv'
Copy-Item -LiteralPath $mkvSource -Destination $stale
$staleManifest=Join-Path $root 'stale.json'
$stalePlan=Join-Path $root 'stale.plan.json'
& $organize Manifest -Path $stale -Manifest $staleManifest -OutputRoot (Join-Path $root 'stale-output') -Title '计划过期' -Year 2024
& $organize Plan -Manifest $staleManifest -Plan $stalePlan
[IO.File]::SetLastWriteTimeUtc($stale,[datetime]::UtcNow.AddSeconds(-4))
Confirm-Fails { & $organize Apply -Plan $stalePlan -Execute } '拒绝执行过期计划' '素材在生成计划后有变化'

$summary=[ordered]@{
    seed=$Seed; media=$Count; remux=@($cases | Where-Object mode -eq remux).Count; copied=@($cases | Where-Object mode -eq copy).Count
    formats=@($cases | Group-Object kind | Sort-Object Name | ForEach-Object { @{extension=$_.Name;count=$_.Count} })
    specials=15; decodedVideoComparisons=$frameChecks; checks=$passed.Count; passed=$passed.ToArray()
}
Write-FilmJson (Join-Path $root 'test-report.json') $summary
Write-Output "通过 $($passed.Count) 项检查，随机片源 $Count 个，特典 15 个。报告目录 $root"
