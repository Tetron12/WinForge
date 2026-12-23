<#
.SYNOPSIS
    Compiles WinForge into a standalone single-file Windows command script (dist\WinForge.cmd)
    wrapping the full PowerShell + WPF suite for Windows PowerShell 5.1 & PowerShell 7+.
#>
param(
    [switch]$Run
)

$ErrorActionPreference = "Stop"
$compileSw = [System.Diagnostics.Stopwatch]::StartNew()
$root = $PSScriptRoot
$distDir = Join-Path $root "dist"
if (-not (Test-Path -LiteralPath $distDir)) {
    New-Item -ItemType Directory -Force -Path $distDir | Out-Null
}

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$utf8Read  = [System.Text.Encoding]::UTF8
$sb = New-Object System.Text.StringBuilder (4 * 1024 * 1024)

function Add-WinForgeChunk {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) {
        $null = $sb.Append("`r`n")
        return
    }
    if ($Text.IndexOf("`r") -ge 0) {
        $Text = $Text.Replace("`r`n", "`n").Replace("`r", "`n")
    }
    $null = $sb.Append($Text.Replace("`n", "`r`n"))
    $null = $sb.Append("`r`n")
}

# 1. Bootstrap header & parameters
Add-WinForgeChunk ([System.IO.File]::ReadAllText((Join-Path $root "scripts\start.ps1"), $utf8Read))
$null = $sb.Append('$sync.IsCompiled = $true' + "`r`n")

# 2. Inline all function modules
$funcFiles = Get-ChildItem -Path (Join-Path $root "functions") -Filter "*.ps1" | Sort-Object Name
foreach ($f in $funcFiles) {
    $null = $sb.Append("# === Module: $($f.Name) ===`r`n")
    Add-WinForgeChunk ([System.IO.File]::ReadAllText($f.FullName, $utf8Read))
}

# 3. Embed all JSON configs (Fastest gzip + Base64 for rapid builds & compact bundle; skip heavy payloads on -Help/-ListPresets)
Add-WinForgeChunk @'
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
'@
$cfgFiles = Get-ChildItem -Path (Join-Path $root "config") -Filter "*.json" | Sort-Object Name
$null = $sb.Append("if (-not `$Help) {`r`n")
$null = $sb.Append("    `$sync.LazyGzipConfigs = @{}`r`n")
$deferredLines = New-Object System.Collections.Generic.List[string]
$skipForCliLines = New-Object System.Collections.Generic.List[string]
foreach ($c in $cfgFiles) {
    $rawJson = [System.IO.File]::ReadAllText($c.FullName, $utf8Read)
    if ($rawJson.IndexOf("`r") -ge 0) {
        $rawJson = $rawJson.Replace("`r`n", "`n").Replace("`r", "`n")
    }
    $jsonBytes = $utf8Read.GetBytes($rawJson)
    $msOut = New-Object System.IO.MemoryStream
    $gzOut = New-Object System.IO.Compression.GZipStream ($msOut, [System.IO.Compression.CompressionLevel]::Optimal, $true)
    $gzOut.Write($jsonBytes, 0, $jsonBytes.Length)
    $gzOut.Dispose()
    $b64Gz = [Convert]::ToBase64String($msOut.ToArray())
    $msOut.Dispose()
    if ($c.BaseName -eq "catalog_i18n") {
        # Deferred until ContentRendered in GUI; skipped entirely for -Help/-ListPresets/-Headless
        $deferredLines.Add("        `$sync.LazyGzipConfigs['catalog_i18n'] = '$b64Gz'")
    } elseif ($c.BaseName -eq "app_icons") {
        $skipForCliLines.Add("        `$sync.configs.app_icons = Expand-WinForgeGzipJson '$b64Gz'")
    } else {
        $null = $sb.Append("    `$sync.configs.$($c.BaseName) = Expand-WinForgeGzipJson '$b64Gz'`r`n")
    }
}
if ($skipForCliLines.Count -gt 0 -or $deferredLines.Count -gt 0) {
    $null = $sb.Append("    if (-not `$ListPresets -and -not `$Headless) {`r`n")
    foreach ($sl in $skipForCliLines) { $null = $sb.Append($sl).Append("`r`n") }
    foreach ($dl in $deferredLines) { $null = $sb.Append($dl).Append("`r`n") }
    $null = $sb.Append("    }`r`n")
}
$null = $sb.Append("}`r`n")

# 4. Embed Base64 visual assets
$assetsObj = [ordered]@{
    LogoPng     = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "assets\winforge_logo.png")))
    LogoIco     = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "assets\winforge.ico")))
    OneDrivePng = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "assets\icon_onedrive.png")))
    DefenderPng = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "assets\icon_defender.png")))
    XboxPng     = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "assets\icon_xbox.png")))
}
$assetsJson = $assetsObj | ConvertTo-Json -Compress
$null = $sb.Append("if (-not `$Help -and -not `$ListPresets -and -not `$Headless) {`r`n`$sync.configs.assets = @'`r`n")
$null = $sb.Append($assetsJson)
$null = $sb.Append("`r`n'@ | ConvertFrom-Json`r`n}`r`n")

# 5. Embed WPF XAML
$null = $sb.Append("`$sync.XamlText = @'`r`n")
Add-WinForgeChunk ([System.IO.File]::ReadAllText((Join-Path $root "xaml\MainWindow.xaml"), $utf8Read))
$null = $sb.Append("'@`r`n")

# 6. Append main entrypoint
Add-WinForgeChunk ([System.IO.File]::ReadAllText((Join-Path $root "scripts\main.ps1"), $utf8Read))

$legacyPs1 = Join-Path $distDir "WinForge.ps1"
if (Test-Path -LiteralPath $legacyPs1) {
    Remove-Item -LiteralPath $legacyPs1 -Force -ErrorAction SilentlyContinue
}

# Emit self-contained single-file WinForge.cmd (standalone local/USB script, bypasses Windows 11 ExecutionPolicy & MOTW)
$cmdFile = Join-Path $distDir "WinForge.cmd"
$cmdHeaderLines = @(
    '@echo off',
    'setlocal',
    'set "WF_CMD=%~f0"',
    'set "WF_DIR=%TEMP%\WinForge"',
    'if not exist "%WF_DIR%" mkdir "%WF_DIR%" >nul 2>&1',
    'set "WF_PS1=%WF_DIR%\winforge_runtime_%RANDOM%_%RANDOM%.ps1"',
    'set "WF_SHELL=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"',
    'if not exist "%WF_SHELL%" set "WF_SHELL=pwsh.exe"',
    '"%WF_SHELL%" -NoProfile -ExecutionPolicy Bypass -Command "$m=''# === WINFORGE_''+''PAYLOAD_START ==='';$r=[IO.File]::ReadAllText($env:WF_CMD,[Text.Encoding]::UTF8);$i=$r.IndexOf($m);if($i -lt 0){exit 1};$p=$r.Substring($i+$m.Length).TrimStart([char]13,[char]10);[IO.File]::WriteAllText($env:WF_PS1,$p,[Text.UTF8Encoding]::new($true))"',
    'set "WF_ERR=%ERRORLEVEL%"',
    'if %WF_ERR% neq 0 goto wf_end',
    '"%WF_SHELL%" -NoProfile -ExecutionPolicy Bypass -File "%WF_PS1%" %*',
    'set "WF_ERR=%ERRORLEVEL%"',
    ':wf_end',
    'if %WF_ERR% neq 0 if exist "%WF_PS1%" del /f /q "%WF_PS1%" >nul 2>&1',
    'if %WF_ERR% neq 0 if "%~1"=="" pause',
    'exit /b %WF_ERR%',
    '# === WINFORGE_PAYLOAD_START ==='
)
$cmdHeader = ($cmdHeaderLines -join "`r`n") + "`r`n"
$null = $sb.Insert(0, $cmdHeader)
[System.IO.File]::WriteAllText($cmdFile, $sb.ToString(), $utf8NoBom)
$compileSw.Stop()
$cmdSizeKB = [math]::Round((Get-Item -LiteralPath $cmdFile).Length / 1KB, 1)
$elapsedSec = [math]::Round($compileSw.Elapsed.TotalSeconds, 2)
Write-Host "Compiled standalone WinForge.cmd ($cmdSizeKB KB) in ${elapsedSec}s -> $cmdFile"

if ($Run) {
    & cmd.exe /c "`"$cmdFile`""
}
