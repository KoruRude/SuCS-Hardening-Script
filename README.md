# SuCS Hardening Script

Interactive Windows 10 security hardening PowerShell script (Southern Utah Cyber Security / CyberPatriot-style workflow).

## What it does
- Runs section-by-section (Sections 0-17) with confirmation prompts
- Start prompt supports `Y` (run from start) or a section number (jump to section)
- End-of-section prompt: `Enter` continue, `s` skip next section, `q` quit
- Fail-safe mode: pauses/stops on failures for manual review
- Comprehensive logging (session ID, timestamps, per-step results, final summary)
- Evidence export (users/groups/services/firewall/policy summaries, etc.)
- Password prompts use unmasked `Read-Host` (plain text shown) by request; values are not stored or logged
- Includes optional admin account setup (create if missing / reset if exists), with guard against using `Administrator`
- Includes bulk local-user password change option (can exclude one operator-specified account) plus individual remediation

## Usage (Windows 10, elevated PowerShell)
```powershell
Set-ExecutionPolicy Bypass -Scope Process -Force
.\SuCS-Script.ps1
```

Optional parameters:
- `-LogPath <path>`: custom log file path
- `-AutoConfirm`: skip confirmation prompts (not recommended)
- `-FailSafe:$false`: continue past failures automatically

## Notes
- Review the CyberPatriot README/forensics questions before making changes.
- Some settings may require reboot.
- Domain GPO may override local policy changes.
- Use a strong password that meets local/domain complexity requirements.


## Credits / AI Disclaimer
- **Author/Maintainer:** KoruRude
- **AI assistance:** Big Pickle (via OpenCode) assisted with drafting and editing this script/documentation.

This project includes AI-assisted content. Review, test, and validate the script in a safe environment (VM/snapshot) before using it on any system you care about. You are responsible for understanding and approving any changes it makes.
