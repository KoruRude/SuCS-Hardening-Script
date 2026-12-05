# SurfSecuritySteps

Interactive Windows 10 security hardening PowerShell script (CyberPatriot-style workflow).

## What it does
- Runs section-by-section (Sections 0-17) with confirmation prompts
- Fail-safe mode: pauses/stops on failures for manual review
- Comprehensive logging (session ID, timestamps, per-step results, final summary)
- Evidence export (users/groups/services/firewall/policy summaries, etc.)
- Password prompts use unmasked `Read-Host` (plain text shown) by request; values are not stored or logged

## Usage (Windows 10, elevated PowerShell)
```powershell
Set-ExecutionPolicy Bypass -Scope Process -Force
.\SurfSecuritySteps.ps1
```

Optional parameters:
- `-LogPath <path>`: custom log file path
- `-AutoConfirm`: skip confirmation prompts (not recommended)
- `-FailSafe:$false`: continue past failures automatically

## Notes
- Review the CyberPatriot README/forensics questions before making changes.
- Some settings may require reboot.
- Domain GPO may override local policy changes.
