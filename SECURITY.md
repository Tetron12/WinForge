# Security Policy

## Scope & Execution Model

WinForge automates Windows system configuration, Winget software deployment, Appx package removal, and registry tweaks on Windows 10 and Windows 11. Because system-wide changes require administrative rights:

- **Privilege Elevation**: WinForge checks current permissions and requests Windows UAC elevation when launched without Administrator privileges.
- **Package Sources**: Applications, GPU utilities, and core runtimes are installed from official upstream Winget package identifiers defined in `config\applications.json` and `config\gpu_drivers.json` rather than bundled third-party binaries.
- **Auditability & Build Integrity**: `dist\WinForge.ps1` is plain-text PowerShell generated directly from the modular sources (`scripts/`, `functions/`, `config/`, `xaml/`, `assets/`) via `Compile.ps1`. Users and reviewers can inspect, verify `Get-FileHash .\dist\WinForge.ps1 -Algorithm SHA256`, or rebuild `dist\WinForge.ps1` locally before running it.
- **Transparency**: The PowerShell console remains visible alongside the GUI so every command, Winget exit code, and error is observable in real time.

## Scope of Support

Only the latest `main` branch and its freshly compiled `dist\WinForge.ps1` artifact are actively maintained with security fixes.

## Reporting a Vulnerability

Please **do not** disclose security vulnerabilities, malicious package hijacks, or privilege escalation flaws in public GitHub issues.

Instead:
1. Use GitHub's **Security → Advisories → Report a vulnerability** ("Private vulnerability reporting") feature on this repository.
2. Include the affected file or script section, reproduction steps, Windows/PowerShell version, and potential impact.

We will review verified reports promptly and coordinate a fix before public disclosure.
