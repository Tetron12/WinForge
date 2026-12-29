# Security Policy

## Scope & Execution Model

WinForge automates Windows system configuration, Winget software deployment, Appx package removal, and registry tweaks on Windows 11. Because system-wide changes require administrative rights:

- **Hardened Privilege Elevation**: WinForge inspects current permissions and requests Windows UAC elevation when launched without Administrator privileges (staying open in locked Test mode in interactive runs if UAC is declined). Elevated launches re-extract and verify the payload SHA-256 — plus `elevate_state.json` via `WINFORGE_ELEVATE_STATE_FILE` — inside an Admin-only `%ProgramData%\WinForge\runtime\` directory (`S-1-5-18` / `S-1-5-32-544`), checking staging directories for `ReparsePoint` symlinks/junctions before executing.
- **Package Sources & Recovery Verification**: Applications, GPU utilities, and core runtimes are installed from official upstream Winget package identifiers defined in [`config/applications.json`](config/applications.json) and [`config/gpu_drivers.json`](config/gpu_drivers.json) rather than bundled third-party binaries. When repairing Winget, downloaded `.msixbundle` packages and extracted `deps.zip` `.appx`/`.msix` dependencies must pass Microsoft Authenticode signature verification (and optional GitHub API `sha256:` digest checks).
- **Auditability & Build Integrity**: `WinForge.cmd` (published on GitHub Releases and excluded from git history) is a plain-text Windows command + PowerShell bundle generated deterministically from the modular sources (`src/`, `config/`, `.github/logo.png`) via [`tools/Compile.ps1`](tools/Compile.ps1). Official release artifacts ship with `WinForge.cmd.sha256` and GitHub build provenance attestations (`actions/attest-build-provenance`), which can be verified with:
  ```powershell
  Get-FileHash .\WinForge.cmd -Algorithm SHA256
  gh attestation verify .\WinForge.cmd --repo Tetron12/WinForge
  ```
- **Data & Runtime Preservation**: Cleanup routines strictly preserve `%USERPROFILE%\OneDrive` personal files, `WebView2` / `EdgeUpdate` update infrastructure, and shortcuts pointing to disconnected removable or network drives.
- **Transparency**: Operations, Winget exit codes, and errors are recorded in the expandable UI log viewer and `%TEMP%\WinForge\winforge.log`. Preview changes safely with `-DryRun` (CLI) or `-DryRunGui` (Test mode).

## Scope of Support

Only the latest `main` branch and its freshly compiled [GitHub Release `WinForge.cmd`](https://github.com/Tetron12/WinForge/releases/latest) artifact are actively maintained with security fixes.

## Reporting a Vulnerability

Please **do not** disclose security vulnerabilities, malicious package hijacks, or privilege escalation flaws in public GitHub issues.

Instead:
1. Use GitHub's **Security -> Advisories -> Report a vulnerability** ([Private vulnerability reporting](https://github.com/Tetron12/WinForge/security/advisories/new)) feature on this repository.
2. Include the affected file or script section, reproduction steps, Windows/PowerShell version, and potential impact.

We will review verified reports promptly and coordinate a fix before public disclosure.
