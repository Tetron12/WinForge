# WinForge GPU & Driver Advisor - Automatic Multi-GPU Detection & Best Driver Recommendation

function Convert-WinForgeNvidiaVersion {
    param([string]$WindowsDriverVersion)
    if ([string]::IsNullOrWhiteSpace($WindowsDriverVersion)) { return "" }
    $digits = ($WindowsDriverVersion -replace '[^0-9]', '')
    if ($digits.Length -ge 5) {
        $tail = $digits.Substring($digits.Length - 5)
        return "{0}.{1}" -f $tail.Substring(0, 3), $tail.Substring(3, 2)
    }
    return $WindowsDriverVersion
}

function Get-WinForgeGpuVramMB {
    <# Reads 64-bit GPU VRAM (qwMemorySize) when present, bypassing the 4 GB Win32_VideoController cap. #>
    param(
        [string]$VendorId,
        [string]$DeviceId,
        [string]$AdapterName,
        $FallbackBytes = 0
    )

    try {
        $classRoot = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}"
        if (Test-Path -LiteralPath $classRoot) {
            foreach ($sub in (Get-ChildItem -LiteralPath $classRoot -ErrorAction SilentlyContinue)) {
                if ($sub.PSChildName -notmatch '^\d{4}$') { continue }
                $props = Get-ItemProperty -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue
                if (-not $props) { continue }
                $matchDev = ($VendorId -and $DeviceId -and ([string]$props.MatchingDeviceId -match "VEN_$VendorId.*DEV_$DeviceId"))
                $matchName = ($AdapterName -and ([string]$props.DriverDesc -eq $AdapterName))
                if (-not ($matchDev -or $matchName)) { continue }

                $qw = $props.'HardwareInformation.qwMemorySize'
                if ($null -ne $qw) {
                    $bytes = [uint64]0
                    if ($qw -is [byte[]] -and $qw.Length -ge 8) {
                        $bytes = [BitConverter]::ToUInt64($qw, 0)
                    } elseif ($qw -is [byte[]] -and $qw.Length -eq 4) {
                        $bytes = [uint64][BitConverter]::ToUInt32($qw, 0)
                    } else {
                        $bytes = [uint64]$qw
                    }
                    if ($bytes -gt 0) {
                        return [math]::Round($bytes / 1MB, 0)
                    }
                }
            }
        }
    } catch { }

    if ($FallbackBytes -and [uint64]$FallbackBytes -gt 0) {
        return [math]::Round([uint64]$FallbackBytes / 1MB, 0)
    }
    return 0
}

function Get-WinForgeWindowsUpdateGpuOffers {
    param([int]$TimeoutSeconds = 8)
    $offers = @()
    try {
        $session = New-Object -ComObject Microsoft.Update.Session
        $searcher = $session.CreateUpdateSearcher()
        $searcher.Online = $true
        $job = $searcher.BeginSearch("IsInstalled=0 and Type='Driver'", $null, $null)
        $waited = 0
        while (-not $job.IsCompleted -and $waited -lt ($TimeoutSeconds * 10)) {
            Start-Sleep -Milliseconds 100
            $waited++
        }
        if ($job.IsCompleted) {
            $res = $searcher.EndSearch($job)
            foreach ($u in $res.Updates) {
                $title = [string]$u.Title
                if ($title -match 'NVIDIA|AMD|Radeon|Intel.*Graphics|Display|Video|Arc|Iris|GeForce') {
                    $offers += $title
                }
            }
        }
    } catch { }
    return $offers
}

function Get-WinForgeOnlineNvidiaLatest {
    try {
        $url = "https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php?func=DriverManualLookup&osID=57&languageCode=1033&isWHQL=1&sort1=0&numberOfResults=2"
        $resp = Invoke-RestMethod -Uri $url -UseBasicParsing -TimeoutSec 5 -ErrorAction Stop
        if ($resp -and $resp.IDS -and $resp.IDS.Count -gt 0) {
            $d = $resp.IDS[0].downloadInfo
            return [PSCustomObject]@{
                Version = [string]$d.Version
            }
        }
    } catch { }
    return $null
}

function Get-WinForgeWingetPackageLatestVersion {
    <# Queries latest Winget catalog version for a vendor GPU package (e.g. AMD Adrenalin or Intel Arc) safely. #>
    param([Parameter(Mandatory = $true)][string]$PackageId)
    if (-not (Get-Command Test-WinForgeWinget -ErrorAction SilentlyContinue)) { return "" }
    if (-not (Test-WinForgeWinget)) { return "" }
    try {
        $raw = & winget.exe show --id $PackageId --exact --accept-source-agreements --disable-interactivity 2>$null
        foreach ($line in $raw) {
            if ($line -match '^\s*Version:\s*(.+)$') { return $Matches[1].Trim() }
        }
    } catch { }
    return ""
}

function Get-WinForgeGpuDiagnostics {
    param([switch]$CheckWindowsUpdate)

    $gpus = @()
    $controllers = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue
    $pnpDrivers = Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='DISPLAY'" -ErrorAction SilentlyContinue

    $wuDrivers = @()
    if ($CheckWindowsUpdate) {
        $wuDrivers = @(Get-WinForgeWindowsUpdateGpuOffers -TimeoutSeconds 6)
    }

    $nvLatest = $null
    $vendorsSeen = @{}

    foreach ($ctrl in $controllers) {
        $pnpId = [string]$ctrl.PNPDeviceID
        $name = [string]$ctrl.Name
        $rawVer = [string]$ctrl.DriverVersion
        $driverDate = $ctrl.DriverDate

        $venId = ""
        $devId = ""
        if ($pnpId -match 'VEN_([0-9A-Fa-f]{4})') { $venId = $Matches[1].ToUpperInvariant() }
        if ($pnpId -match 'DEV_([0-9A-Fa-f]{4})') { $devId = $Matches[1].ToUpperInvariant() }

        $matchedPnp = $pnpDrivers | Where-Object { $_.DeviceID -eq $pnpId } | Select-Object -First 1
        $infName = if ($matchedPnp) { [string]$matchedPnp.InfName } else { "" }
        $signer = if ($matchedPnp) { [string]$matchedPnp.Signer } else { "" }

        $ageDays = -1
        $dateText = "Unknown"
        if ($driverDate) {
            $ageDays = [int]((Get-Date) - $driverDate).TotalDays
            $dateText = $driverDate.ToString("yyyy-MM-dd")
        }

        $vramMB = Get-WinForgeGpuVramMB -VendorId $venId -DeviceId $devId -AdapterName $name -FallbackBytes $ctrl.AdapterRAM

        $vendorName = "Display"
        $friendlyVer = $rawVer
        $statusKey = "StatusGpuOk"
        $recKey = "GpuRecIntelArc"
        $recArgs = @($rawVer, $dateText)
        $portalUrl = ""
        $primaryTool = "TechPowerUp.GPU-Z"

        switch ($venId) {
            "10DE" {
                $vendorName = "NVIDIA"
                $friendlyVer = Convert-WinForgeNvidiaVersion -WindowsDriverVersion $rawVer
                $portalUrl = "https://www.nvidia.com/Download/index.aspx"
                $primaryTool = "TechPowerUp.NVCleanstall"
                if (-not $vendorsSeen["10DE"]) {
                    $vendorsSeen["10DE"] = $true
                    $nvLatest = Get-WinForgeOnlineNvidiaLatest
                }
                $recKey = "GpuRecNvidia"
                $verDisplay = if ($nvLatest -and $nvLatest.Version) { "$friendlyVer (Latest: $($nvLatest.Version))" } else { $friendlyVer }
                $recArgs = @($verDisplay, $dateText)
                if (($nvLatest -and $nvLatest.Version -and $friendlyVer -ne $nvLatest.Version) -or $ageDays -gt 120 -or $ageDays -lt 0) {
                    $statusKey = "StatusGpuUpdate"
                }
            }
            "1002" {
                $vendorName = "AMD Radeon"
                $portalUrl = "https://www.amd.com/en/support/download/drivers.html"
                $primaryTool = "TechPowerUp.GPU-Z"
                $recKey = "GpuRecAmd"
                $amdLatest = if ($CheckWindowsUpdate) { Get-WinForgeWingetPackageLatestVersion -PackageId "AMD.Adrenalin" } else { "" }
                $amdVerDisplay = if ($amdLatest) { "$rawVer (Latest: $amdLatest)" } else { $rawVer }
                $recArgs = @($amdVerDisplay, $dateText)
                if ($ageDays -gt 120 -or $signer -match 'Microsoft Windows Hardware Compatibility') {
                    $statusKey = "StatusGpuUpdate"
                }
            }
            "8086" {
                $vendorName = "Intel Graphics"
                $primaryTool = "Intel.IntelDriverAndSupportAssistant"
                $isLegacyUhd = ($name -match 'UHD|HD Graphics' -and $name -notmatch 'Arc|Iris Xe') -or ($devId -match '^(19|59|3E|9B|8A|4E)')
                $intelLatest = ""
                if ($isLegacyUhd) {
                    $portalUrl = "https://www.intel.com/content/www/us/en/download/776137/intel-7th-10th-gen-processor-graphics-windows.html"
                    $recKey = "GpuRecIntelLegacy"
                } else {
                    $portalUrl = "https://www.intel.com/content/www/us/en/download/785597/intel-arc-iris-xe-graphics-windows.html"
                    $recKey = "GpuRecIntelArc"
                    if ($CheckWindowsUpdate) { $intelLatest = Get-WinForgeWingetPackageLatestVersion -PackageId "Intel.GraphicsSoftware" }
                }
                $intelVerDisplay = if ($intelLatest) { "$rawVer (Latest: $intelLatest)" } else { $rawVer }
                $recArgs = @($intelVerDisplay, $dateText)
                if ($ageDays -gt 180 -or $ageDays -lt 0) {
                    $statusKey = "StatusGpuUpdate"
                }
            }
            default {
                if ($name -match 'Microsoft Basic Display') {
                    $vendorName = "Microsoft Basic Display"
                    $statusKey = "StatusGpuMissing"
                    $portalUrl = "https://www.catalog.update.microsoft.com/"
                    $recKey = "GpuRecBasic"
                } else {
                    $portalUrl = "https://www.catalog.update.microsoft.com/"
                    $recKey = "GpuRecIntelArc"
                }
            }
        }

        $wuKey = "GpuWuNotChecked"
        $wuArgs = @()
        if ($CheckWindowsUpdate) {
            if ($wuDrivers.Count -gt 0) {
                $wuKey = "GpuWuFound"
                $wuArgs = @(($wuDrivers -join "; "))
            } else {
                $wuKey = "GpuWuNone"
            }
        }

        $recFallback = switch ($recKey) {
            "GpuRecNvidia"      { "NVIDIA branch $($recArgs[0]) ($($recArgs[1])). Prefer WHQL Game Ready or Studio via NVCleanstall / official portal." }
            "GpuRecAmd"         { "AMD Radeon ($($recArgs[0]), $($recArgs[1])). Prefer direct AMD Adrenalin WHQL installer." }
            "GpuRecIntelLegacy" { "Intel 7th-10th Gen UHD ($($recArgs[0]), $($recArgs[1])). Prefer Intel 7th-10th Gen WHQL or Intel DSA." }
            "GpuRecBasic"       { "CRITICAL: Microsoft Basic Display Adapter active. Install vendor GPU driver." }
            default             { "Intel Arc / Iris Xe ($($recArgs[0]), $($recArgs[1])). Install unified Intel Arc & Iris Xe WHQL driver." }
        }

        $gpus += [PSCustomObject]@{
            Name              = $name
            VendorName        = $vendorName
            VendorId          = $venId
            DeviceId          = $devId
            DriverVersion     = $rawVer
            FriendlyVersion   = $friendlyVer
            DriverDate        = $dateText
            DriverAgeDays     = $ageDays
            InfName           = $infName
            VRAMMB            = $vramMB
            StatusKey         = $statusKey
            RecKey            = $recKey
            RecArgs           = $recArgs
            Recommendation    = $recFallback
            WuKey             = $wuKey
            WuArgs            = $wuArgs
            PortalUrl         = $portalUrl
            PrimaryTool       = $primaryTool
        }
    }

    return $gpus
}
