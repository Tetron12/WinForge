@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # Colored console logger (Core.ps1) and interactive CLI prompts/errors intentionally write to host
        'PSAvoidUsingWriteHost',
        # WinForge uses explicit -DryRun previewing; most flagged functions are WPF UI helpers where -WhatIf is noise
        'PSUseShouldProcessForStateChangingFunctions',
        # Plural nouns accurately describe plural-returning APIs (e.g. Install-WinForgeApps, Get-WinForgePowerPlans)
        'PSUseSingularNouns'
    )
}
