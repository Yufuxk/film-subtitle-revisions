#Requires -Version 7.2
<#
.SYNOPSIS
逐盘扫描可直接读取的 BD/UHD/DVD，按明确的 Title ID 提取或制作蓝光 ISO。
.DESCRIPTION
Scan 写出候选与日志。Extract 读取已核对的扫描及映射。Iso 只处理完整蓝光目录。
Extract 与 Iso 只有指定 -Execute 才写入媒体。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory,Position=0)][ValidateSet('Scan','Extract','Iso')][string]$Action,
    [string]$Source,
    [string]$ScanFile,
    [string]$Map,
    [int[]]$TitleId,
    [string]$Output,
    [string]$Manifest,
    [string]$VolumeLabel,
    [ValidateSet('Auto','MakeMKV','Playlist')][string]$Engine = 'Auto',
    [string]$ProfilePath = (Join-Path $PSScriptRoot 'Profile.psd1'),
    [switch]$ReadableSource,
    [switch]$Execute
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
Import-Module (Join-Path $PSScriptRoot 'FilmTools.psm1')
$profileData = Import-PowerShellDataFile -LiteralPath $ProfilePath
$workingDirectory = (Get-Location).ProviderPath

function Get-DiscSource {
    param([string]$Path)
    if (!$Path) { throw '请提供原盘源路径。' }
    $item = Get-Item -LiteralPath $Path
    if ($item -is [IO.FileInfo] -and $item.Extension -ieq '.iso') {
        return @{path=$item.FullName; argument="iso:$($item.FullName)"; kind='ISO'; bytes=$item.Length}
    }
    if ($item -isnot [IO.DirectoryInfo]) { throw "原盘源须为目录或已可读取的 ISO：$Path" }
    if ($item.Name -in 'BDMV','VIDEO_TS') { $item=$item.Parent }
    if (($item.Name -eq 'BDMV') -or !$item) { throw "无法识别原盘根目录：$Path" }
    foreach ($dir in 'AACS','BDSVM','ANY!') {
        if (Test-Path -LiteralPath (Join-Path $item.FullName $dir)) { throw "请提供已可直接读取的、不含保护结构的备份：$Path" }
    }
    $kind = if (Test-Path -LiteralPath (Join-Path $item.FullName 'BDMV/index.bdmv') -PathType Leaf) { 'BD' }
    elseif (Test-Path -LiteralPath (Join-Path $item.FullName 'VIDEO_TS/VIDEO_TS.IFO') -PathType Leaf) { 'DVD' }
    else { throw "未见 BDMV/index.bdmv 或 VIDEO_TS/VIDEO_TS.IFO：$Path" }
    $bytes = (Get-ChildItem -LiteralPath $item.FullName -Recurse -File -Force | Measure-Object Length -Sum).Sum
    @{path=$item.FullName; argument="file:$($item.FullName)"; kind=$kind; bytes=[long]$bytes}
}

function Invoke-MakeMkv {
    param([string]$Tool, [string[]]$Arguments, [string]$Log)
    if (Test-Path -LiteralPath $Log) { throw "日志已存在：$Log" }
    & $Tool @Arguments 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $Log
    if ($LASTEXITCODE -ne 0) { throw "MakeMKV 返回 $LASTEXITCODE，查看 $Log" }
}

function Get-DiscFileTimes {
    param($Disc)
    if ($Disc.kind -eq 'ISO') { return Get-FilmStamp $Disc.path }
    $patterns = if ($Disc.kind -eq 'BD') { '*.mpls','*.clpi','*.m2ts','*.bdmv' } else { '*.ifo','*.vob' }
    Get-ChildItem -LiteralPath $Disc.path -Recurse -File |
        Where-Object { $name=$_.Name; @($patterns | Where-Object { $name -like $_ }).Count } |
        Sort-Object FullName | ForEach-Object { Get-FilmStamp $_.FullName }
}

switch ($Action) {
    'Scan' {
        if (!$ScanFile -or !$ReadableSource) { throw 'Scan 需要 -ScanFile 和 -ReadableSource（已确认输入可直接读取）。' }
        $disc = Get-DiscSource $Source
        $tool = Get-FilmTool $profileData makemkvcon
        $log = "$(Get-FilmPath $ScanFile $workingDirectory).log"
        $lines = @(Invoke-MakeMkv $tool @('-r','--minlength=0','info',$disc.argument) $log)
        $titles = @{}
        foreach ($line in $lines) {
            if ($line -match '^TINFO:(\d+),(\d+),\d+,"(.*)"$') {
                $id = [int]$Matches[1]
                $attribute = $Matches[2]
                $value = $Matches[3]
                if (!$titles.ContainsKey($id)) { $titles[$id]=@{id=$id; attributes=@{}; streams=@{}} }
                $titles[$id].attributes[$attribute] = $value
            }
        }
        foreach ($line in $lines) {
            if ($line -match '^SINFO:(\d+),(\d+),(\d+),\d+,"(.*)"$') {
                $id=[int]$Matches[1]; $stream=$Matches[2]; $attribute=$Matches[3]; $value=$Matches[4]
                if (!$titles[$id].streams.ContainsKey($stream)) { $titles[$id].streams[$stream]=@{} }
                $titles[$id].streams[$stream][$attribute]=$value
            }
        }
        if (!$titles.Count) { throw "没有可用 Title，查看 $log" }
        $items = @(
            foreach ($id in ($titles.Keys | Sort-Object)) {
                $item=$titles[$id]; $attributes=$item.attributes
                [ordered]@{
                    id=$id; playlist=$attributes['16']; duration=$attributes['9']; chapters=$attributes['8']
                    segments=$attributes['26']; segmentCount=$attributes['25']; bytes=$attributes['11']
                    name=$attributes['2']; outputName=$attributes['27']; streams=$item.streams
                }
            }
        )
        $scan = [ordered]@{version=1; source=$disc; sourceFiles=@(Get-DiscFileTimes $disc); log=$log; titles=$items}
        Write-FilmJson $ScanFile $scan
        $items | ForEach-Object { [pscustomobject]$_ } | Format-Table id,playlist,duration,chapters,segments,bytes,name
    }
    'Extract' {
        if (!$ScanFile -or !$Output -or (!$TitleId.Count -and !$Map)) { throw 'Extract 需要 -ScanFile、-Output 和明确的 -TitleId 或 -Map。' }
        if ($PSBoundParameters.ContainsKey('TitleId') -and $Map) { throw 'TitleId 与 Map 二选一。' }
        $scan = Read-FilmJson $ScanFile
        if ($scan.version -ne 1 -or !$scan.titles.Count) { throw '扫描清单无效。' }
        $disc = Get-DiscSource $scan.source.path
        $current = @(Get-DiscFileTimes $disc)
        $previous = @($scan.sourceFiles)
        if ($current.Count -ne $previous.Count) { throw '源盘文件数量已变化，需要重新扫描。' }
        for ($i=0; $i -lt $current.Count; $i++) {
            if ($current[$i].path -ine $previous[$i].path -or $current[$i].bytes -ne $previous[$i].bytes -or $current[$i].writeTicks -ne $previous[$i].writeTicks) {
                throw "源盘已变化，需要重新扫描：$($current[$i].path)"
            }
        }
        $mapping = if ($Map) { Read-FilmJson $Map }
        $selection = @(if ($Map) { $mapping.titles } else { foreach ($id in $TitleId) { @{id=$id} } })
        if (!$selection.Count -or @($selection | Group-Object id | Where-Object Count -gt 1).Count) { throw '需提供非空且无重复的 Title ID 映射。' }
        $target = Get-FilmPath $Output $workingDirectory
        if ($disc.kind -ne 'ISO' -and ($target -ieq $disc.path -or (Test-FilmPathBelow $target $disc.path))) { throw '提取目录须独立于原盘目录。' }
        if ($Engine -eq 'Playlist' -and $disc.kind -ne 'BD') { throw 'Playlist 模式需要已可直接读取的蓝光目录。' }
        $mux = Get-FilmTool $profileData mkvmerge
        $wanted = @(
            foreach ($entry in $selection) {
                if ($null -eq $entry.id) { throw 'Title 映射缺少 id。' }
                $title = $scan.titles | Where-Object id -eq ([int]$entry.id)
                if (!$title) { throw "此盘没有 Title $($entry.id)。" }
                $leaf = 'title-{0:D3}' -f ([int]$entry.id)
                $dest = Join-Path $target $leaf
                if (Test-Path -LiteralPath $dest) { throw "提取目录已存在，请核对是否可复用：$dest" }
                $rawPlaylist = $null
                $playlistInfo = $null
                if ($disc.kind -eq 'BD' -and $title.playlist -match '^\d{5}\.mpls$') {
                    $rawPlaylist=Join-Path $disc.path 'BDMV/PLAYLIST' $title.playlist
                    try { $playlistInfo=Get-FilmMkvInfo $rawPlaylist $mux }
                    catch {
                        if ($Engine -eq 'Playlist') { throw }
                        Write-Warning "无法通过 mkvmerge 交叉扫描 $($title.playlist)。$($_.Exception.Message)"
                    }
                }
                $scanAudio=@($title.streams.Values | Where-Object { $_['5'] -like 'A_*' }).Count
                $scanSubs=@($title.streams.Values | Where-Object { $_['5'] -like 'S_*' }).Count
                $playlistAudio=@($playlistInfo.tracks | Where-Object type -eq audio).Count
                $playlistSubs=@($playlistInfo.tracks | Where-Object type -eq subtitles).Count
                $playlistVideo=@($playlistInfo.tracks | Where-Object type -eq video).Count
                $engineName='MakeMKV'
                if ($Engine -eq 'Playlist' -or ($Engine -eq 'Auto' -and $playlistVideo -eq 1 -and
                    ($playlistAudio -gt $scanAudio -or $playlistSubs -gt $scanSubs))) {
                    if (!$playlistInfo -or $playlistVideo -ne 1) { throw "需要能明确识别主视频的有效 MPLS：$($title.playlist)" }
                    $engineName='Playlist'
                }
                Write-Host "Title $($entry.id) $($title.playlist) $($title.duration) 章节=$($title.chapters)，$engineName → $dest"
                @{title=$title; entry=$entry; dest=$dest; engine=$engineName; playlist=$rawPlaylist; playlistInfo=$playlistInfo
                    sourceAudio=[math]::Max($scanAudio,$playlistAudio); sourceSubs=[math]::Max($scanSubs,$playlistSubs)}
            }
        )
        if (!$Execute) { return }
        if ($Manifest -and (!$mapping.outputRoot -or @($selection | Where-Object { !$_.job }).Count -gt 0)) {
            throw '生成后续清单时，Map 需填写 outputRoot 和每个 Title 的 job。'
        }
        if ($Manifest -and (Test-Path -LiteralPath $Manifest)) { throw "后续清单已存在：$Manifest" }
        $tool = if ($wanted.engine -contains 'MakeMKV') { Get-FilmTool $profileData makemkvcon }
        $estimate = [long](($wanted | ForEach-Object { [long]($_.title.bytes ?? $disc.bytes) } | Measure-Object -Sum).Sum)
        Assert-FilmSpace $target ([long]($estimate * 1.10))
        if ($Manifest) { Assert-FilmSpace (Get-FilmPath $mapping.outputRoot $workingDirectory) ([long]($estimate * 1.10)) }
        if ($Manifest -and [IO.Path]::GetPathRoot($target) -ieq [IO.Path]::GetPathRoot((Get-FilmPath $mapping.outputRoot $workingDirectory))) {
            Assert-FilmSpace $target ([long]($estimate * 2.10))
        }
        $jobs = @(
            foreach ($task in $wanted) {
                [void][IO.Directory]::CreateDirectory($task.dest)
                if ($task.engine -eq 'Playlist') {
                    $log=Join-Path $task.dest 'mpls-mkvmerge.log'
                    $fileName='playlist-{0:D3}.mkv' -f ([int]$task.title.id)
                    $argFile=Join-Path $task.dest 'mpls-mkvmerge.args.json'
                    Write-FilmJson $argFile @('-o',(Join-Path $task.dest $fileName),$task.playlist)
                    & $mux "@$argFile" 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log | Out-Host
                    if ($LASTEXITCODE -ne 0) { throw "MPLS 无损提取没有干净退出：$log" }
                } else {
                    $log = Join-Path $task.dest 'makemkv.log'
                    Invoke-MakeMkv $tool @('-r','--minlength=0','mkv',$disc.argument,[string]$task.title.id,$task.dest) $log | Out-Host
                }
                $files = @(Get-ChildItem -LiteralPath $task.dest -File -Filter *.mkv)
                if ($files.Count -ne 1 -or !$files[0].Length) { throw "Title 提取结果不是一个非空 MKV：$($task.dest)" }
                $mkv = Get-FilmMkvInfo $files[0].FullName $mux
                $chapterCount = [int](($mkv.chapters | Measure-Object num_entries -Sum).Sum)
                $expectedChapters=$task.playlistInfo.container.properties.playlist_chapters ?? $task.title.chapters
                if ($null -ne $expectedChapters -and $chapterCount -ne [int]$expectedChapters) { throw "提取章节数未匹配扫描：$($files[0].FullName)" }
                if (@($mkv.tracks | Where-Object type -eq video).Count -lt 1) { throw "提取件缺少视频：$($files[0].FullName)" }
                $actualAudio = @($mkv.tracks | Where-Object type -eq audio).Count
                if ($actualAudio -lt $task.sourceAudio -and !$task.entry.allowAudioDifference) {
                    throw "Title 扫描有 $($task.sourceAudio) 条音频，提取只有 $actualAudio 条。检查提取设置及独立兼容轨：$($files[0].FullName)"
                }
                $actualSubs = @($mkv.tracks | Where-Object type -eq subtitles).Count
                if ($actualSubs -lt $task.sourceSubs -and !$task.entry.allowSubtitleDifference) {
                    throw "Title 扫描有 $($task.sourceSubs) 条字幕，提取只有 $actualSubs 条。检查提取设置及限定字幕轨：$($files[0].FullName)"
                }
                Write-Host "已验证提取件 $($files[0].FullName)"
                if ($Manifest) {
                    $job = $task.entry.job
                    $job.source = $files[0].FullName
                    $job.mode = 'remux'
                    $job
                }
            }
        )
        if ($Manifest) {
            Write-FilmJson $Manifest ([ordered]@{version=1; outputRoot=(Get-FilmPath $mapping.outputRoot $workingDirectory); libraryLayout=[bool]$mapping.libraryLayout; jobs=$jobs})
        }
    }
    'Iso' {
        if (!$Output -or !$VolumeLabel -or $VolumeLabel -notmatch '^[A-Za-z0-9_-]{1,32}$') { throw 'Iso 需要 -Output 和明确的 1–32 字符卷标。' }
        $disc = Get-DiscSource $Source
        if ($disc.kind -ne 'BD') { throw '此流程用于生成 Blu-ray UDF 2.50 ISO。' }
        foreach ($part in 'CERTIFICATE','BDMV/PLAYLIST','BDMV/STREAM','BDMV/CLIPINF','BDMV/MovieObject.bdmv') {
            if (!(Test-Path -LiteralPath (Join-Path $disc.path $part))) { throw "原盘结构缺少 $part：$($disc.path)" }
        }
        $target = Get-FilmPath $Output $workingDirectory
        if ([IO.Path]::GetExtension($target) -ine '.iso' -or (Test-FilmPathBelow $target $disc.path) -or (Test-Path -LiteralPath $target)) {
            throw 'ISO 必须写入原盘之外，使用一个尚不存在的 .iso 路径。'
        }
        $playlistCount = @(Get-ChildItem -LiteralPath (Join-Path $disc.path 'BDMV/PLAYLIST') -File -Filter *.mpls).Count
        $streamCount = @(Get-ChildItem -LiteralPath (Join-Path $disc.path 'BDMV/STREAM') -File -Filter *.m2ts).Count
        if (!$playlistCount -or !$streamCount) { throw '蓝光目录缺少播放列表或视频流。' }
        Write-Host "$($disc.path) → $target，卷标 $VolumeLabel，UDF 2.50"
        if (!$Execute) { return }
        Assert-FilmSpace $target ([long]($disc.bytes * 1.10) + 4MB)
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
        $tag=[guid]::NewGuid().ToString('N')
        $tempIso=Join-Path ([IO.Path]::GetDirectoryName($target)) ".film-$tag.partial.iso"
        $log="$target.$tag.udf.log"
        $writer=$profileData.Tools.udfIso
        if (!$writer -or !(Test-Path -LiteralPath $writer -PathType Leaf)) { $writer=Join-Path $PSScriptRoot 'New-UdfIso.ps1' }
        & $writer -Source $disc.path -Output $tempIso -VolumeLabel $VolumeLabel | Tee-Object -FilePath $log | Out-Host
        $iso=Get-FilmFile $tempIso
        $mounted=Mount-DiskImage -ImagePath $iso.FullName -Access ReadOnly -PassThru
        try {
            $volume=$mounted | Get-Volume
            if ($volume.FileSystem -ne 'UDF' -or $volume.FileSystemLabel -ine $VolumeLabel -or !$volume.DriveLetter) { throw 'ISO 卷信息或挂载盘符不符合预期。' }
            $drive="$($volume.DriveLetter):\"
            if (!(Test-Path -LiteralPath (Join-Path $drive 'CERTIFICATE')) -or
                @(Get-ChildItem -LiteralPath (Join-Path $drive 'BDMV/PLAYLIST') -Filter *.mpls -File).Count -ne $playlistCount -or
                @(Get-ChildItem -LiteralPath (Join-Path $drive 'BDMV/STREAM') -Filter *.m2ts -File).Count -ne $streamCount) { throw 'ISO 内原盘目录结构与源盘不符。' }
        } finally { Dismount-DiskImage -ImagePath $iso.FullName | Out-Null }
        [IO.File]::Move($iso.FullName,$target)
        $verified = "ISO 已验证 $target，卷标 $VolumeLabel，UDF 2.50，$playlistCount 个播放列表，$streamCount 个视频流。"
        Add-Content -LiteralPath $log -Value $verified -Encoding utf8
        Write-Host $verified
    }
}
