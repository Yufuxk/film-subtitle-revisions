#Requires -Version 7.2
<#
.SYNOPSIS
读取全部字幕事件供逐条审核，并按已确认的行号与哈希生成内封副本。
.DESCRIPTION
Audit 生成只读 JSON。Prepare 从审核清单生成收据，只有明确删除事件时才生成字幕副本。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory,Position=0)][ValidateSet('Audit','Prepare')][string]$Action,
    [Parameter(Mandatory)][string]$Path,
    [string]$Audit,
    [string]$Review,
    [string]$Output,
    [string]$Receipt,
    [int]$CodePage
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'FilmTools.psm1')
$source = Get-FilmFile $Path
$extension = $source.Extension.ToLowerInvariant()
if ($extension -notin '.ass','.ssa','.srt') { throw "字幕检查支持 ASS、SSA、SRT：$Path" }

function Get-BytesHash {
    param([byte[]]$Bytes)
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes))
}

function Read-Subtitle {
    param([byte[]]$Bytes, [int]$RequestedCodePage)
    [Text.Encoding]::RegisterProvider([Text.CodePagesEncodingProvider]::Instance)
    $head = [Convert]::ToHexString($Bytes,0,[math]::Min(4,$Bytes.Length))
    $bom = 0
    $code = 65001
    switch -Regex ($head) {
        '^0000FEFF' { $code=12001; $bom=4; break }
        '^FFFE0000' { $code=12000; $bom=4; break }
        '^EFBBBF' { $code=65001; $bom=3; break }
        '^FFFE' { $code=1200; $bom=2; break }
        '^FEFF' { $code=1201; $bom=2; break }
    }
    if ($RequestedCodePage) {
        if ($bom -and $code -ne $RequestedCodePage) { throw '指定的代码页与 BOM 冲突。' }
        $code = $RequestedCodePage
    }
    $encoding = [Text.Encoding]::GetEncoding($code,[Text.EncoderFallback]::ExceptionFallback,[Text.DecoderFallback]::ExceptionFallback)
    $content = $encoding.GetString($Bytes,$bom,$Bytes.Length-$bom)
    $roundTrip = $encoding.GetBytes($content)
    $body = [Convert]::ToBase64String($Bytes,$bom,$Bytes.Length-$bom)
    if ([Convert]::ToBase64String($roundTrip) -cne $body -or $content.Contains([char]0)) {
        throw '字幕无法按当前编码无损读写，请确认 -CodePage。'
    }
    $lines = @([regex]::Matches($content,'[^\r\n]*(?:\r\n|\r|\n|$)') | Where-Object Length -gt 0 | ForEach-Object Value)
    @{lines=$lines; encoding=$encoding; bom=$bom}
}

function Get-SubtitleEvents {
    param([string[]]$Lines, [string]$Extension)
    $hints = '(?i)字幕[组組社]|翻[译譯]\s*[:：]|[校校][对對]\s*[:：]|特效\s*[:：]|制作\s*[:：]|[後后]期\s*[:：]|[压壓]制\s*[:：]|[僅仅]限|[刪删]除|支持正版|禁止商[业業]|http[s]?://|www\.|fansub|translated by|timed by'
    $section = ''
    $format = $null
    for ($i=0; $i -lt $Lines.Count; $i++) {
        $line = $Lines[$i].TrimEnd("`r","`n")
        if ($Extension -eq '.srt') {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            $first = $i
            if ($line -notmatch '^\s*\d+\s*$' -or ++$i -ge $Lines.Count -or
                $Lines[$i] -notmatch '^\s*(\d+:\d{2}:\d{2}[,.]\d{3})\s+-->\s+(\d+:\d{2}:\d{2}[,.]\d{3})(?:\s|$)') {
                throw "无法安全解析 SRT 第 $($first+1) 行所在块。"
            }
            $start = $Matches[1]; $end = $Matches[2]
            $i++
            $body = [Collections.Generic.List[string]]::new()
            while ($i -lt $Lines.Count -and ![string]::IsNullOrWhiteSpace($Lines[$i])) {
                if ($Lines[$i] -match '^\s*\d+:\d{2}:\d{2}[,.]\d{3}\s+-->') { throw "SRT 第 $($i+1) 行前缺少分隔。" }
                $body.Add($Lines[$i].TrimEnd("`r","`n")); $i++
            }
            $last = $i - 1
            $text = $body -join "`n"
            $visible = $text -replace '<[^>]*>',''
            [ordered]@{
                line=$first+1; through=$last+1; type='Block'; start=$start; end=$end; text=$text; visible=$visible
                candidate=($visible -match $hints)
                sha256=(Get-BytesHash ([Text.Encoding]::UTF8.GetBytes(($Lines[$first..$last] -join ''))))
            }
            continue
        }
        if ($line -match '^\s*\[([^\]]+)\]\s*$') { $section=$Matches[1]; $format=$null; continue }
        if ($section -ine 'Events') { continue }
        if ($line -match '^\s*Format:\s*(.+)$') {
            $format = @($Matches[1].Split(',') | ForEach-Object Trim)
            if ($format[-1] -ine 'Text' -or 'Start' -notin $format -or 'End' -notin $format) { throw "ASS/SSA 第 $($i+1) 行的事件格式无法安全解析。" }
            continue
        }
        if ($line -notmatch '^\s*(Dialogue|Comment):\s?(.*)$') { continue }
        $type = $Matches[1]
        if (!$format) { throw "ASS/SSA 第 $($i+1) 行前缺少事件 Format。" }
        $values = $Matches[2] -split ',', $format.Count
        if ($values.Count -ne $format.Count) { throw "ASS/SSA 第 $($i+1) 行列数不匹配。" }
        $row = @{}
        for ($field=0; $field -lt $format.Count; $field++) { $row[$format[$field]]=$values[$field] }
        $visible = $row.Text -replace '\{[^}]*\}','' -creplace '\\[Nnh]',' '
        [ordered]@{
            line=$i+1; through=$i+1; type=$type; start=$row.Start; end=$row.End
            style=$row.Style; actor=($row.Name ?? $row.Actor); effect=$row.Effect; text=$row.Text; visible=$visible
            candidate=($visible -match $hints); sha256=(Get-BytesHash ([Text.Encoding]::UTF8.GetBytes($Lines[$i])))
        }
    }
}

$originalBytes = [IO.File]::ReadAllBytes($source.FullName)
$sha = Get-BytesHash $originalBytes
$decoded = Read-Subtitle $originalBytes $CodePage
$events = @(Get-SubtitleEvents $decoded.lines $extension)
if (!$events.Count) { throw "没有可审核的字幕事件：$Path" }
if ($Action -eq 'Audit') {
    if (!$Audit) { throw 'Audit 需要 -Audit 输出路径。' }
    $counts = @{crlf=0; lf=0; cr=0}
    foreach ($line in $decoded.lines) {
        if ($line.EndsWith("`r`n")) { $counts.crlf++ }
        elseif ($line.EndsWith("`n")) { $counts.lf++ }
        elseif ($line.EndsWith("`r")) { $counts.cr++ }
    }
    Write-FilmJson $Audit ([ordered]@{
        version=1; source=$source.FullName; sourceSha256=$sha; codePage=$decoded.encoding.CodePage; bomBytes=$decoded.bom
        lineEndings=$counts; terminalNewline=($decoded.lines[-1] -match '[\r\n]$')
        eventCount=$events.Count; candidates=@($events | Where-Object candidate).Count; events=$events
    })
    Write-Host "全部 $($events.Count) 条事件已写入 $Audit"
    return
}
if (!$Review -or !$Receipt) { throw 'Prepare 需要 -Review 和 -Receipt。' }
$decision = Read-FilmJson $Review
if ($decision.version -ne 1 -or $decision.reviewed -ne $true -or $decision.sourceSha256 -ne $sha -or !$decision.Contains('remove')) {
    throw '审核清单缺少确认、remove 数组，或原字幕哈希已变化。'
}
$remove = [Collections.Generic.HashSet[int]]::new()
$byLine = @{}
foreach ($event in $events) { $byLine[[int]$event.line]=$event }
foreach ($entry in $decision.remove) {
    $target = $byLine[[int]$entry.line]
    if (!$target -or $target.sha256 -ne $entry.sha256 -or !$entry.reason) { throw "待删除事件未精确匹配或缺少理由：第 $($entry.line) 行。" }
    if ($target.type -eq 'Comment') { throw "Comment 可能是 ASS 工程数据，保留第 $($entry.line) 行。仅清理可见字幕事件。" }
    for ($i=$target.line; $i -le $target.through; $i++) {
        if (!$remove.Add($i)) { throw "重复删除项：第 $i 行。" }
    }
}
$resultPath = $source.FullName
$resultHash = $sha
if ($remove.Count) {
    if (!$Output -or [IO.Path]::GetExtension($Output) -ine $extension) { throw "有确认删除项时需要新的 $extension 输出文件。" }
    if ($decision.remove.Count -ge @($events | Where-Object type -ne 'Comment').Count) { throw '所有可见事件都会被删除，请重新核对目标字幕。' }
    $resultPath = Get-FilmPath $Output (Get-Location).ProviderPath
    $keep = @(for ($i=0; $i -lt $decoded.lines.Count; $i++) { if (!$remove.Contains($i+1)) { $decoded.lines[$i] } })
    $newBody = $decoded.encoding.GetBytes(($keep -join ''))
    $bytes = [byte[]]::new($decoded.bom+$newBody.Length)
    [Array]::Copy($originalBytes,$bytes,$decoded.bom)
    [Array]::Copy($newBody,0,$bytes,$decoded.bom,$newBody.Length)
    $stream = [IO.File]::Open($resultPath,'CreateNew','Write','None')
    try { $stream.Write($bytes) } finally { $stream.Dispose() }
    $written = [IO.File]::ReadAllBytes($resultPath)
    $resultHash = Get-BytesHash $written
    $verified = Read-Subtitle $written $decoded.encoding.CodePage
    $expected = @($events | Where-Object { !$remove.Contains($_.line) })
    $actual = @(Get-SubtitleEvents $verified.lines $extension)
    if ($resultHash -ne (Get-BytesHash $bytes) -or $verified.bom -ne $decoded.bom -or
        ($actual.sha256 -join '|') -ne ($expected.sha256 -join '|') -or (Get-FileHash -LiteralPath $source.FullName).Hash -ne $sha) {
        throw "字幕写后差分失败：$resultPath"
    }
}
Write-FilmJson $Receipt ([ordered]@{
    version=1; reviewed=$true; source=$source.FullName; sourceSha256=$sha; path=$resultPath; sha256=$resultHash
    codePage=$decoded.encoding.CodePage; bomBytes=$decoded.bom
    removed=@($decision.remove | Where-Object { $null -ne $_ }).Count; ambiguous=@($decision.ambiguous | Where-Object { $null -ne $_ })
})
Write-Host "审核收据 $Receipt，内封使用 $resultPath"
