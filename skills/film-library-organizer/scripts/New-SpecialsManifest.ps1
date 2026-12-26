#Requires -Version 7.2
<#
.SYNOPSIS
按 TMDB 特别篇及自定分类优先级生成特典清单。
.DESCRIPTION
电影省去 S00E。剧集保留现有编号，除非明确传入 -Renumber。
生成清单后用 Organize-Film.ps1 Plan 查看旧名与新名。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$Manifest,
    [Parameter(Mandatory)][string]$Title,
    [Parameter(Mandatory)][ValidateRange(1800,2999)][int]$Year,
    [ValidateSet('Movie','Series')][string]$Kind = 'Series',
    [ValidateSet('move','copy','remux')][string]$Mode = 'move',
    [string]$OutputRoot,
    [string]$SourceType,
    [string[]]$Processing,
    [string]$VideoLabel,
    [string]$Map,
    [string]$TmdbSeasonFile,
    [ValidateRange(1,99999)][int]$StartEpisode = 1,
    [string]$ProfilePath = (Join-Path $PSScriptRoot 'Profile.psd1'),
    [switch]$LibraryLayout,
    [switch]$IncludeIso,
    [switch]$Renumber,
    [switch]$NoAlternate
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'FilmTools.psm1')
$profileData = Import-PowerShellDataFile -LiteralPath $ProfilePath
$rootItem = Get-Item -LiteralPath $Root
if ($rootItem -isnot [IO.DirectoryInfo]) { throw "需要特典根目录：$Root" }
if (!$OutputRoot -and ($Mode -ne 'move' -or $LibraryLayout)) { throw '复制、重封装或按库布局归档需指定 -OutputRoot。' }
if ($Kind -eq 'Movie' -and $TmdbSeasonFile) { throw '电影特典不分配 TMDB Season 0 集号。' }
$overrides = if ($Map) { Read-FilmJson $Map } else { @{} }
$mapped = @{}
foreach ($file in $overrides.files) {
    $path = Get-FilmPath $file.path $rootItem.FullName
    if (!(Test-FilmPathBelow $path $rootItem.FullName) -or $mapped.ContainsKey($path)) { throw "特典映射路径越界或重复：$path" }
    $mapped[$path] = $file
}
$official = [Collections.Generic.HashSet[int]]::new()
if ($TmdbSeasonFile) {
    $season = Read-FilmJson $TmdbSeasonFile
    if ($null -eq $season.season_number -or [int]$season.season_number -ne 0 -or !$season.Contains('episodes')) {
        throw 'TMDB 文件须为 Season 0 的详情 JSON。'
    }
    foreach ($ep in $season.episodes) { [void]$official.Add([int]$ep.episode_number) }
}
foreach ($number in $overrides.reservedEpisodes) {
    if ([int]$number -lt 0) { throw "保留集号无效：$number" }
    [void]$official.Add([int]$number)
}
$prefix = [regex]::Escape("$(Get-FilmSafeName $Title).$Year.")
$seriesTag = '^' + $prefix + 'S00E(?<big>\d+)(?:\.(?<tag>NCOP|NCED|SP(?:\.[A-Za-z0-9-]+)?|PV|MENU|INFO|NEXT|OVA|OAD)\.(?<small>\d+))?\.'
$movieTag = '^' + $prefix + '(?:S00E\d+\.)?(?<tag>NCOP|NCED|SP(?:\.[A-Za-z0-9-]+)?|PV|MENU|INFO|NEXT|OVA|OAD)\.(?<small>\d+)\.'
$videoExtensions = @($profileData.VideoExtensions)
if ($IncludeIso) { $videoExtensions += '.iso' }
$found = @(
    foreach ($file in (Get-ChildItem -LiteralPath $rootItem.FullName -File -Recurse | Where-Object Extension -in $videoExtensions)) {
        $relative = [IO.Path]::GetRelativePath($rootItem.FullName,$file.FullName)
        $segments = $relative -split '[\\/]'
        $folders = @($segments | Select-Object -SkipLast 1 | ForEach-Object { $_.Trim('《','》').Trim() })
        if (@($folders | Where-Object { $_ -in $profileData.IgnoredSpecialFolders }).Count) { continue }
        $edit = $mapped[$file.FullName]
        $folder = $folders | Where-Object { $profileData.SpecialFolders.ContainsKey($_) } | Select-Object -Last 1
        $tag = $edit.category
        if (!$tag -and $folder) { $tag = $profileData.SpecialFolders[$folder] }
        if (!$tag) { throw "未识别的特典分类，请在映射写明 category：$relative" }
        $format = if ($Kind -eq 'Series') { $seriesTag } else { $movieTag }
        $previous = [regex]::Match($file.BaseName,$format,[Text.RegularExpressions.RegexOptions]::IgnoreCase)
        $previousBig = if ($previous.Success -and $previous.Groups['big'].Success) { [int]$previous.Groups['big'].Value }
        $previousSmall = if ($previous.Success -and $previous.Groups['small'].Success) { [int]$previous.Groups['small'].Value }
        $previousTag = if ($previous.Success) { $previous.Groups['tag'].Value.ToUpperInvariant() }
        if ($tag -eq 'NC') {
            if ($previousTag -in 'NCOP','NCED') { $tag = $previousTag }
            elseif ($file.BaseName -match '(?i)\.(NCOP|NCED)\.\d+\.') { $tag = $Matches[1].ToUpperInvariant() }
            elseif ($file.BaseName -match '(?i)^(?:\[[^\]]+\]\s*)*(?:NC)?(OP|ED)(?=[\d ._\-\[（(]|$)') { $tag = 'NC' + $Matches[1].ToUpperInvariant() }
            else { throw "NCOP/NCED 无法按原名识别，请在映射明确填写 category：$relative" }
        }
        $priority = if ($tag -in 'NCOP','NCED') { 'NC' } else { $tag }
        if ($priority -notin $profileData.SpecialOrder) { throw "特典分类未配置优先级：$tag" }
        $outputTag = if ($tag -eq 'StorySP') { 'SP' } else { $tag }
        $subtype = $edit.subtype
        if (!$subtype -and $previousTag -like 'SP.*') { $subtype = $previousTag.Substring(3) }
        if (!$subtype -and $outputTag -eq 'SP' -and $file.BaseName -match '(?i)\.SP\.IV\.\d+\.') { $subtype = 'IV' }
        if (!$subtype -and $outputTag -eq 'SP' -and $file.BaseName -match '(?i)(?:^|[ ._\[(])IV(?=\d|[ ._\])]|$)') { $subtype = 'IV' }
        if ($subtype) {
            if ($outputTag -ne 'SP' -or !$profileData.SpecialSubtypes.ContainsKey($subtype)) { throw "未知或不适用的特典子类：$subtype ($relative)" }
            $outputTag = "SP.$($subtype.ToUpperInvariant())"
        }
        $explicitEpisode = $edit.tmdbEpisode
        if ($null -ne $explicitEpisode -and ($Kind -eq 'Movie' -or [int]$explicitEpisode -lt 0)) { throw "TMDB 集号不适用：$relative" }
        if ($null -ne $explicitEpisode -and $TmdbSeasonFile -and !$official.Contains([int]$explicitEpisode)) {
            throw "映射的 TMDB 集号 $explicitEpisode 未见于已提供的 Season 0：$relative"
        }
        $sidecars = @(
            foreach ($sidecar in (Get-ChildItem -LiteralPath $file.DirectoryName -File)) {
                if ($sidecar.Extension -notin '.ass','.ssa','.srt','.vtt','.sup','.nfo') { continue }
                if ($sidecar.Name.StartsWith("$($file.BaseName).",[StringComparison]::OrdinalIgnoreCase)) {
                    @{path=$sidecar.FullName; suffix=$sidecar.Name.Substring($file.BaseName.Length)}
                }
            }
        )
        [ordered]@{
            file=$file; folder=($folder ?? $tag); priority=$priority; tag=$outputTag; type=$tag
            previousBig=$previousBig; previousSmall=$previousSmall; tmdbEpisode=$explicitEpisode
            order=$edit.order; edit=$edit; sidecars=$sidecars; big=$null; small=$null
        }
    }
)
if (!$found.Count) { throw '特典目录中没有匹配的视频或经选择的 ISO。' }
foreach ($path in $mapped.Keys) { if ($found.file.FullName -inotcontains $path) { throw "映射文件不在本批特典中：$path" } }

$ordered = @(
    $found | Where-Object { $null -ne $_.tmdbEpisode } | Sort-Object tmdbEpisode
    foreach ($priority in $profileData.SpecialOrder) {
        $group = @($found | Where-Object { $null -eq $_.tmdbEpisode -and $_.priority -eq $priority } |
            Sort-Object { $_.order ?? [int]::MaxValue }, { $_.previousSmall ?? [int]::MaxValue },
                { Get-FilmSortKey $_.file.BaseName }, { $_.file.FullName })
        if ($priority -ne 'NC') { $group; continue }
        $ops = @($group | Where-Object type -eq 'NCOP')
        $eds = @($group | Where-Object type -eq 'NCED')
        if ($NoAlternate) { $ops; $eds; continue }
        for ($i=0; $i -lt [math]::Max($ops.Count,$eds.Count); $i++) {
            if ($i -lt $ops.Count) { $ops[$i] }
            if ($i -lt $eds.Count) { $eds[$i] }
        }
    }
)
$used = [Collections.Generic.HashSet[int]]::new()
$smallByType = @{}
foreach ($entry in $ordered) {
    $bare = $Kind -eq 'Series' -and $entry.type -in $profileData.BareSpecialTypes
    if ($Kind -eq 'Series') {
        if ($null -ne $entry.tmdbEpisode) { $entry.big = [int]$entry.tmdbEpisode }
        elseif (!$Renumber -and $null -ne $entry.previousBig) {
            if ($official.Contains($entry.previousBig)) { throw "既有 E$($entry.previousBig) 属于 TMDB 保留集号，请明确核对并填写 tmdbEpisode：$($entry.file.Name)" }
            $entry.big = $entry.previousBig
        }
        if ($null -ne $entry.big -and !$used.Add($entry.big)) { throw "大集号重复：E$($entry.big)" }
    }
    if (!$bare) {
        if (!$smallByType.ContainsKey($entry.tag)) { $smallByType[$entry.tag] = [Collections.Generic.HashSet[int]]::new() }
        if (!$Renumber -and $null -ne $entry.previousSmall) {
            if (!$smallByType[$entry.tag].Add($entry.previousSmall)) { throw "$($entry.tag) 小集号重复：$($entry.previousSmall)" }
            $entry.small = $entry.previousSmall
        }
    }
}
$next = $StartEpisode
$jobs = @(
    foreach ($entry in $ordered) {
        if ($Kind -eq 'Series' -and $null -eq $entry.big) {
            while ($official.Contains($next) -or $used.Contains($next)) { $next++ }
            $entry.big = $next
            [void]$used.Add($next)
            $next++
        }
        if ($smallByType.ContainsKey($entry.tag) -and $null -eq $entry.small) {
            $number = 1
            while (!$smallByType[$entry.tag].Add($number)) { $number++ }
            $entry.small = $number
        }
        $file = $entry.file
        $edit = $entry.edit
        # 沿用同作品文件名中可辨认的来源与处理历史，技术字段仍用探测复核。
        $oldSource = $null
        $oldMarks = @()
        $oldLabel = $null
        if ($file.BaseName -match ($prefix + '.*?(?:^|\.)(?<src>UHD\.BlueRay|BlueRay|WEB-DL|WEBRip|HDTV|DVD|DVDRip)(?<marks>(?:\.(?:BDRip|REMUX))*)(?=\.|$)')) {
            $oldSource = $Matches.src
            $oldMarks = @($Matches.marks.Split('.', [StringSplitOptions]::RemoveEmptyEntries))
            if ($file.BaseName -match '(?i)\.(x264|x265|SVT-AV1)\b') { $oldLabel = $Matches[1] }
        }
        $inPlace = !$OutputRoot
        $job = [ordered]@{
            source=$file.FullName; mode=$Mode; kind=$Kind; title=$Title; year=$Year; inPlace=$inPlace
            sourceType=$(if ($edit -and $edit.Contains('sourceType')) { $edit.sourceType } elseif ($SourceType) { $SourceType } else { $oldSource })
            processing=(@(if ($edit.processing) { $edit.processing } elseif ($PSBoundParameters.ContainsKey('Processing')) { $Processing } else { $oldMarks }))
            videoLabel=$(if ($edit -and $edit.Contains('videoLabel')) { $edit.videoLabel } elseif ($VideoLabel) { $VideoLabel } else { $oldLabel })
            specialFolder="《$($entry.folder)》"; companions=$entry.sidecars
        }
        if (!$inPlace -and !$LibraryLayout) {
            $relativeFolder = [IO.Path]::GetRelativePath($rootItem.FullName,$file.DirectoryName)
            if ($relativeFolder -ne '.') { $job.relativeOutput = $relativeFolder }
        }
        if ($Kind -eq 'Series') { $job.season=0; $job.episode=$entry.big }
        if ($null -ne $entry.small) { $job.specialTag=$entry.tag; $job.specialIndex=$entry.small }
        if ($edit.options) {
            foreach ($key in $edit.options.Keys) { $job[$key] = $edit.options[$key] }
        }
        $job
    }
)
$fullOutput = if ($OutputRoot) { Get-FilmPath $OutputRoot (Get-Location).ProviderPath }
Write-FilmJson $Manifest ([ordered]@{version=1; outputRoot=$fullOutput; libraryLayout=[bool]$LibraryLayout; jobs=$jobs})
Write-Host "特典批次清单 $Manifest（$($jobs.Count) 个文件）"
