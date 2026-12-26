#Requires -Version 7.2
<#
.SYNOPSIS
扫描影片、生成批次清单和预览，按已审阅的计划整理文件。
.DESCRIPTION
Inspect 读取单个视频或目录。Manifest 创建单片或按 SxxExx 映射的分集清单。
Plan 探测素材并生成可审阅的 JSON。Apply 默认只显示映射，加 -Execute 才写入媒体。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory,Position=0)][ValidateSet('Inspect','Manifest','Plan','Apply')][string]$Action,
    [string]$Path,
    [string]$Manifest,
    [string]$Plan,
    [string]$OutputRoot,
    [string]$Title,
    [ValidateRange(1800,2999)][int]$Year,
    [ValidateSet('Movie','Series')][string]$Kind = 'Movie',
    [ValidateSet('copy','move','remux')][string]$Mode = 'copy',
    [string]$SourceType,
    [string[]]$Processing,
    [string]$SeasonTitle,
    [ValidateRange(0,999)][int]$Season,
    [ValidateRange(0,99999)][int]$FirstEpisode,
    [string]$OriginalLanguage,
    [string]$VideoLabel,
    [string]$LogDirectory,
    [string]$ProfilePath = (Join-Path $PSScriptRoot 'Profile.psd1'),
    [switch]$LibraryLayout,
    [switch]$Recurse,
    [switch]$Execute,
    [switch]$HashCopies
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
Import-Module (Join-Path $PSScriptRoot 'FilmTools.psm1')
Import-Module (Join-Path $PSScriptRoot 'FilmRemux.psm1')
$profileData = Import-PowerShellDataFile -LiteralPath $ProfilePath
$currentPath = (Get-Location).ProviderPath

function Get-VideoFiles {
    param([string]$InputPath)
    if (!$InputPath) { throw '请填写 -Path。' }
    $item = Get-Item -LiteralPath $InputPath -Force
    if ($item -is [IO.FileInfo]) { return $item }
    Get-ChildItem -LiteralPath $item.FullName -Recurse:$Recurse -File |
        Where-Object { $_.Extension -in $profileData.VideoExtensions -and $_.FullName -notmatch '(?i)[\\/](BDMV|VIDEO_TS|CERTIFICATE)[\\/]' } |
        Sort-Object { Get-FilmSortKey $_.FullName },FullName
}

function Get-OutputFolder {
    param($Batch, $Job, [string]$SourceDir, [string]$Base)
    if ($Job.inPlace) { return $SourceDir }
    $target = Get-FilmPath $Batch.outputRoot $Base
    if ($Batch.libraryLayout) {
        $titleFolder = $Job.titleFolder ?? "$($Job.year) -《$(Get-FilmSafeName $Job.title)》"
        Assert-FilmLeaf $titleFolder
        if ($Job.kind -ieq 'Series') {
            $target = Join-Path $target $profileData.SeriesRoot $titleFolder
            if ($Job.specialFolder) {
                Assert-FilmLeaf $Job.specialFolder
                $target = Join-Path $target $profileData.SeriesSpecials $Job.specialFolder
            } else {
                $seasonName = $Job.seasonTitle ?? $Job.title
                $seasonFolder = "$($Job.season).《$(Get-FilmSafeName $seasonName)》"
                Assert-FilmLeaf $seasonFolder
                $target = Join-Path $target $seasonFolder
            }
        } else {
            $target = Join-Path $target $profileData.MovieRoot $titleFolder
            if ($Job.specialFolder) {
                Assert-FilmLeaf $Job.specialFolder
                $target = Join-Path $target $profileData.MovieSpecials $Job.specialFolder
            }
        }
    }
    if ($Job.relativeOutput) { Join-FilmSubfolder $target $Job.relativeOutput } else { $target }
}

function Join-FilmSubfolder {
    param([string]$Root, [string]$RelativePath)
    if ([IO.Path]::IsPathRooted($RelativePath) -or @($RelativePath -split '[\\/]' | Where-Object { $_ -in '.','..','' }).Count) {
        throw "relativeOutput 必须是输出根下的明确子目录：$RelativePath"
    }
    foreach ($component in ($RelativePath -split '[\\/]')) { Assert-FilmLeaf $component }
    $result=Join-Path $Root $RelativePath
    if ($result -match '(?i)(?:^|[\\/])(BDMV|VIDEO_TS|CERTIFICATE)(?:[\\/]|$)') { throw "不能写入原盘目录：$result" }
    $result
}

function New-OutputName {
    param($Job, $Probe, $Remux, [string]$Extension)
    if ($Job.outputName) {
        if ([IO.Path]::GetExtension($Job.outputName) -ine $Extension) { throw "指定文件名的扩展名应为 $Extension：$($Job.outputName)" }
        Assert-FilmLeaf $Job.outputName
        return $Job.outputName
    }
    if (!$Job.title -or $Job.year -notmatch '^(18|19|2[0-9])\d{2}$') { throw '请填写作品标题和四位发行／首播年份。' }
    $stem = if ($Job.title -eq '.') { '' } else { Get-FilmSafeName $Job.title }
    Assert-FilmLeaf $stem
    $fields = @($stem, [string]$Job.year)
    if ($Job.kind -ieq 'Series') {
        if ($null -eq $Job.season -or [int]$Job.season -lt 0 -or $null -eq $Job.episode -or [int]$Job.episode -lt 0) {
            throw "剧集必须有已确认的季号和集号：$($Job.source)"
        }
        $fields += 'S{0:D2}E{1:D2}' -f ([int]$Job.season),([int]$Job.episode)
    }
    if ($Job.specialTag) {
        $fields += $Job.specialTag
        if ([int]$Job.specialIndex -lt 1) { throw "特典缺少类型小集数：$($Job.source)" }
        $fields += '{0:D2}' -f ([int]$Job.specialIndex)
    }
    if ($Job.edition) { $fields += $Job.edition }
    if ($Job.sourceType) { $fields += $Job.sourceType }
    $marks = @($Job.processing | Where-Object { $_ })
    if ($Remux -and $marks -notcontains 'REMUX') { $marks += 'REMUX' }
    $fields += $marks
    if ($Extension -ne '.iso' -and $Job.nameTech -ne $false) {
        $streams = @(Get-FilmStreams $Probe)
        $video = @($streams | Where-Object codec_type -eq video)
        if (!$video.Count) { throw "没有可命名的主视频：$($Job.source)" }
        if ($Remux) {
            $primary = $Remux.tracks[0]
            $video = @($video | Where-Object index -eq $primary.probeIndex)
        } elseif ($null -ne $Job.videoStream) {
            $video = @($video | Where-Object index -eq $Job.videoStream)
            if ($video.Count -ne 1) { throw "videoStream 不存在：$($Job.source)" }
        } elseif ($video.Count -gt 1) { throw "多视频轨道需要指定 ffprobe 的 videoStream：$($Job.source)" }
        $mainVideo = $video[0]
        $resolution = $Job.resolution ?? "$($mainVideo.height)P"
        if ($resolution -notmatch '^[1-9][0-9]*[PI]$') { throw "分辨率字段无效：$resolution" }
        $videoLabel = if ($Remux) { $Remux.tracks[0].codecLabel } else { Get-FilmVideoLabel $mainVideo $profileData $Job.videoLabel }
        $audio = if ($Remux) { @($Remux.tracks | Where-Object type -eq audio | ForEach-Object codecLabel) }
        else { @($streams | Where-Object codec_type -eq audio | ForEach-Object { Get-FilmAudioLabel $_ $profileData $null }) }
        $features = if ($Job.Contains('features')) { @($Job.features | Where-Object { $_ }) } else { @(Get-FilmFeatures $mainVideo) }
        $fields += @($resolution) + $features + @($videoLabel) + @($audio | Select-Object -Unique)
    }
    foreach ($field in $fields) {
        if (!$field -or $field -match '\.\.|^\.|\.$') { throw "命名字段含空片段：$field" }
        Assert-FilmLeaf $field
    }
    $result = ($fields -join '.') + $Extension
    Assert-FilmLeaf $result
    $result
}

function Assert-FilmPlan {
    param($WorkPlan)
    if ($WorkPlan.version -ne 1 -or !$WorkPlan.jobs.Count) { throw '计划格式无效或没有任务。' }
    $existing = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $targets = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $jobs = @($WorkPlan.jobs | ForEach-Object { $_; $_.companions | Where-Object { $null -ne $_ } })
    foreach ($entry in $jobs) {
        foreach ($stamp in $entry.inputs) {
            $actual = Get-FilmStamp $stamp.path
            if ($stamp.bytes -ne $actual.bytes -or $stamp.writeTicks -ne $actual.writeTicks) { throw "素材在生成计划后有变化：$($stamp.path)" }
            [void]$existing.Add($stamp.path)
        }
    }
    foreach ($entry in $jobs) {
        if ($entry.mode -notin 'copy','move','remux' -or ![IO.Path]::IsPathFullyQualified($entry.destination)) { throw '计划含无效任务。' }
        if (!$targets.Add($entry.destination)) { throw "目标重复：$($entry.destination)" }
        if ($entry.inputs[0].path -ieq $entry.destination -and $entry.mode -eq 'move') { continue }
        if ($existing.Contains($entry.destination) -or (Test-Path -LiteralPath $entry.destination)) { throw "目标已存在或与输入重叠：$($entry.destination)" }
    }
    $duplicateMoves = @($jobs | Where-Object mode -eq move | Group-Object { $_.inputs[0].path } | Where-Object Count -gt 1)
    if ($duplicateMoves.Count) { throw "同一输入被安排多次移动：$($duplicateMoves.Name -join ', ')" }
    foreach ($entry in ($jobs | Where-Object mode -eq move)) {
        if (@($jobs | Where-Object { $_ -ne $entry -and $_.inputs.path -icontains $entry.inputs[0].path }).Count) {
            throw "待移动的文件仍被其他任务引用：$($entry.inputs[0].path)"
        }
    }
}

function Invoke-FileJob {
    param($Entry, [string]$Mux, [string]$Probe, [string]$LogFolder)
    $dest = $Entry.destination
    $source = $Entry.inputs[0].path
    if ($source -ieq $dest) { Write-Host "沿用 $source"; return }
    foreach ($stamp in $Entry.inputs) {
        $actual = Get-FilmStamp $stamp.path
        if ($actual.bytes -ne $stamp.bytes -or $actual.writeTicks -ne $stamp.writeTicks) { throw "执行前素材发生变化：$($stamp.path)" }
    }
    $destDir = [IO.Path]::GetDirectoryName($dest)
    if ($Entry.mode -ne 'move' -or [IO.Path]::GetPathRoot($source) -ine [IO.Path]::GetPathRoot($dest)) {
        $estimate = [long](($Entry.inputs | Measure-Object -Property bytes -Sum).Sum)
        if ($Entry.mode -eq 'remux') { $estimate = [long]($estimate * 1.10) }
        Assert-FilmSpace $dest $estimate
    }
    [void][IO.Directory]::CreateDirectory($destDir)
    if ($Entry.mode -eq 'move') {
        [IO.File]::Move($source,$dest)
    } else {
        $id = [guid]::NewGuid().ToString('N')
        $stage = Join-Path $destDir ".film-$id.partial$([IO.Path]::GetExtension($dest))"
        if ($Entry.mode -eq 'copy') {
            try {
                [IO.File]::Copy($source,$stage)
                if ((Get-FilmFile $stage).Length -ne $Entry.inputs[0].bytes) { throw "副本文件大小有误：$stage" }
                if ($HashCopies -and (Get-FileHash -LiteralPath $stage).Hash -ne (Get-FileHash -LiteralPath $source).Hash) { throw "副本哈希不同：$stage" }
                [IO.File]::Move($stage,$dest)
            } finally { [IO.File]::Delete($stage) }
        } else {
            $log = Join-Path $LogFolder "$id.mkvmerge.log"
            Invoke-FilmRemux $Entry.remux $Mux $Probe $stage $log
            [IO.File]::Move($stage,$dest)
        }
    }
    if ((Get-FilmFile $dest).Length -eq 0) { throw "输出为空：$dest" }
    Write-Host "$source → $dest"
}

switch ($Action) {
    'Inspect' {
        $ffprobe = Get-FilmTool $profileData ffprobe
        $mux = Get-FilmTool $profileData mkvmerge
        $inventory = @(
            foreach ($file in @(Get-VideoFiles $Path)) {
                if ($file.Extension -in '.iso','.strm') {
                    @{source=$file.FullName; bytes=$file.Length; kind=$file.Extension.TrimStart('.'); note='作为镜像或指针编目'}
                    continue
                }
                $probe = Get-FilmProbe $file.FullName $ffprobe
                $entry = [ordered]@{source=$file.FullName; bytes=$file.Length; probe=$probe}
                $probeResult = & $mux -J $file.FullName
                if ($LASTEXITCODE -eq 0) { $entry.mkvmerge = ($probeResult -join "`n") | ConvertFrom-Json -AsHashtable -Depth 50 }
                else { $entry.mkvmergeWarning = "mkvmerge 识别退出码 $LASTEXITCODE，仍可按 ffprobe 结果整理文件名。" }
                $entry
            }
        )
        if (!$inventory.Count) { throw "没有发现视频：$Path" }
        if ($Plan) { Write-FilmJson $Plan $inventory; Write-Host "扫描清单 $Plan" }
        else { ConvertTo-Json -InputObject $inventory -Depth 60 }
    }
    'Manifest' {
        if (!$Manifest -or !$OutputRoot -or !$Title -or !$Year) { throw 'Manifest 需要 -Path、-Manifest、-OutputRoot、-Title 和 -Year。' }
        $files = @(Get-VideoFiles $Path)
        if (!$files.Count -or ($Kind -eq 'Movie' -and $files.Count -ne 1)) { throw '一份电影快捷清单需选择一个文件。多版本请分别建任务。' }
        $jobs = @(
            for ($i=0; $i -lt $files.Count; $i++) {
                $file = $files[$i]
                $job = [ordered]@{source=$file.FullName; mode=$Mode; kind=$Kind; title=$Title; year=$Year}
                if ($SourceType) { $job.sourceType = $SourceType }
                if ($Processing) { $job.processing = @($Processing) }
                if ($OriginalLanguage) { $job.originalLanguage = $OriginalLanguage }
                if ($VideoLabel) { $job.videoLabel = $VideoLabel }
                if ($Kind -eq 'Series') {
                    if ($PSBoundParameters.ContainsKey('FirstEpisode') -and $PSBoundParameters.ContainsKey('Season')) {
                        $job.season = $Season; $job.episode = $FirstEpisode + $i
                    } elseif ($file.BaseName -match '(?i)(?:^|[^a-z0-9])S(\d+)E(\d+)(?!\d|E\d)') {
                        $job.season = [int]$Matches[1]; $job.episode = [int]$Matches[2]
                        if ($PSBoundParameters.ContainsKey('Season') -and $job.season -ne $Season) { throw "已标季号与指定季号冲突：$($file.Name)" }
                    } else { throw "集号不明确：$($file.Name)。使用已核对的 -Season 与 -FirstEpisode，或直接填清单。" }
                    if ($SeasonTitle) { $job.seasonTitle = $SeasonTitle }
                }
                $job
            }
        )
        Write-FilmJson $Manifest ([ordered]@{
            version=1; outputRoot=(Get-FilmPath $OutputRoot $currentPath); libraryLayout=[bool]$LibraryLayout; jobs=$jobs
        })
        Write-Host "批次清单 $Manifest"
    }
    'Plan' {
        if (!$Manifest -or !$Plan) { throw 'Plan 需要 -Manifest 和 -Plan。' }
        $manifestFile = Get-FilmFile $Manifest
        $batch = Read-FilmJson $manifestFile.FullName
        if ($batch.version -ne 1 -or !$batch.jobs.Count) { throw '清单必须包含 version=1 和非空 jobs 数组。' }
        $lower = $manifestFile.DirectoryName
        $ffprobe = $null
        $mux = $null
        $episodeKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $work = @(
            foreach ($job in $batch.jobs) {
                if ($job.mode -notin 'copy','move','remux' -or $job.kind -notin 'Movie','Series') { throw '每个任务须指定 mode 和 kind。' }
                $source = Get-FilmFile (Get-FilmPath $job.source $lower)
                if ($job.kind -ieq 'Series' -and $null -ne $job.episode -and !$job.edition -and !$episodeKeys.Add("$($job.title)|$($job.year)|$($job.season)|$($job.episode)")) {
                    throw "重复季集。多版本请确认 edition：$($source.FullName)"
                }
                if ($source.FullName -match '(?i)[\\/](BDMV|VIDEO_TS|CERTIFICATE)[\\/]' -and $job.mode -eq 'move') {
                    throw "原盘结构中的文件不得移动：$($source.FullName)"
                }
                if ($job.inPlace -and $job.mode -ne 'move') { throw 'inPlace 用于原地重命名，要求 mode=move。' }
                $ext = if ($job.mode -eq 'remux') { '.mkv' } else { $source.Extension }
                $inventory = $null
                $remuxPlan = $null
                if ($source.Extension -in '.iso','.strm') {
                    if ($job.mode -eq 'remux') { throw "ISO 先扫描原盘，STRM 应按指针整理：$($source.FullName)" }
                    if ($source.Extension -eq '.strm' -and !$job.outputName) { throw 'STRM 指针需要明确填写 outputName。' }
                } elseif ($job.mode -eq 'remux' -or (!$job.outputName -and $job.nameTech -ne $false)) {
                    $ffprobe ??= Get-FilmTool $profileData ffprobe
                    $inventory = Get-FilmProbe $source.FullName $ffprobe
                }
                if ($job.mode -eq 'remux') {
                    $mux ??= Get-FilmTool $profileData mkvmerge
                    $remuxPlan = New-FilmRemux $job $inventory $profileData $source.FullName $lower $ffprobe $mux
                }
                $destDir = Get-OutputFolder $batch $job $source.DirectoryName $lower
                if ($destDir -match '(?i)(?:^|[\\/])(BDMV|VIDEO_TS|CERTIFICATE)(?:[\\/]|$)') { throw "不能写入原盘目录：$destDir" }
                $name = New-OutputName $job $inventory $remuxPlan $ext
                $target = Join-Path $destDir $name
                $companions = @(
                    foreach ($item in $job.companions) {
                        $stamp = Get-FilmStamp (Get-FilmPath $item.path $lower)
                        if ($item.outputName) { $sidecarName=$item.outputName }
                        else {
                            if (!$item.suffix -or $item.suffix -notmatch '^\.[^.]+(?:\.[^.]+)*$') { throw "伴随文件需明确指定文件名或点号开头的后缀：$($stamp.path)" }
                            $sidecarName = [IO.Path]::GetFileNameWithoutExtension($name) + $item.suffix
                        }
                        Assert-FilmLeaf $sidecarName
                        if ([IO.Path]::GetExtension($sidecarName) -ine [IO.Path]::GetExtension($stamp.path)) {
                            throw "伴随文件须保持原扩展名：$($stamp.path)"
                        }
                        $sidecarDir = if ($item.relativeOutput) { Join-FilmSubfolder (Get-FilmPath $batch.outputRoot $lower) $item.relativeOutput }
                        else { $destDir }
                        $sidecarMode = if ($job.mode -eq 'move') { 'move' } else { 'copy' }
                        if ($sidecarMode -eq 'move' -and $stamp.path -match '(?i)[\\/](BDMV|VIDEO_TS|CERTIFICATE)[\\/]') {
                            throw "原盘结构中的文件不得移动：$($stamp.path)"
                        }
                        @{mode=$sidecarMode; inputs=@($stamp); destination=(Join-Path $sidecarDir $sidecarName)}
                    }
                )
                $inputs = @(if ($remuxPlan) { $remuxPlan.inputs } else { Get-FilmStamp $source.FullName })
                [ordered]@{mode=$job.mode; inputs=$inputs; destination=$target; companions=$companions; remux=$remuxPlan}
            }
        )
        $workPlan = [ordered]@{version=1; jobs=$work}
        Assert-FilmPlan $workPlan
        Write-FilmJson $Plan $workPlan
        foreach ($entry in $work) {
            Write-Host "[$($entry.mode)] $($entry.inputs[0].path) → $($entry.destination)"
            foreach ($companion in $entry.companions) { Write-Host "  伴随文件 $($companion.inputs[0].path) → $($companion.destination)" }
            foreach ($track in $entry.remux.tracks) { Write-Host "  $($track.type) $($track.name) 语言=$($track.language) 默认=$($track.default) 强制=$($track.forced)" }
            foreach ($track in $entry.remux.dropped) { Write-Host "  排除轨道 $($track.id) $($track.codec) $($track.reason)" }
        }
        Write-Host "预览计划 $Plan"
    }
    'Apply' {
        if (!$Plan) { throw 'Apply 需要 -Plan。' }
        $planFile = Get-FilmFile $Plan
        $workPlan = Read-FilmJson $planFile.FullName
        Assert-FilmPlan $workPlan
        if (!$Execute) {
            foreach ($entry in $workPlan.jobs) {
                Write-Host "[$($entry.mode)] $($entry.inputs[0].path) → $($entry.destination)"
                foreach ($companion in $entry.companions) { Write-Host "  $($companion.inputs[0].path) → $($companion.destination)" }
            }
            return
        }
        $ffprobe = $null
        $mux = $null
        $logs = $null
        if ($workPlan.jobs.mode -contains 'remux') {
            $ffprobe = Get-FilmTool $profileData ffprobe
            $mux = Get-FilmTool $profileData mkvmerge
            $logs = if ($LogDirectory) { Get-FilmPath $LogDirectory $currentPath } else { "$($planFile.FullName).logs" }
            [void][IO.Directory]::CreateDirectory($logs)
        }
        $done = 0
        foreach ($entry in $workPlan.jobs) {
            Invoke-FileJob $entry $mux $ffprobe $logs
            foreach ($companion in $entry.companions) { Invoke-FileJob $companion $mux $ffprobe $logs }
            $done++
        }
        Write-Host "已核验 $done 个主文件。"
    }
}
