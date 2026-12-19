<#
.SYNOPSIS
    Compiles WinForge into a standalone single-file Windows command script (dist\WinForge.cmd)
    wrapping the full PowerShell + WPF suite for Windows PowerShell 5.1 & PowerShell 7+.
#>
param(
    [switch]$Run
)

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$distDir = Join-Path $root "dist"
if (-not (Test-Path -LiteralPath $distDir)) {
    New-Item -ItemType Directory -Force -Path $distDir | Out-Null
}

$sb = New-Object System.Text.StringBuilder

# 1. Bootstrap header & parameters
$startScript = [System.IO.File]::ReadAllText((Join-Path $root "scripts\start.ps1"), [System.Text.Encoding]::UTF8)
$null = $sb.AppendLine($startScript)
$null = $sb.AppendLine('$sync.IsCompiled = $true')

# 2. Inline all function modules
$funcFiles = Get-ChildItem -Path (Join-Path $root "functions") -Filter "*.ps1" | Sort-Object Name
foreach ($f in $funcFiles) {
    $null = $sb.AppendLine("# === Module: $($f.Name) ===")
    $null = $sb.AppendLine([System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8))
}

# 3. Embed all JSON configs (gzip + Base64 compressed for compact single-file bundle & faster startup)
$null = $sb.AppendLine(@'
function Expand-WinForgeGzipJson {
    param([Parameter(Mandatory = $true)][string]$Base64Gzip)
    $bytes = [Convert]::FromBase64String($Base64Gzip)
    $ms = New-Object System.IO.MemoryStream (,$bytes)
    try {
        $gz = New-Object System.IO.Compression.GZipStream ($ms, [System.IO.Compression.CompressionMode]::Decompress)
        try {
            $sr = New-Object System.IO.StreamReader ($gz, [System.Text.Encoding]::UTF8)
            try { return ($sr.ReadToEnd() | ConvertFrom-Json) } finally { $sr.Dispose() }
        } finally { $gz.Dispose() }
    } finally { $ms.Dispose() }
}
'@)
$cfgFiles = Get-ChildItem -Path (Join-Path $root "config") -Filter "*.json" | Sort-Object Name
foreach ($c in $cfgFiles) {
    $rawJson = [System.IO.File]::ReadAllText($c.FullName, [System.Text.Encoding]::UTF8) -replace "`r`n", "`n" -replace "`r", "`n"
    $jsonBytes = [System.Text.Encoding]::UTF8.GetBytes($rawJson)
    $msOut = New-Object System.IO.MemoryStream
    $gzOut = New-Object System.IO.Compression.GZipStream ($msOut, [System.IO.Compression.CompressionLevel]::Optimal, $true)
    $gzOut.Write($jsonBytes, 0, $jsonBytes.Length)
    $gzOut.Dispose()
    $b64Gz = [Convert]::ToBase64String($msOut.ToArray())
    $msOut.Dispose()
    $null = $sb.AppendLine("`$sync.configs.$($c.BaseName) = Expand-WinForgeGzipJson '$b64Gz'")
}

# 4. Embed Base64 visual assets
$assetsObj = [ordered]@{
    LogoPng        = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "assets\winforge_logo.png")))
    HeaderJpg      = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "assets\winforge_header_opt.jpg")))
    AuroraSweepJpg = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "assets\winforge_aurora_sweep.jpg")))
    HaloPng        = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "assets\winforge_halo.png")))
    LogoIco        = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "assets\winforge.ico")))
}
$assetsJson = $assetsObj | ConvertTo-Json -Compress
$null = $sb.AppendLine("`$sync.configs.assets = @'")
$null = $sb.AppendLine($assetsJson)
$null = $sb.AppendLine("'@ | ConvertFrom-Json")

# 5. Embed WPF XAML
$xamlRaw = [System.IO.File]::ReadAllText((Join-Path $root "xaml\MainWindow.xaml"), [System.Text.Encoding]::UTF8)
$null = $sb.AppendLine("`$sync.XamlText = @'")
$null = $sb.AppendLine($xamlRaw)
$null = $sb.AppendLine("'@")

# 6. Append main entrypoint
$mainRaw = [System.IO.File]::ReadAllText((Join-Path $root "scripts\main.ps1"), [System.Text.Encoding]::UTF8)
$null = $sb.AppendLine($mainRaw)

$legacyPs1 = Join-Path $distDir "WinForge.ps1"
if (Test-Path -LiteralPath $legacyPs1) {
    Remove-Item -LiteralPath $legacyPs1 -Force -ErrorAction SilentlyContinue
}
$normalizedOutput = $sb.ToString() -replace "`r`n", "`n"

# Emit self-contained single-file WinForge.cmd (standalone local/USB script, bypasses Windows 11 ExecutionPolicy & MOTW)
$cmdFile = Join-Path $distDir "WinForge.cmd"
$cmdHeaderLines = @(
    '@echo off',
    'setlocal',
    'set "WF_CMD=%~f0"',
    'set "WF_DIR=%TEMP%\WinForge"',
    'if not exist "%WF_DIR%" mkdir "%WF_DIR%" >nul 2>&1',
    'set "WF_PS1=%WF_DIR%\winforge_runtime_%RANDOM%_%RANDOM%.ps1"',
    'set "WF_SHELL=powershell.exe"',
    'where powershell.exe >nul 2>&1 || set "WF_SHELL=pwsh.exe"',
    '%WF_SHELL% -NoProfile -ExecutionPolicy Bypass -Command "$m=''# === WINFORGE_'' + ''PAYLOAD_START ==='';$raw=[IO.File]::ReadAllText($env:WF_CMD,[Text.Encoding]::UTF8);$idx=$raw.IndexOf($m);if($idx -lt 0){exit 1};$ps=$raw.Substring($idx+$m.Length).TrimStart([char]13,[char]10);[IO.File]::WriteAllText($env:WF_PS1,$ps,[Text.UTF8Encoding]::new($true))"',
    'if errorlevel 1 (',
    '    echo WinForge failed to unpack runtime payload.',
    '    if "%~1"=="" pause',
    '    exit /b 1',
    ')',
    '%WF_SHELL% -NoProfile -ExecutionPolicy Bypass -File "%WF_PS1%" %*',
    'set "WF_ERR=%ERRORLEVEL%"',
    'if %WF_ERR% neq 0 (',
    '    if "%~1"=="" pause',
    '    exit /b %WF_ERR%',
    ')',
    'exit /b 0',
    '# === WINFORGE_PAYLOAD_START ==='
)
$cmdContent = (($cmdHeaderLines -join "`r`n") + "`r`n" + ($normalizedOutput -replace "`n", "`r`n"))
[System.IO.File]::WriteAllText($cmdFile, $cmdContent, [System.Text.UTF8Encoding]::new($false))
$cmdSizeKB = [math]::Round((Get-Item $cmdFile).Length / 1KB, 1)
Write-Host "Compiled standalone WinForge.cmd ($cmdSizeKB KB) -> $cmdFile"

if ($Run) {
    & cmd.exe /c "`"$cmdFile`""
}
