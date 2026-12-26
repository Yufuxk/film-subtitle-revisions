#Requires -Version 7.2
$ErrorActionPreference = 'Stop'

function Get-FilmTool {
    param($Profile, [string]$Name)
    $registered = $Profile.Tools[$Name]
    if ($registered -and (Test-Path -LiteralPath $registered -PathType Leaf)) { return $registered }
    $command = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { return $command.Source }
    throw "找不到 $Name。请在 Profile.psd1 登记可执行路径，或加入 PATH。"
}

function Read-FilmJson {
    param([string]$Path)
    Get-Content -LiteralPath $Path -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable -Depth 60
}

function Write-FilmJson {
    param([string]$Path, [object]$Value)
    $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $json = ConvertTo-Json -InputObject $Value -Depth 60
    $stream = [IO.File]::Open($fullPath, 'CreateNew', 'Write', 'None')
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($json + [Environment]::NewLine)
        $stream.Write($bytes)
    } finally { $stream.Dispose() }
}

function Get-FilmFile {
    param([string]$Path)
    $file = Get-Item -LiteralPath $Path -Force
    if ($file -isnot [IO.FileInfo] -or $file.Length -eq 0) { throw "需要非空的本地文件：$Path" }
    $file
}

function Get-FilmStamp {
    param([string]$Path)
    $file = Get-FilmFile $Path
    [ordered]@{ path=$file.FullName; bytes=$file.Length; writeTicks=$file.LastWriteTimeUtc.Ticks }
}

function Get-FilmProbe {
    param([string]$Path, [string]$FFprobe)
    $raw = & $FFprobe -v error -show_streams -show_format -show_chapters -of json $Path
    if ($LASTEXITCODE -ne 0) { throw "ffprobe 读取失败（$LASTEXITCODE）：$Path" }
    ($raw -join "`n") | ConvertFrom-Json -AsHashtable -Depth 50
}

function Get-FilmMkvInfo {
    param([string]$Path, [string]$MkvMerge)
    $raw = & $MkvMerge -J $Path
    if ($LASTEXITCODE -ne 0) { throw "mkvmerge -J 读取失败（$LASTEXITCODE）：$Path" }
    $info = ($raw -join "`n") | ConvertFrom-Json -AsHashtable -Depth 50
    if (!$info.container.supported -or @($info.errors).Count -ne 0) { throw "mkvmerge 不支持此输入：$Path" }
    $info
}

function Get-FilmStreams {
    param($Probe)
    $Probe.streams | Where-Object {
        $_.codec_type -in 'video','audio','subtitle' -and !$_.disposition.attached_pic -and !$_.disposition.timed_thumbnails
    }
}

function Get-FilmSortKey {
    param([string]$Name)
    [regex]::Replace($Name, '[0-9]+', { param($m) $m.Value.PadLeft(20, '0') })
}

function Get-FilmLanguage {
    param([string]$Language, $Profile)
    if (!$Language) { return 'und' }
    $key = $Language.ToLowerInvariant().Replace('-', '_')
    if ($Profile.LanguageAliases.ContainsKey($key)) { return $Profile.LanguageAliases[$key] }
    if ($key -match '^([a-z]{2,3})_') { return Get-FilmLanguage $Matches[1] $Profile }
    if ($key -notmatch '^[a-z]{3}$') { throw "请填写有效的三字母轨道语言代码：$Language" }
    $key
}

function Get-FilmAudioLabel {
    param($Stream, $Profile, [string]$Override)
    if ($Override) { return $Override }
    $codec = [string]$Stream.codec_name
    switch ($codec) {
        { $_ -like 'pcm*' } { return 'LPCM' }
        'dts' {
            switch -Regex ($Stream.profile) {
                'DTS:X|DTS-HD MA + DTS:X' { return 'DTS-HD.MA.DTS-X' }
                'Master|DTS-HD MA' { return 'DTS-HD.MA' }
                'DTS-HD' { return 'DTS-HD' }
                'DTS Express' { return 'DTS-Express' }
                'DTS-ES' { return 'DTS-ES' }
            }
            return 'DTS'
        }
        'truehd' { if ($Stream.profile -match 'Atmos') { return 'TrueHD.Atmos' }; return 'TrueHD' }
        'eac3' { if ($Stream.profile -match 'Atmos') { return 'E-AC-3.Atmos' }; return 'E-AC-3' }
    }
    if ($Profile.AudioLabels.ContainsKey($codec)) { return $Profile.AudioLabels[$codec] }
    if (!$codec -or $codec -eq 'unknown') { throw '存在未识别的音频编码，请核实后填写 audioLabel。' }
    $codec.ToUpperInvariant()
}

function Get-FilmVideoLabel {
    param($Stream, $Profile, [string]$Override)
    if ($Override) { return $Override }
    $codec = [string]$Stream.codec_name
    if ($Profile.VideoLabels.ContainsKey($codec)) { return $Profile.VideoLabels[$codec] }
    if (!$codec -or $codec -eq 'unknown') { throw '存在未识别的视频编码，请核实后填写 videoLabel。' }
    $codec.ToUpperInvariant()
}

function Get-FilmFeatures {
    param($Stream)
    $side = @($Stream.side_data_list | ForEach-Object { $_.side_data_type }) -join ' '
    $dolby = @($Stream.side_data_list | Where-Object { $_.side_data_type -match 'DOVI|Dolby Vision' })
    if ($dolby.Count) { 'DV' }
    $hdr10Plus = $side -match '2094-40|HDR10\+'
    if ($hdr10Plus) { 'HDR10+' }
    elseif ($Stream.color_transfer -eq 'smpte2084') {
        if ($Stream.color_primaries -eq 'bt2020' -and ($side -match 'Mastering display' -or $dolby.dv_bl_signal_compatibility_id -contains 1)) { 'HDR10' }
        elseif (!$dolby.Count) { 'HDR' }
    }
    if ($Stream.color_transfer -eq 'arib-std-b67') { 'HLG' }
}

function Get-FilmSafeName {
    param([string]$Name)
    $safe = $Name.Trim() -replace '[<>:"/\\|?*\x00-\x1f]', '_'
    $safe.TrimEnd('.', ' ')
}

function Assert-FilmLeaf {
    param([string]$Name)
    if (!$Name -or (Get-FilmSafeName $Name) -cne $Name -or $Name -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') {
        throw "Windows 文件名或目录名无效：$Name"
    }
}

function Assert-FilmSpace {
    param([string]$Destination, [long]$Bytes)
    $root = [IO.Path]::GetPathRoot($Destination)
    $available = [IO.DriveInfo]::new($root).AvailableFreeSpace
    if ($available -lt $Bytes) { throw "目标盘空间不足：$root。需要 $Bytes 字节，可用 $available 字节。" }
}

function Test-FilmPathBelow {
    param([string]$Path, [string]$Directory)
    $prefix = $Directory.TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar
    $Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
}

function Get-FilmPath {
    param([string]$Path, [string]$Base)
    if (!$Path) { throw '清单中缺少路径。' }
    if ($Path -match '^[a-z][a-z0-9+.-]*://') { throw "需要已可读取的本地或挂载路径：$Path" }
    [IO.Path]::GetFullPath($Path, $Base)
}
