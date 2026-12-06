<#
.SYNOPSIS
    Compiles WinForge into a standalone single-file PowerShell script (dist\WinForge.ps1)
    with UTF-8 BOM for Windows PowerShell 5.1 & PowerShell 7+ compatibility.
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

# 3. Embed all JSON configs
$cfgFiles = Get-ChildItem -Path (Join-Path $root "config") -Filter "*.json" | Sort-Object Name
foreach ($c in $cfgFiles) {
    $rawJson = [System.IO.File]::ReadAllText($c.FullName, [System.Text.Encoding]::UTF8)
    $safeJson = $rawJson -replace "(?m)^'@", "' @"
    $null = $sb.AppendLine("`$sync.configs.$($c.BaseName) = @'")
    $null = $sb.AppendLine($safeJson)
    $null = $sb.AppendLine("'@ | ConvertFrom-Json")
}

# 4. Embed Base64 visual assets
$assetsObj = [ordered]@{
    LogoPng   = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "assets\winforge_logo.png")))
    HeaderJpg = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "assets\winforge_header_opt.jpg")))
    LogoIco   = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "assets\winforge.ico")))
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

$outFile = Join-Path $distDir "WinForge.ps1"
$normalizedOutput = $sb.ToString() -replace "`r`n", "`n"
[System.IO.File]::WriteAllText($outFile, $normalizedOutput, [System.Text.UTF8Encoding]::new($true))

$sizeKB = [math]::Round((Get-Item $outFile).Length / 1KB, 1)
Write-Host "Compiled standalone WinForge.ps1 ($sizeKB KB) -> $outFile"

if ($Run) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File $outFile
}
