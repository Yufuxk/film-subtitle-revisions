#Requires -Version 7.2
<#
.SYNOPSIS
只清理 MKV 的容器标题和 Matroska Tags，默认预览。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string[]]$Path,
    [string]$ProfilePath = (Join-Path $PSScriptRoot 'Profile.psd1'),
    [switch]$Recurse,
    [switch]$Execute
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
Import-Module (Join-Path $PSScriptRoot 'FilmTools.psm1')
$profileData=Import-PowerShellDataFile -LiteralPath $ProfilePath
$merge=Get-FilmTool $profileData mkvmerge
$files=@(
    foreach ($source in $Path) {
        $item=Get-Item -LiteralPath $source
        if ($item -is [IO.DirectoryInfo]) { Get-ChildItem -LiteralPath $item.FullName -Filter *.mkv -Recurse:$Recurse -File }
        elseif ($item.Extension -ieq '.mkv') { $item }
        else { throw "只接受明确的 MKV 文件或目录：$source" }
    }
)
if (!$files.Count) { throw '未找到 MKV。' }
$jobs=@(
    foreach ($file in ($files | Sort-Object FullName -Unique)) {
        if ($file.FullName -match '(?i)[\\/](BDMV|VIDEO_TS|CERTIFICATE)[\\/]') { throw "不能修改原盘目录：$($file.FullName)" }
        $info=Get-FilmMkvInfo $file.FullName $merge
        if ($info.container.type -ne 'Matroska') { throw "不是 Matroska 文件：$($file.FullName)" }
        $needsEdit=[bool]($info.container.properties.title -or $info.track_tags.Count -or $info.global_tags.Count)
        Write-Host "$($file.FullName) 需清理=$needsEdit"
        if ($needsEdit) { @{stamp=(Get-FilmStamp $file.FullName); before=$info} }
    }
)
if (!$Execute -or !$jobs.Count) { return }
$editor=Get-FilmTool $profileData mkvpropedit
foreach ($job in $jobs) {
    $file=Get-FilmStamp $job.stamp.path
    if ($file.bytes -ne $job.stamp.bytes -or $file.writeTicks -ne $job.stamp.writeTicks) { throw "文件在预检后变化：$($file.path)" }
    & $editor $file.path --edit info --set 'title=' --tags 'all:'
    if ($LASTEXITCODE -ne 0) { throw "清理标签失败（$LASTEXITCODE）：$($file.path)" }
    $after=Get-FilmMkvInfo $file.path $merge
    $before=$job.before
    if ($after.container.properties.title -or $after.track_tags.Count -or $after.global_tags.Count) { throw "仍有标题或 Tag：$($file.path)" }
    foreach ($track in ($before.tracks + $after.tracks)) {
        foreach ($key in @($track.properties.Keys | Where-Object { $_ -like 'tag_*' })) {
            $track.properties.Remove($key)
        }
    }
    foreach ($key in 'tracks','chapters','attachments') {
        if ((ConvertTo-Json -InputObject $before[$key] -Depth 30 -Compress) -cne
            (ConvertTo-Json -InputObject $after[$key] -Depth 30 -Compress)) { throw "清理后 $key 有变化：$($file.path)" }
    }
    Write-Host "标题、Tag 和轨道结构已核验：$($file.path)"
}
