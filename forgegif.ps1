#Requires -Version 5.1
<#
.SYNOPSIS
    视频 → GIF（ffmpeg palettegen/paletteuse 高质量方案）
.DESCRIPTION
    交互式选择：视频文件 → 帧率 → 宽度(高度自适应) → 调色板颜色数 → 输出路径。
    也可用参数直接指定，跳过交互。
.PARAMETER InputFile
    输入视频；省略时弹出文件选择框（加 -Cli 改为手动输入路径）。
.PARAMETER Fps
    帧率 1~120，交互默认 24。
.PARAMETER Width
    输出宽度（高度按比例自适应）；0 = 保持原始宽度。
.PARAMETER MaxColors
    调色板颜色数 2~256，交互默认 128。
.EXAMPLE
    .\Convert-VideoToGif.ps1
.EXAMPLE
    .\Convert-VideoToGif.ps1 -i .\demo.mp4 -f 15 -w 480 -c 64 -Start 3 -Duration 5
.NOTES
    依赖 ffmpeg.exe（ffprobe.exe 可选，用于读取源视频信息）；
    放在 PATH 中或与本脚本同目录均可。
#>
[CmdletBinding()]
param(
    [Alias('i')][string]$InputFile,
    [Alias('f')][int]$Fps = 0,          # 0 = 交互询问
    [Alias('w')][int]$Width = -1,       # -1 = 交互询问, 0 = 原始宽度
    [Alias('c')][int]$MaxColors = 0,    # 0 = 交互询问
    [Alias('o')][string]$OutFile,
    [string]$Start,                     # 可选：起始时间，如 00:00:03 或 3.5
    [string]$Duration,                  # 可选：截取时长(秒)
    [ValidateSet('bayer','floyd_steinberg','sierra2','sierra2_4a','none')]
    [string]$Dither = 'bayer',
    [ValidateRange(0,5)][int]$BayerScale = 5,
    [ValidateSet('full','diff','single')][string]$StatsMode = 'full',
    [switch]$Cli,                       # 不用图形文件框
    [switch]$Open                       # 转换完成后打开 GIF
)

# ---------------- 工具函数 ----------------
function Find-Tool {
    param([string]$Name)
    $c = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue
    if ($c) { return @($c)[0].Source }
    if ($PSScriptRoot) {
        $p = Join-Path $PSScriptRoot ($Name + '.exe')
        if (Test-Path -LiteralPath $p) { return (Resolve-Path -LiteralPath $p).Path }
    }
    return $null
}

function Enable-HighDpiSupport {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class ForgeGifDpi {
    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool SetProcessDpiAwarenessContext(IntPtr dpiContext);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool SetProcessDPIAware();
}
'@ -ErrorAction Stop

    try {
        if (-not [ForgeGifDpi]::SetProcessDpiAwarenessContext([IntPtr](-4))) {
            [ForgeGifDpi]::SetProcessDPIAware() | Out-Null
        }
    } catch [EntryPointNotFoundException] {
        [ForgeGifDpi]::SetProcessDPIAware() | Out-Null
    }
}

function Format-Size {
    param([long]$Bytes)
    if ($Bytes -ge 1GB) { '{0:N2} GB' -f ($Bytes / 1GB) }
    elseif ($Bytes -ge 1MB) { '{0:N2} MB' -f ($Bytes / 1MB) }
    elseif ($Bytes -ge 1KB) { '{0:N1} KB' -f ($Bytes / 1KB) }
    else { "$Bytes B" }
}

function Read-Int {
    param([string]$Prompt, [int]$Default, [int]$Min, [int]$Max)
    while ($true) {
        $ans = Read-Host "$Prompt [Enter = $Default]"
        if ([string]::IsNullOrWhiteSpace($ans)) { return $Default }
        $n = 0
        if ([int]::TryParse($ans.Trim(), [ref]$n) -and $n -ge $Min -and $n -le $Max) { return $n }
        Write-Host "  输入无效，请输入 $Min ~ $Max 之间的整数。" -ForegroundColor Yellow
    }
}

function Select-VideoFile {
    if (-not $Cli) {
        try {
            Enable-HighDpiSupport
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
            $dlg = New-Object System.Windows.Forms.OpenFileDialog
            $dlg.Title  = '选择要转换为 GIF 的视频文件'
            $dlg.Filter = '视频文件|*.mp4;*.mkv;*.mov;*.avi;*.webm;*.flv;*.wmv;*.m4v;*.ts;*.mpg;*.mpeg|所有文件|*.*'
            $dlg.CheckFileExists = $true
            $owner = New-Object System.Windows.Forms.Form   # 让对话框置顶，避免被窗口挡住
            $owner.TopMost = $true
            $res  = $dlg.ShowDialog($owner)
            $file = $dlg.FileName
            $owner.Dispose(); $dlg.Dispose()
            if ($res -eq [System.Windows.Forms.DialogResult]::OK) { return $file }
            return $null
        } catch {
            Write-Host '（图形文件框不可用，改为手动输入路径）' -ForegroundColor DarkGray
        }
    }
    $p = Read-Host '请输入视频文件路径（可直接把文件拖进窗口）'
    if ([string]::IsNullOrWhiteSpace($p)) { return $null }
    return $p
}

function Get-VideoInfo {
    param([string]$Probe, [string]$File)
    if (-not $Probe) { return $null }
    try {
        $out = & $Probe -v error -select_streams v:0 `
               -show_entries 'stream=width,height,avg_frame_rate:format=duration' `
               -of json "$File" 2>$null
        if (-not $out) { return $null }
        $o = ($out -join "`n") | ConvertFrom-Json
        $s = $o.streams | Select-Object -First 1
        if (-not $s) { return $null }
        $fps = 0.0
        if ($s.avg_frame_rate -match '^(\d+)/(\d+)$' -and [double]$Matches[2] -gt 0) {
            $fps = [math]::Round([double]$Matches[1] / [double]$Matches[2], 2)
        }
        $dur = 0.0
        if ($o.format.duration) {
            $dur = [double]::Parse([string]$o.format.duration, [Globalization.CultureInfo]::InvariantCulture)
        }
        [pscustomobject]@{ Width = [int]$s.width; Height = [int]$s.height; Fps = $fps; Duration = $dur }
    } catch { return $null }
}

# ---------------- 主流程 ----------------
Write-Host ''
Write-Host '===== Video to GIF Converter =====' -ForegroundColor Cyan

$ffmpeg  = Find-Tool 'ffmpeg'
$ffprobe = Find-Tool 'ffprobe'
if (-not $ffmpeg) {
    Write-Host '未找到 ffmpeg.exe：请安装并加入 PATH，或把 ffmpeg.exe 放到脚本同目录。' -ForegroundColor Red
    Write-Host '  安装示例: winget install ffmpeg' -ForegroundColor DarkGray
    exit 1
}

# 1. 选择文件
if (-not $InputFile) { $InputFile = Select-VideoFile }
if (-not $InputFile) { Write-Host '未选择文件，已取消。' -ForegroundColor Yellow; exit 0 }
$InputFile = $InputFile.Trim().Trim('"').Trim("'")
try { $InputFile = (Resolve-Path -LiteralPath $InputFile -ErrorAction Stop).Path }
catch { Write-Host "文件不存在: $InputFile" -ForegroundColor Red; exit 1 }
Write-Host ("已选择: {0}" -f $InputFile) -ForegroundColor Green

$info = Get-VideoInfo -Probe $ffprobe -File $InputFile
if ($info) {
    Write-Host ('源视频: {0}x{1}, {2} fps, 时长 {3:N1}s' -f $info.Width, $info.Height, $info.Fps, $info.Duration) -ForegroundColor DarkGray
}

# 2. 帧率 / 分辨率 / 颜色数
$defWidth = 640
if ($info -and $info.Width -gt 0 -and $info.Width -lt 640) {
    $defWidth = [int]([math]::Floor($info.Width / 2) * 2)
}
Write-Host ''
if ($Fps -le 0)       { $Fps       = Read-Int -Prompt '帧率 fps（越高越流畅，体积越大）'        -Default 24        -Min 1 -Max 120 }
if ($Width -lt 0)     { $Width     = Read-Int -Prompt '输出宽度 px（高度自适应，0 = 原始宽度）'   -Default $defWidth -Min 0 -Max 7680 }
if ($MaxColors -le 0) { $MaxColors = Read-Int -Prompt '调色板颜色数 max_colors（越少体积越小）' -Default 128       -Min 2 -Max 256 }

# 3. 输出路径
$dir    = Split-Path -Parent $InputFile
$base   = [IO.Path]::GetFileNameWithoutExtension($InputFile)
$defOut = Join-Path $dir ($base + '.gif')
if (-not $OutFile) {
    Write-Host ''
    $ans = Read-Host "输出文件 [Enter = $defOut]"
    $OutFile = if ([string]::IsNullOrWhiteSpace($ans)) { $defOut } else { $ans.Trim().Trim('"') }
}
if (-not [IO.Path]::IsPathRooted($OutFile)) { $OutFile = Join-Path (Get-Location).Path $OutFile }
if (-not [IO.Path]::GetExtension($OutFile)) { $OutFile += '.gif' }
if ($OutFile -eq $InputFile) { $OutFile = Join-Path $dir ($base + '_new.gif') }
$outDir = Split-Path -Parent $OutFile
if ($outDir -and -not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }
if (Test-Path -LiteralPath $OutFile) {
    $ow = Read-Host '输出文件已存在，覆盖? (y = 覆盖 / n = 自动改名)'
    if ($ow -notmatch '^(y|yes)$') {
        $i = 1
        do { $try = Join-Path $outDir ('{0}_{1}.gif' -f $base, $i); $i++ } while (Test-Path -LiteralPath $try)
        $OutFile = $try
    }
}

# 4. 拼滤镜链
$chain = @("fps=$Fps")
if ($Width -gt 0) { $chain += "scale=${Width}:-2:flags=lanczos" }   # -2 保证高度为偶数
$chain += 'split[s0][s1]'
$ditherPart = if ($Dither -eq 'bayer') { "dither=bayer:bayer_scale=$BayerScale" } else { "dither=$Dither" }
$vf = ($chain -join ',') + ";[s0]palettegen=max_colors=${MaxColors}:stats_mode=$StatsMode[p];[s1][p]paletteuse=$ditherPart"

$sizeText = if ($Width -gt 0) { "$Width x 自适应" } else { '原始宽度' }
$ditherText = if ($Dither -eq 'bayer') { "bayer (scale=$BayerScale)" } else { $Dither }
Write-Host ''
Write-Host '---------------------- 转换参数 ----------------------' -ForegroundColor Cyan
Write-Host ("帧率   : {0} fps"  -f $Fps)
Write-Host ("尺寸   : {0}"      -f $sizeText)
Write-Host ("颜色数 : {0}"      -f $MaxColors)
Write-Host ("抖动   : {0}"      -f $ditherText)
if ($Start)    { Write-Host ("起始   : {0}" -f $Start) }
if ($Duration) { Write-Host ("时长   : {0} s" -f $Duration) }
Write-Host ("输出   : {0}"      -f $OutFile)
Write-Host '------------------------------------------------------' -ForegroundColor Cyan
if ((Read-Host '开始转换? (Y/n)') -match '^(n|no)$') { Write-Host '已取消。' -ForegroundColor Yellow; exit 0 }

# 5. 执行
$ffArgs = @('-hide_banner', '-loglevel', 'warning', '-stats')
if ($Start)    { $ffArgs += @('-ss', $Start) }
$ffArgs += @('-i', $InputFile)
if ($Duration) { $ffArgs += @('-t', $Duration) }
$ffArgs += @('-vf', $vf, '-loop', '0', '-y', $OutFile)

Write-Host ''
$sw = [Diagnostics.Stopwatch]::StartNew()
& $ffmpeg @ffArgs
$code = $LASTEXITCODE
$sw.Stop()

if ($code -ne 0 -or -not (Test-Path -LiteralPath $OutFile)) {
    Write-Host "`n转换失败（ffmpeg 退出码 $code）。" -ForegroundColor Red
    if ($code -eq 0) { exit 1 } else { exit $code }
}

$size = (Get-Item -LiteralPath $OutFile).Length
Write-Host ''
Write-Host ('完成！用时 {0:N1}s，大小 {1}' -f $sw.Elapsed.TotalSeconds, (Format-Size $size)) -ForegroundColor Green
Write-Host ('文件位置: {0}' -f $OutFile) -ForegroundColor DarkGray
if ($size -gt 10MB) {
    Write-Host '提示：体积偏大，优先降帧率 -> 降宽度 -> 减颜色数 -> 用 -Dither none 或缩短时长。' -ForegroundColor Yellow
}
if ($Open) { Invoke-Item -LiteralPath $OutFile }
