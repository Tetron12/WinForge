# Security Policy

## Scope & Execution Model

WinForge automates Windows system configuration, Winget software deployment, Appx package removal, and registry tweaks on Windows 11. Because system-wide changes require administrative rights:

- **Privilege Elevation**: WinForge inspects current permissions and requests Windows UAC elevation when launched without Administrator privileges (falling back gracefully in interactive mode if UAC is declined). Elevated launches re-extract and verify the payload SHA-256 inside an Admin-only `%ProgramData%\WinForge\runtime\` directory (`S-1-5-18` / `S-1-5-32-544`) before executing.
- **Package Sources**: Applications, GPU utilities, and core runtimes are installed from official upstream Winget package identifiers defined in [`config/applications.json`](config/applications.json) and [`config/gpu_drivers.json`](config/gpu_drivers.json) rather than bundled third-party binaries.
- **Auditability & Build Integrity**: `WinForge.cmd` (published on GitHub Releases and excluded from git history) is a plain-text Windows command + PowerShell bundle generated deterministically from the modular sources (`src/`, `config/`, `.github/logo.png`) via [`tools/Compile.ps1`](tools/Compile.ps1). Users and reviewers can inspect, verify `Get-FileHash .\WinForge.cmd -Algorithm SHA256`, preview operations with `-DryRun`, or rebuild locally before execution.
- **Transparency**: Operations, Winget exit codes, and errors are recorded cleanly in the expandable UI log viewer and `%TEMP%\WinForge\winforge.log`.

## Scope of Support

Only the latest `main` branch and its freshly compiled [GitHub Release `WinForge.cmd`](https://github.com/Tetron12/WinForge/releases/latest) artifact are actively maintained with security fixes.

## Reporting a Vulnerability

Please **do not** disclose security vulnerabilities, malicious package hijacks, or privilege escalation flaws in public GitHub issues.

Instead:
1. Use GitHub's **Security -> Advisories -> Report a vulnerability** ("Private vulnerability reporting") feature on this repository.
2. Include the affected file or script section, reproduction steps, Windows/PowerShell version, and potential impact.

We will review verified reports promptly and coordinate a fix before public disclosure.
