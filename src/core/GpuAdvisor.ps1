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
                $safeVen = [regex]::Escape($VendorId)
                $safeDev = [regex]::Escape($DeviceId)
                $matchDev = ($VendorId -and $DeviceId -and ([string]$props.MatchingDeviceId -match "VEN_$safeVen.*DEV_$safeDev"))
                $matchName = ($AdapterName -and ([string]$props.DriverDesc -eq $AdapterName))
                if (-not ($matchDev -or $matchName)) { continue }

                $qw = $props.'HardwareInformation.qwMemorySize'
                if ($null -ne $qw) {
                    $bytes = [uint64]0
                    if ($qw -is [byte[]] -and $qw.Length -ge 8) {
                        $bytes = [BitConverter]::ToUInt64($qw, 0)
                    } elseif ($qw -is [byte[]] -and $qw.Length -eq 4) {
                        $bytes = [uint64][BitConverter]::ToUInt32($qw, 0)
                    } elseif ($qw -is [long] -or $qw -is [int]) {
                        $bytes = [BitConverter]::ToUInt64([BitConverter]::GetBytes([int64]$qw), 0)
                    } else {
                        $bytes = [uint64]$qw
                    }
                    if ($bytes -gt 0) {
                        return [math]::Round($bytes / 1MB, 0)
                    }
                }
            }
        }
    } catch { <# Fall back to AdapterRAM bytes when registry qwMemorySize query fails #> $null = $_ }

    if ($null -ne $FallbackBytes) {
        $fb = if ($FallbackBytes -is [int]) {
            [uint64][BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$FallbackBytes), 0)
        } elseif ($FallbackBytes -is [long]) {
            [BitConverter]::ToUInt64([BitConverter]::GetBytes([int64]$FallbackBytes), 0)
        } else {
            try { [uint64]$FallbackBytes } catch { [uint64]0 }
        }
        if ($fb -gt 0) {
            return [math]::Round($fb / 1MB, 0)
        }
    }
    return 0
}

function Get-WinForgeWindowsUpdateGpuOffers {
    param([int]$TimeoutSeconds = 8)
    $offers = @()
    $session = $null
    $searcher = $null
    $job = $null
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
        } else {
            try { $job.RequestAbort() } catch { <# Best-effort WU search abort #> $null = $_ }
        }
    } catch { <# Return empty list when Windows Update GPU query fails #> $null = $_ }
    finally {
        foreach ($comObj in @($job, $searcher, $session)) {
            if ($comObj) {
                try { [System.Runtime.InteropServices.Marshal]::ReleaseComObject($comObj) | Out-Null } catch { <# Best-effort COM release #> $null = $_ }
            }
        }
    }
    return $offers
}

function Get-WinForgeOnlineNvidiaLatest {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $url = "https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php?func=DriverManualLookup&osID=57&languageCode=1033&isWHQL=1&sort1=0&numberOfResults=2"
        $resp = Invoke-RestMethod -Uri $url -UseBasicParsing -TimeoutSec 5 -ErrorAction Stop
        if ($resp -and $resp.IDS -and $resp.IDS.Count -gt 0) {
            $d = $resp.IDS[0].downloadInfo
            return [PSCustomObject]@{
                Version = [string]$d.Version
            }
        }
    } catch { <# Return null when NVIDIA online driver lookup fails or times out #> $null = $_ }
    return $null
}

function Get-WinForgeWingetPackageLatestVersion {
    <# Queries latest Winget catalog version for a vendor GPU package (e.g. AMD Adrenalin or Intel Arc) safely. #>
    param([Parameter(Mandatory = $true)][string]$PackageId)
    if (-not (Get-Command Test-WinForgeWinget -ErrorAction SilentlyContinue)) { return "" }
    if (-not (Test-WinForgeWinget)) { return "" }
    $prevEnc = $null
    try {
        try {
            $prevEnc = [Console]::OutputEncoding
            [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        } catch { <# Non-interactive hosts may disallow OutputEncoding changes #> $null = $_ }
        $raw = & winget.exe show --id $PackageId --exact --source winget --accept-source-agreements --disable-interactivity 2>$null
        if ($LASTEXITCODE -ne 0) { return "" }
        foreach ($line in $raw) {
            if ($line -match '^\s*Version:\s*(.+)$') { return $Matches[1].Trim() }
        }
    } catch { <# Return empty version when winget show fails #> $null = $_ }
    finally {
        if ($prevEnc) { try { [Console]::OutputEncoding = $prevEnc } catch { <# Best-effort encoding restore #> $null = $_ } }
    }
    return ""
}

function Get-WinForgeGpuDiagnostics {
    param([switch]$CheckWindowsUpdate)

    $gpus = @()
    $controllers = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)
    $pnpDrivers = @(Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='DISPLAY'" -ErrorAction SilentlyContinue)

    $wuDrivers = @()
    if ($CheckWindowsUpdate) {
        $wuDrivers = @(Get-WinForgeWindowsUpdateGpuOffers -TimeoutSeconds 6)
    }

    $nvLatest = $null
    $amdLatest = ""
    $intelLatest = ""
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
            $parsedDate = $null
            if ($driverDate -is [datetime]) {
                $parsedDate = $driverDate
            } else {
                $dtOut = [datetime]::MinValue
                if ([datetime]::TryParse([string]$driverDate, [ref]$dtOut)) { $parsedDate = $dtOut }
            }
            if ($parsedDate) {
                $ageDays = [int]((Get-Date) - $parsedDate).TotalDays
                $dateText = $parsedDate.ToString("yyyy-MM-dd")
            }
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
                    $canProbeNv = $CheckWindowsUpdate -or (-not (Get-Command Test-WinForgeInternetConnection -ErrorAction SilentlyContinue)) -or (Test-WinForgeInternetConnection)
                    if ($canProbeNv) {
                        $nvLatest = Get-WinForgeOnlineNvidiaLatest
                    }
                }
                $recKey = "GpuRecNvidia"
                $verDisplay = if ($nvLatest -and $nvLatest.Version) { "$friendlyVer (Latest: $($nvLatest.Version))" } else { $friendlyVer }
                $recArgs = @($verDisplay, $dateText)
                $nvOutdated = $false
                if ($nvLatest -and $nvLatest.Version) {
                    $curV = $null; $latV = $null
                    if ([version]::TryParse($friendlyVer, [ref]$curV) -and [version]::TryParse($nvLatest.Version, [ref]$latV)) {
                        $nvOutdated = ($curV -lt $latV)
                    } else {
                        $nvOutdated = ($friendlyVer -ne $nvLatest.Version)
                    }
                }
                if ($nvOutdated -or $ageDays -gt 120 -or $ageDays -lt 0) {
                    $statusKey = "StatusGpuUpdate"
                }
            }
            "1002" {
                $vendorName = "AMD Radeon"
                $portalUrl = "https://www.amd.com/en/support/download/drivers.html"
                $primaryTool = "TechPowerUp.GPU-Z"
                $recKey = "GpuRecAmd"
                if ($CheckWindowsUpdate -and (-not $vendorsSeen["1002"])) {
                    $vendorsSeen["1002"] = $true
                    $amdLatest = Get-WinForgeWingetPackageLatestVersion -PackageId "AMD.Adrenalin"
                }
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
                $intelVer = ""
                if ($isLegacyUhd) {
                    $portalUrl = "https://www.intel.com/content/www/us/en/download/776137/intel-7th-10th-gen-processor-graphics-windows.html"
                    $recKey = "GpuRecIntelLegacy"
                } else {
                    $portalUrl = "https://www.intel.com/content/www/us/en/download/785597/intel-arc-iris-xe-graphics-windows.html"
                    $recKey = "GpuRecIntelArc"
                    if ($CheckWindowsUpdate -and (-not $vendorsSeen["8086_ARC"])) {
                        $vendorsSeen["8086_ARC"] = $true
                        $intelLatest = Get-WinForgeWingetPackageLatestVersion -PackageId "Intel.GraphicsSoftware"
                    }
                    $intelVer = $intelLatest
                }
                $intelVerDisplay = if ($intelVer) { "$rawVer (Latest: $intelVer)" } else { $rawVer }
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
