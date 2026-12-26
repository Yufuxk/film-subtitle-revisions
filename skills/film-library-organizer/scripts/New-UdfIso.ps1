#Requires -Version 7.2
<#
.SYNOPSIS
在终端将目录内容封装为 UDF 2.50 ISO。
.DESCRIPTION
使用 Windows IMAPI 2 生成镜像，无需物理光驱。目标必须位于源目录之外且尚不存在。
源目录的内容直接进入镜像根。输出百分比、写入字节数和最终路径。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Output,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]{1,32}$')][string]$VolumeLabel
)
$ErrorActionPreference='Stop'
if (!$IsWindows) { throw 'UDF ISO CLI 需要 Windows 的 IMAPI 2。' }
$directory=Get-Item -LiteralPath $Source
if ($directory -isnot [IO.DirectoryInfo]) { throw "源必须是目录：$Source" }
$destination=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
$sourcePrefix=$directory.FullName.TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar
if ([IO.Path]::GetExtension($destination) -ine '.iso' -or
    $destination.StartsWith($sourcePrefix,[StringComparison]::OrdinalIgnoreCase) -or (Test-Path -LiteralPath $destination)) {
    throw '目标须为源目录之外、尚不存在的 .iso 文件。'
}
$outDir=[IO.Path]::GetDirectoryName($destination)
if (!(Test-Path -LiteralPath $outDir -PathType Container)) { throw "输出父目录不存在：$outDir" }
$files=@(Get-ChildItem -LiteralPath $directory.FullName -Recurse -File -Force)
if (!$files.Count) { throw '源目录中没有文件。' }
$size=[long](($files | Measure-Object Length -Sum).Sum)
$available=[IO.DriveInfo]::new([IO.Path]::GetPathRoot($destination)).AvailableFreeSpace
if ($available -lt $size) { throw "目标盘可用空间不足：需要至少 $size 字节。" }

if (!('FilmUdf.ImageStreamWriter' -as [type])) {
    # IMAPI 的镜像流实现 IStream，PowerShell 不能直接传递其读缓冲区。
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;

namespace FilmUdf
{
    public static class ImageStreamWriter
    {
        public static long Write(object source, string path, long totalBytes)
        {
            var input = (IStream)source;
            var buffer = new byte[4 * 1024 * 1024];
            var countPointer = Marshal.AllocHGlobal(sizeof(int));
            long written = 0;
            int reported = 0;
            try
            {
                using (var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    while (written < totalBytes)
                    {
                        var requested = (int)Math.Min(buffer.Length, totalBytes - written);
                        input.Read(buffer, requested, countPointer);
                        int count = Marshal.ReadInt32(countPointer);
                        if (count <= 0 || count > requested)
                            throw new IOException("IMAPI returned an unexpected number of image bytes.");
                        output.Write(buffer, 0, count);
                        written += count;
                        int percent = (int)(100 * written / totalBytes);
                        if (percent >= reported + 10 || written == totalBytes)
                        {
                            Console.WriteLine("{0}%  {1:N0} / {2:N0} bytes", percent, written, totalBytes);
                            reported = percent;
                        }
                    }
                    output.Flush(true);
                }
                return written;
            }
            finally { Marshal.FreeHGlobal(countPointer); }
        }
    }
}
'@
}
$imapi=New-Object -ComObject IMAPI2FS.MsftFileSystemImage
$tree=$null
$result=$null
$imageStream=$null
$temporary=Join-Path $outDir ".udf-$([guid]::NewGuid().ToString('N')).partial.iso"
try {
    if (0x250 -notin @($imapi.UDFRevisionsSupported)) { throw '本机 IMAPI 不支持写入 UDF 2.50。' }
    $imapi.FreeMediaBlocks=[int]::MaxValue
    $imapi.FileSystemsToCreate=4
    $imapi.UDFRevision=0x250
    $imapi.VolumeName=$VolumeLabel
    $imapi.StageFiles=$false
    $tree=$imapi.Root
    Write-Output "UDF 2.50 | $VolumeLabel | $($files.Count) 个文件 | $($directory.FullName)"
    $tree.AddTree($directory.FullName,$false)
    $result=$imapi.CreateResultImage()
    $total=[long]$result.TotalBlocks * [long]$result.BlockSize
    if ($total -le 0 -or $available -lt $total) { throw "镜像大小无效或目标盘空间不足：$total 字节。" }
    $imageStream=$result.ImageStream
    $written=[FilmUdf.ImageStreamWriter]::Write($imageStream,$temporary,$total)
    if ($written -ne $total -or (Get-Item -LiteralPath $temporary).Length -ne $total) { throw "镜像长度不符：$temporary" }
    [IO.File]::Move($temporary,$destination)
    Write-Output "镜像完成 | $destination | $written 字节"
} finally {
    foreach ($com in $imageStream,$result,$tree,$imapi) {
        if ($com -and [Runtime.InteropServices.Marshal]::IsComObject($com)) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($com) }
    }
    [IO.File]::Delete($temporary)
}
