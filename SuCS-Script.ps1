<#
.SYNOPSIS
    SuCS - Interactive Windows 10 Security Hardening Script (Southern Utah Cyber Security)
.DESCRIPTION
    CyberPatriot-style interactive hardening script for Windows 10.
    Runs section-by-section with confirmations, pause-on-failure behavior,
    and comprehensive logging. Designed to be reviewed manually at each stage.

.NOTES
    - Requires Administrator privileges
    - Password prompts use unmasked Read-Host (plain text) by user request
    - Password values are NEVER stored, exported, or written to logs
    - Run in an elevated PowerShell session
    - AI assistance: Big Pickle (via OpenCode) assisted with drafting/editing. Review before use.

.PARAMETER LogPath
    Optional path for log file. Defaults to Desktop\SuCSLogs\<timestamp>-SuCS.log

.PARAMETER FailSafe
    When true (default), stops on step failure and waits for manual intervention.
    Disable with -FailSafe:$false

.PARAMETER AutoConfirm
    When enabled, skips confirmation prompts (NOT recommended for competition use).
#>

[CmdletBinding()]
param(
    [string]$LogPath,
    [bool]$FailSafe = $true,
    [switch]$AutoConfirm = $false
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# -----------------------------------------------------------------------------
# Global State
# -----------------------------------------------------------------------------
$Script:SessionId = [Guid]::NewGuid().ToString()
$Script:StartTime = Get-Date
$Script:SectionResults = @()
$Script:CurrentSection = 0
$Script:LogFile = $null
$Script:FailSafeMode = [bool]$FailSafe
$Script:AutoConfirmMode = [bool]$AutoConfirm
$Script:SkipNextSectionNumber = $null
$Script:QuitRequested = $false
$Script:NextSectionTitle = ''

# -----------------------------------------------------------------------------
# Logging / UX Helpers
# -----------------------------------------------------------------------------
function Initialize-Logging {
    [CmdletBinding()]
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        $desktop = [Environment]::GetFolderPath('Desktop')
        if ([string]::IsNullOrWhiteSpace($desktop)) { $desktop = $env:USERPROFILE }
        $logDir = Join-Path $desktop 'SuCSLogs'
    } else {
        $logDir = Split-Path -Path $Path -Parent
        if ([string]::IsNullOrWhiteSpace($logDir)) { $logDir = (Get-Location).Path }
    }

    if (-not (Test-Path -LiteralPath $logDir)) {
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    }

    if ([string]::IsNullOrWhiteSpace($Path)) {
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $Script:LogFile = Join-Path $logDir "$stamp-SuCS.log"
    } else {
        $Script:LogFile = $Path
    }

    "=== SuCS Session Started ===" | Out-File -FilePath $Script:LogFile -Encoding UTF8
    Write-Log "Session ID: $($Script:SessionId)" "INFO"
    Write-Log "Start Time: $($Script:StartTime)" "INFO"
    Write-Log "FailSafe: $($Script:FailSafeMode) | AutoConfirm: $($Script:AutoConfirmMode)" "INFO"
    Write-Log "Log File: $($Script:LogFile)" "INFO"
}

function Write-Log {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [ValidateSet('INFO','PASS','WARN','ERROR','SKIP','NOTE')][string]$Level = 'INFO'
    )
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line = "[$ts][$Level] $Message"
    $color = switch ($Level) {
        'PASS'  { 'Green' }
        'WARN'  { 'Yellow' }
        'ERROR' { 'Red' }
        'SKIP'  { 'DarkYellow' }
        'NOTE'  { 'Cyan' }
        default { 'Gray' }
    }
    Write-Host $line -ForegroundColor $color
    if ($Script:LogFile) {
        Add-Content -Path $Script:LogFile -Value $line -Encoding UTF8
    }
}

function Write-SectionHeader {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][int]$Number,
        [Parameter(Mandatory = $true)][string]$Title
    )
    $Script:CurrentSection = $Number
    $banner = "=" * 78
    Write-Host ""
    Write-Host $banner -ForegroundColor Cyan
    Write-Host ("SECTION {0}: {1}" -f $Number, $Title) -ForegroundColor Cyan
    Write-Host $banner -ForegroundColor Cyan
    Write-Log "=== SECTION $Number : $Title ===" "INFO"
}

function Get-Confirmation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [switch]$DefaultYes
    )

    if ($Script:AutoConfirmMode) {
        Write-Log "AutoConfirm enabled. Automatically confirmed: $Prompt" "NOTE"
        return $true
    }

    $suffix = if ($DefaultYes) { '[Y/n]' } else { '[y/N]' }
    while ($true) {
        $answer = Read-Host "$Prompt $suffix"
        if ([string]::IsNullOrWhiteSpace($answer)) {
            return [bool]$DefaultYes
        }
        switch ($answer.Trim().ToLowerInvariant()) {
            'y' { return $true }
            'yes' { return $true }
            'n' { return $false }
            'no' { return $false }
            default { Write-Host "Please answer y or n." -ForegroundColor Yellow }
        }
    }
}

function Get-PlainTextInput {
    <#
    .SYNOPSIS
        Reads input as plain text (unmasked) per user request.
    .DESCRIPTION
        Intentionally uses Read-Host without -AsSecureString so the value is visible.
        The value is returned to caller for immediate use only and should never be logged.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Prompt
    )
    Write-Log "Prompting for sensitive input via unmasked Read-Host (value will not be logged/stored)." "NOTE"
    $value = Read-Host $Prompt
    return $value
}

function Get-SectionTransition {
    <#
    .SYNOPSIS
        Prompts at end of a section for continue/skip/quit.
    .OUTPUTS
        'Continue', 'SkipNext', or 'Quit'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][int]$NextSectionNumber,
        [string]$NextSectionTitle = ''
    )

    $label = if ([string]::IsNullOrWhiteSpace($NextSectionTitle)) {
        "Continue to Section $NextSectionNumber"
    } else {
        "Continue to Section $NextSectionNumber ($NextSectionTitle)"
    }

    while ($true) {
        $resp = Read-Host "$label [Enter=continue, s=skip, q=quit]"
        if ($null -eq $resp) { $resp = '' }
        $resp = $resp.Trim().ToLowerInvariant()
        switch ($resp) {
            '' { return 'Continue' }
            'c' { return 'Continue' }
            'continue' { return 'Continue' }
            's' { return 'SkipNext' }
            'skip' { return 'SkipNext' }
            'q' { return 'Quit' }
            'quit' { return 'Quit' }
            default {
                Write-Host "Please press Enter to continue, 's' to skip next section, or 'q' to quit." -ForegroundColor Yellow
            }
        }
    }
}

function Invoke-SectionPause {
    [CmdletBinding()]
    param(
        [string]$Message = "Section paused for manual review. Press Enter to continue",
        [switch]$AllowAbort,
        [int]$NextSectionNumber = -1,
        [string]$NextSectionTitle = ''
    )

    # New standardized end-of-section behavior
    if ($NextSectionNumber -ge 0) {
        $action = Get-SectionTransition -NextSectionNumber $NextSectionNumber -NextSectionTitle $NextSectionTitle
        switch ($action) {
            'SkipNext' {
                Write-Log "Operator chose to skip Section $NextSectionNumber from section boundary prompt." "WARN"
                $Script:SkipNextSectionNumber = $NextSectionNumber
                return 'Continue'
            }
            'Quit' {
                Write-Log "Operator chose to quit at section boundary before Section $NextSectionNumber." "WARN"
                $Script:QuitRequested = $true
                return 'Quit'
            }
            default { return 'Continue' }
        }
    }

    # Legacy/manual pause fallback
    if ($AllowAbort) {
        $resp = Read-Host "$Message (or type Q to quit)"
        if ($resp -match '^(q|quit)$') {
            Write-Log "User aborted execution during manual review pause." "WARN"
            throw "Execution aborted by user."
        }
    } else {
        Read-Host $Message | Out-Null
    }
    return 'Continue'
}

function Add-SectionResult {
    [CmdletBinding()]
    param(
        [int]$Number,
        [string]$Title,
        [ValidateSet('PASS','WARN','FAIL','SKIP')][string]$Status,
        [string]$Notes = ''
    )
    $Script:SectionResults += [PSCustomObject]@{
        Section = $Number
        Title   = $Title
        Status  = $Status
        Notes   = $Notes
        Time    = (Get-Date)
    }
}

function Invoke-Step {
    <#
    .SYNOPSIS
        Runs a step with standard logging and fail-safe behavior.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][scriptblock]$Action,
        [switch]$Critical
    )

    Write-Log "Starting step: $Name" "INFO"
    try {
        & $Action
        Write-Log "Step completed: $Name" "PASS"
        return $true
    } catch {
        Write-Log "Step failed: $Name :: $($_.Exception.Message)" "ERROR"
        if ($Critical -or $Script:FailSafeMode) {
            Write-Host ""
            Write-Host "FAIL-SAFE: Step failed. Manual intervention required before continuing." -ForegroundColor Red
            Write-Host "Error: $($_.Exception.Message)" -ForegroundColor Red
            $choice = Read-Host "Type 'continue' to proceed anyway, or press Enter to stop"
            if ($choice -ne 'continue') {
                throw "Stopped due to failed step: $Name"
            }
            Write-Log "Operator chose to continue after failure: $Name" "WARN"
            return $false
        }
        return $false
    }
}

function Test-AdministratorAccess {
    [CmdletBinding()]
    param()
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-CommandExists {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Name)
    return [bool](Get-Command -Name $Name -ErrorAction SilentlyContinue)
}

function Test-DiskSpace {
    [CmdletBinding()]
    param([int]$MinimumFreeGB = 5)
    $drive = Get-PSDrive -Name C -ErrorAction SilentlyContinue
    if (-not $drive) { return $false }
    $freeGB = [math]::Round(($drive.Free / 1GB), 2)
    Write-Log "C: free space: ${freeGB} GB (minimum required: ${MinimumFreeGB} GB)" "INFO"
    return ($freeGB -ge $MinimumFreeGB)
}

function Test-InternetConnection {
    [CmdletBinding()]
    param()
    try {
        # Lightweight connectivity check; avoids depending on ICMP policy
        $result = Test-NetConnection -ComputerName "www.microsoft.com" -Port 443 -WarningAction SilentlyContinue
        return [bool]$result.TcpTestSucceeded
    } catch {
        return $false
    }
}

# -----------------------------------------------------------------------------
# SECTION 0: PRE-FLIGHT CHECKS & INITIALIZATION
# -----------------------------------------------------------------------------
function Invoke-PreflightChecks {
    [CmdletBinding()]
    param()

    Write-SectionHeader 0 "Pre-Flight Checks & Initialization"

    $ok = $true

    Invoke-Step -Name "Administrator privilege check" -Critical -Action {
        if (-not (Test-AdministratorAccess)) {
            throw "Script is not running as Administrator. Right-click PowerShell and choose 'Run as administrator'."
        }
        Write-Log "Running with Administrator privileges." "PASS"
    } | Out-Null

    Invoke-Step -Name "PowerShell version check" -Action {
        $v = $PSVersionTable.PSVersion
        Write-Log "PowerShell version: $v" "INFO"
        if ($v.Major -lt 5) {
            throw "PowerShell 5.1+ is recommended for these hardening commands."
        }
        Write-Log "PowerShell version is acceptable." "PASS"
    } | Out-Null

    Invoke-Step -Name "Disk space check (C: >= 5 GB free)" -Action {
        if (-not (Test-DiskSpace -MinimumFreeGB 5)) {
            throw "Insufficient free space on C:."
        }
        Write-Log "Disk space check passed." "PASS"
    } | Out-Null

    Invoke-Step -Name "Internet connectivity check (for updates/definitions)" -Action {
        if (Test-InternetConnection) {
            Write-Log "Internet connectivity appears available (TCP 443 to microsoft.com)." "PASS"
        } else {
            Write-Log "No internet connectivity detected. Some steps (updates/definitions) may fail." "WARN"
        }
    } | Out-Null

    Invoke-Step -Name "Execution context summary" -Action {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
        if ($os) {
            Write-Log ("OS: {0} {1} (Build {2})" -f $os.Caption, $os.Version, $os.BuildNumber) "INFO"
        }
        if ($cs) {
            Write-Log ("Computer: {0} | Domain/Workgroup: {1}" -f $cs.Name, $cs.Domain) "INFO"
        }
        Write-Log "User: $env:USERNAME" "INFO"
    } | Out-Null

    # End-of-section transition (Enter=continue, s=skip next, q=quit)
    Write-Host ""
    Write-Host "Pre-flight checks complete. Review output above before continuing." -ForegroundColor Yellow
    $Script:NextSectionTitle = 'Install Image / VM Configuration'
    $transition = Invoke-SectionPause -NextSectionNumber 1 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) {
        throw "Execution stopped by user at section boundary."
    }

    Add-SectionResult -Number 0 -Title "Pre-Flight Checks & Initialization" -Status "PASS" -Notes "Environment validated"
    return $true
}

# -----------------------------------------------------------------------------
# SECTION 1: VM / IMAGE / BASELINE CONFIGURATION (INTERACTIVE)
# -----------------------------------------------------------------------------
function Invoke-VMConfiguration {
    [CmdletBinding()]
    param()

    Write-SectionHeader 1 "Install Image / VM Configuration (Interactive Checklist)"

    Write-Host "This section is a guided checklist. Some VM settings cannot be changed from inside the guest OS." -ForegroundColor Yellow
    Write-Log "Section 1 is primarily checklist-driven; operator confirmation required." "NOTE"

    $items = @(
        "Confirm you are on the correct VM/image snapshot for the round",
        "Confirm VM network mode matches competition instructions (NAT/Bridged/Host-only as required)",
        "Confirm shared folders/clipboard are disabled unless explicitly required",
        "Confirm host-only integrations/tools are not exposing the VM unnecessarily",
        "Take/verify a clean snapshot or checkpoint before hardening (if allowed)"
    )

    $i = 1
    foreach ($item in $items) {
        $done = Get-Confirmation -Prompt "[Checklist $i/$($items.Count)] $item - completed/verified?" -DefaultYes
        if ($done) {
            Write-Log "Checklist item verified: $item" "PASS"
        } else {
            Write-Log "Checklist item NOT verified: $item" "WARN"
            if ($Script:FailSafeMode) {
                $cont = Get-Confirmation -Prompt "Fail-safe is ON. Continue despite unverified item?" 
                if (-not $cont) { throw "Stopped at Section 1 checklist: $item" }
            }
        }
        $i++
    }

    Write-Host ""
    Write-Host "Optional: set up a local admin account now (plain-text prompt by request; NOT stored/logged)." -ForegroundColor Yellow
    Write-Host "If the account does not exist, it will be created and added to Administrators." -ForegroundColor Yellow
    if (Get-Confirmation -Prompt "Do you want to set/reset/create a local admin account now?") {
        $targetUser = $null
        while ($true) {
            $targetUser = Read-Host "Enter local admin username (choose a non-default name; do NOT use 'Administrator')"
            if ($null -eq $targetUser) { $targetUser = '' }
            $targetUser = $targetUser.Trim()

            if ([string]::IsNullOrWhiteSpace($targetUser)) {
                Write-Log "No username provided; skipping admin account setup." "SKIP"
                $targetUser = $null
                break
            }

            if ($targetUser.Equals('Administrator', [System.StringComparison]::OrdinalIgnoreCase)) {
                Write-Host "Hey, you should pick a different name as that is the default name." -ForegroundColor Yellow
                Write-Log "Operator attempted to use reserved default admin name 'Administrator'; prompting again." "WARN"
                continue
            }

            break
        }

        if (-not [string]::IsNullOrWhiteSpace($targetUser)) {
            $pw1 = Get-PlainTextInput -Prompt "Enter new password (visible/plain text)"
            $pw2 = Get-PlainTextInput -Prompt "Re-enter new password (visible/plain text)"
            if ($pw1 -ne $pw2) {
                throw "Passwords did not match. No changes made."
            }
            if ([string]::IsNullOrWhiteSpace($pw1)) {
                throw "Empty password is not allowed."
            }
            Invoke-Step -Name "Set/create local admin account '$targetUser'" -Critical -Action {
                # Convert to SecureString in-memory only for cmdlets; do not store/log plaintext.
                $secure = ConvertTo-SecureString -String $pw1 -AsPlainText -Force
                $existing = Get-LocalUser -Name $targetUser -ErrorAction SilentlyContinue
                if ($null -eq $existing) {
                    New-LocalUser -Name $targetUser -Password $secure -PasswordNeverExpires:$false -AccountNeverExpires:$true -UserMayNotChangePassword:$false -ErrorAction Stop | Out-Null
                    Write-Log "Local user '$targetUser' created (password not logged)." "PASS"
                    try {
                        Enable-LocalUser -Name $targetUser -ErrorAction Stop
                    } catch {
                        Write-Log "Could not explicitly enable '$targetUser' after creation (may already be enabled): $($_.Exception.Message)" "WARN"
                    }
                } else {
                    Set-LocalUser -Name $existing.Name -Password $secure -ErrorAction Stop
                    Write-Log "Password updated for existing local user '$targetUser' (value not logged)." "PASS"
                    if (-not $existing.Enabled) {
                        if (Get-Confirmation -Prompt "User '$targetUser' exists but is disabled. Enable it?" -DefaultYes) {
                            Enable-LocalUser -Name $targetUser -ErrorAction Stop
                            Write-Log "User '$targetUser' enabled." "PASS"
                        }
                    }
                }

                # Ensure account is in Administrators group (create-if-missing request implies admin account)
                $adminGroup = $null
                try {
                    $adminGroup = (Get-LocalGroup | Where-Object { $_.SID.Value -eq 'S-1-5-32-544' } | Select-Object -First 1).Name
                } catch {}
                if ([string]::IsNullOrWhiteSpace($adminGroup)) { $adminGroup = 'Administrators' }

                try {
                    $isMember = $false
                    $members = Get-LocalGroupMember -Group $adminGroup -ErrorAction Stop
                    foreach ($m in $members) {
                        if ($m.Name -ieq $targetUser -or $m.Name -like "*\\$targetUser") { $isMember = $true; break }
                    }
                    if (-not $isMember) {
                        Add-LocalGroupMember -Group $adminGroup -Member $targetUser -ErrorAction Stop
                        Write-Log "Added '$targetUser' to '$adminGroup' group." "PASS"
                    } else {
                        Write-Log "User '$targetUser' is already a member of '$adminGroup'." "INFO"
                    }
                } catch {
                    Write-Log "Could not verify/add '$targetUser' to '$adminGroup': $($_.Exception.Message)" "WARN"
                }

                # Best-effort cleanup of plaintext variables
                $pw1 = $null; $pw2 = $null; $secure = $null
                [GC]::Collect()
            } | Out-Null
        }
    } else {
        Write-Log "Optional admin account setup skipped by operator." "SKIP"
    }

    $Script:NextSectionTitle = 'Windows Update Configuration & Hardening'
    $transition = Invoke-SectionPause -NextSectionNumber 2 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 1 -Title "Install Image / VM Configuration" -Status "PASS" -Notes "Checklist completed"
    return $true
}
# -----------------------------------------------------------------------------
# SECTION 2: WINDOWS UPDATE CONFIGURATION & HARDENING
# -----------------------------------------------------------------------------
function Invoke-WindowsUpdateHardening {
    [CmdletBinding()]
    param()

    Write-SectionHeader 2 "Windows Update Configuration & Hardening"

    Invoke-Step -Name "Ensure Windows Update service (wuauserv) is enabled and running" -Critical -Action {
        $svc = Get-Service -Name wuauserv -ErrorAction Stop
        if ($svc.StartType -eq 'Disabled') {
            Set-Service -Name wuauserv -StartupType Manual -ErrorAction Stop
            Write-Log "wuauserv startup type changed from Disabled to Manual." "NOTE"
        }
        if ($svc.Status -ne 'Running') {
            Start-Service -Name wuauserv -ErrorAction Stop
        }
        $svc = Get-Service -Name wuauserv -ErrorAction Stop
        Write-Log "wuauserv status: $($svc.Status), startup: $($svc.StartType)" "PASS"
    } | Out-Null

    Invoke-Step -Name "Configure automatic update policy (registry)" -Action {
        $regPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
        if (-not (Test-Path $regPath)) { New-Item -Path $regPath -Force | Out-Null }

        # Common CyberPatriot-safe settings:
        # NoAutoUpdate=0 (enable), AUOptions=4 (auto download & schedule install), ScheduledInstallEveryWeek=1
        New-ItemProperty -Path $regPath -Name 'NoAutoUpdate' -PropertyType DWord -Value 0 -Force | Out-Null
        New-ItemProperty -Path $regPath -Name 'AUOptions' -PropertyType DWord -Value 4 -Force | Out-Null
        New-ItemProperty -Path $regPath -Name 'ScheduledInstallEveryWeek' -PropertyType DWord -Value 1 -Force | Out-Null
        New-ItemProperty -Path $regPath -Name 'ScheduledInstallDay' -PropertyType DWord -Value 0 -Force | Out-Null # 0 = every day
        New-ItemProperty -Path $regPath -Name 'ScheduledInstallTime' -PropertyType DWord -Value 3 -Force | Out-Null # 03:00
        New-ItemProperty -Path $regPath -Name 'AutoInstallMinorUpdates' -PropertyType DWord -Value 1 -Force | Out-Null
        New-ItemProperty -Path $regPath -Name 'IncludeRecommendedUpdates' -PropertyType DWord -Value 1 -Force | Out-Null

        Write-Log "Configured Windows Update AU policy (auto download/schedule install, daily 03:00)." "PASS"
    } | Out-Null

    Invoke-Step -Name "Enable Microsoft Update service registration (best effort)" -Action {
        if (Test-CommandExists 'Add-WUServiceManager') {
            # PSWindowsUpdate module style (if present)
            try {
                Add-WUServiceManager -MicrosoftUpdate -Confirm:$false -ErrorAction Stop | Out-Null
                Write-Log "Microsoft Update service registered via PSWindowsUpdate." "PASS"
                return
            } catch {
                Write-Log "PSWindowsUpdate Microsoft Update registration failed: $($_.Exception.Message)" "WARN"
            }
        }

        # Fallback: use UsoClient/com object hints (best effort, non-fatal)
        try {
            $svcMgr = New-Object -ComObject Microsoft.Update.ServiceManager -ErrorAction Stop
            $svcMgr.ClientApplicationID = "SuCSHardening"
            $svcMgr.AddService2("7971f918-a847-4430-9279-4a52d1efe18d", 7, "") | Out-Null
            Write-Log "Microsoft Update service registered via COM." "PASS"
        } catch {
            Write-Log "Could not register Microsoft Update via COM (non-fatal): $($_.Exception.Message)" "WARN"
        }
    } | Out-Null

    Invoke-Step -Name "Disable delivery optimization P2P (download from Microsoft only)" -Action {
        $regPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
        if (-not (Test-Path $regPath)) { New-Item -Path $regPath -Force | Out-Null }
        # DODownloadMode: 0 = HTTP only (no peering)
        New-ItemProperty -Path $regPath -Name 'DODownloadMode' -PropertyType DWord -Value 0 -Force | Out-Null
        Write-Log "Delivery Optimization set to HTTP only (DODownloadMode=0)." "PASS"
    } | Out-Null

    Invoke-Step -Name "Trigger update scan (best effort)" -Action {
        $triggered = $false
        if (Test-CommandExists 'UsoClient.exe') {
            try {
                Start-Process -FilePath 'UsoClient.exe' -ArgumentList 'StartScan' -NoNewWindow -ErrorAction Stop
                $triggered = $true
                Write-Log "Triggered Windows Update scan via UsoClient." "PASS"
            } catch {
                Write-Log "UsoClient scan trigger failed: $($_.Exception.Message)" "WARN"
            }
        }
        if (-not $triggered -and (Test-CommandExists 'wuauclt.exe')) {
            try {
                Start-Process -FilePath 'wuauclt.exe' -ArgumentList '/detectnow' -NoNewWindow -ErrorAction Stop
                Write-Log "Triggered Windows Update detection via wuauclt (legacy)." "PASS"
            } catch {
                Write-Log "wuauclt trigger failed: $($_.Exception.Message)" "WARN"
            }
        }
        if (-not $triggered) {
            Write-Log "Could not actively trigger scan; settings were applied. Check Windows Update UI manually." "WARN"
        }
    } | Out-Null

    Write-Host ""
    Write-Host "Windows Update settings applied. Verify in Settings > Update & Security if desired." -ForegroundColor Yellow
    $Script:NextSectionTitle = 'Windows Defender & Firewall Hardening'
    $transition = Invoke-SectionPause -NextSectionNumber 3 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }

    Add-SectionResult -Number 2 -Title "Windows Update Configuration & Hardening" -Status "PASS" -Notes "AU policy configured; scan triggered (best effort)"
    return $true
}
# -----------------------------------------------------------------------------
# Additional Helpers
# -----------------------------------------------------------------------------
function Set-RegistryDword {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][int]$Value
    )
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -Path $Path -Force | Out-Null
    }
    New-ItemProperty -Path $Path -Name $Name -PropertyType DWord -Value $Value -Force | Out-Null
    Write-Log "Registry set: $Path\$Name = $Value" "INFO"
}

function Get-RegistryValueOrNull {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name
    )
    try {
        $item = Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop
        return $item.$Name
    } catch {
        return $null
    }
}

function Ensure-ServiceStartup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$StartupType, # Automatic, Manual, Disabled
        [switch]$StartNow,
        [switch]$StopNow
    )
    $svc = Get-Service -Name $Name -ErrorAction Stop
    if ($svc.StartType -ne $StartupType) {
        Set-Service -Name $Name -StartupType $StartupType -ErrorAction Stop
        Write-Log "Service '$Name' startup set to $StartupType." "INFO"
    } else {
        Write-Log "Service '$Name' startup already $StartupType." "INFO"
    }
    if ($StartNow -and $svc.Status -ne 'Running') {
        Start-Service -Name $Name -ErrorAction Stop
        Write-Log "Service '$Name' started." "INFO"
    }
    if ($StopNow -and $svc.Status -ne 'Stopped') {
        Stop-Service -Name $Name -Force -ErrorAction Stop
        Write-Log "Service '$Name' stopped." "INFO"
    }
}

# -----------------------------------------------------------------------------
# SECTION 3: WINDOWS DEFENDER & FIREWALL HARDENING
# -----------------------------------------------------------------------------
function Invoke-DefenderFirewallHardening {
    [CmdletBinding()]
    param()

    Write-SectionHeader 3 "Windows Defender & Firewall Hardening"

    $defenderAvailable = Test-CommandExists 'Get-MpComputerStatus'

    if (-not $defenderAvailable) {
        Write-Log "Defender PowerShell cmdlets not available. A third-party AV may be installed or OS edition differs." "WARN"
        if (-not (Get-Confirmation -Prompt "Continue Section 3 without Defender cmdlets?" -DefaultYes)) {
            throw "Stopped by user: Defender cmdlets unavailable."
        }
    } else {
        Invoke-Step -Name "Review Windows Defender status" -Action {
            $status = Get-MpComputerStatus
            $props = @{}
            foreach ($name in @('AMServiceEnabled','AntispywareEnabled','AntivirusEnabled','RealTimeProtectionEnabled','NISEnabled','BehaviorMonitorEnabled','IoavProtectionEnabled','IsTamperProtected')) {
                if ($null -ne $status.PSObject.Properties[$name]) {
                    $props[$name] = $status.PSObject.Properties[$name].Value
                } else {
                    $props[$name] = 'Unavailable'
                }
            }
            Write-Log ("AM Service Enabled: {0}" -f $props['AMServiceEnabled']) "INFO"
            Write-Log ("Antispyware Enabled: {0}" -f $props['AntispywareEnabled']) "INFO"
            Write-Log ("Antivirus Enabled: {0}" -f $props['AntivirusEnabled']) "INFO"
            Write-Log ("RealTimeProtectionEnabled: {0}" -f $props['RealTimeProtectionEnabled']) "INFO"
            Write-Log ("NISEnabled: {0}" -f $props['NISEnabled']) "INFO"
            Write-Log ("BehaviorMonitorEnabled: {0}" -f $props['BehaviorMonitorEnabled']) "INFO"
            Write-Log ("IoavProtectionEnabled: {0}" -f $props['IoavProtectionEnabled']) "INFO"
            Write-Log ("IsTamperProtected: {0}" -f $props['IsTamperProtected']) "INFO"
            if ($props['RealTimeProtectionEnabled'] -eq $false) {
                Write-Log "Real-time protection is OFF. Attempting to enable (may fail if tamper protection/third-party AV controls it)." "WARN"
            } elseif ($props['RealTimeProtectionEnabled'] -eq 'Unavailable') {
                Write-Log "RealTimeProtectionEnabled property unavailable on this build/edition." "WARN"
            }
        } | Out-Null

        Invoke-Step -Name "Enable core Defender protections" -Action {
            # Best-effort; some settings may be blocked by tamper protection/policy.
            Set-MpPreference -DisableRealtimeMonitoring $false -ErrorAction Stop
            Set-MpPreference -DisableBehaviorMonitoring $false -ErrorAction Stop
            Set-MpPreference -DisableIOAVProtection $false -ErrorAction Stop
            Set-MpPreference -DisableScriptScanning $false -ErrorAction Stop
            Set-MpPreference -DisableArchiveScanning $false -ErrorAction Stop
            Set-MpPreference -PUAProtection Enabled -ErrorAction SilentlyContinue
            # Cloud-delivered protection / MAPS
            Set-MpPreference -MAPSReporting Advanced -ErrorAction SilentlyContinue
            Set-MpPreference -SubmitSamplesConsent SendSafeSamples -ErrorAction SilentlyContinue
            # Network protection (block mode) - can be disruptive; confirm
            if (Get-Confirmation -Prompt "Enable Defender Network Protection (block mode)? May affect some apps" -DefaultYes) {
                try {
                    Set-MpPreference -EnableNetworkProtection Enabled -ErrorAction Stop
                    Write-Log "Network Protection enabled." "PASS"
                } catch {
                    Write-Log "Could not enable Network Protection: $($_.Exception.Message)" "WARN"
                }
            } else {
                Write-Log "Network Protection change skipped by operator." "SKIP"
            }
            Write-Log "Core Defender protections configured (best effort)." "PASS"
        } | Out-Null

        Invoke-Step -Name "Update Defender signatures (best effort)" -Action {
            try {
                Update-MpSignature -ErrorAction Stop
                Write-Log "Defender signatures update invoked." "PASS"
            } catch {
                Write-Log "Signature update failed (may be offline or managed): $($_.Exception.Message)" "WARN"
            }
        } | Out-Null

        Invoke-Step -Name "Check Defender exclusions (review only)" -Action {
            $pref = Get-MpPreference
            $exPaths = @($pref.ExclusionPath)
            $exExt = @($pref.ExclusionExtension)
            $exProc = @($pref.ExclusionProcess)
            if ($exPaths.Count -eq 0 -and $exExt.Count -eq 0 -and $exProc.Count -eq 0) {
                Write-Log "No Defender exclusions found." "PASS"
            } else {
                Write-Log "Defender exclusions present - REVIEW MANUALLY:" "WARN"
                foreach ($p in $exPaths) { if ($p) { Write-Log "  ExclusionPath: $p" "WARN" } }
                foreach ($e in $exExt)  { if ($e) { Write-Log "  ExclusionExtension: $e" "WARN" } }
                foreach ($pr in $exProc){ if ($pr){ Write-Log "  ExclusionProcess: $pr" "WARN" } }
                if (Get-Confirmation -Prompt "Remove ALL Defender exclusions? (only if you are sure they are unauthorized)") {
                    foreach ($p in $exPaths) { if ($p) { Remove-MpPreference -ExclusionPath $p -ErrorAction SilentlyContinue } }
                    foreach ($e in $exExt)  { if ($e) { Remove-MpPreference -ExclusionExtension $e -ErrorAction SilentlyContinue } }
                    foreach ($pr in $exProc){ if ($pr){ Remove-MpPreference -ExclusionProcess $pr -ErrorAction SilentlyContinue } }
                    Write-Log "All Defender exclusions removed by operator request." "PASS"
                } else {
                    Write-Log "Defender exclusions left in place (operator chose not to remove)." "NOTE"
                }
            }
        } | Out-Null
    }

    Invoke-Step -Name "Enable Windows Firewall for all profiles" -Action {
        if (Test-CommandExists 'Set-NetFirewallProfile') {
            Set-NetFirewallProfile -Profile Domain,Public,Private -Enabled True -ErrorAction Stop
            $profiles = Get-NetFirewallProfile -Profile Domain,Public,Private
            foreach ($p in $profiles) {
                Write-Log ("Firewall profile {0}: Enabled={1}, Inbound={2}, Outbound={3}" -f $p.Name, $p.Enabled, $p.DefaultInboundAction, $p.DefaultOutboundAction) "INFO"
            }
            # Set safe defaults (do not break outbound)
            if (Get-Confirmation -Prompt "Set firewall default inbound to Block for all profiles? (recommended)" -DefaultYes) {
                Set-NetFirewallProfile -Profile Domain,Public,Private -DefaultInboundAction Block -DefaultOutboundAction Allow -ErrorAction Stop
                Write-Log "Firewall defaults set: Inbound=Block, Outbound=Allow (all profiles)." "PASS"
            } else {
                Write-Log "Firewall default action change skipped." "SKIP"
            }
        } else {
            # Fallback to netsh
            & netsh advfirewall set allprofiles state on | Out-Null
            Write-Log "Firewall enabled via netsh fallback." "PASS"
        }
    } | Out-Null

    Invoke-Step -Name "Review firewall rules for risky inbound allows (report only)" -Action {
        if (Test-CommandExists 'Get-NetFirewallRule') {
            $risky = Get-NetFirewallRule -Direction Inbound -Enabled True -Action Allow -ErrorAction SilentlyContinue |
                Where-Object { $_.Profile -match 'Public|Any' } |
                Select-Object -First 30 DisplayName, Profile, Enabled, Action
            $count = @($risky).Count
            Write-Log "Found $count enabled inbound-allow rules (showing up to 30) for review." "NOTE"
            foreach ($r in $risky) {
                Write-Log ("  Inbound Allow: {0} [Profile={1}]" -f $r.DisplayName, $r.Profile) "NOTE"
            }
            Write-Log "Review these in WF.msc / Windows Security; remove unauthorized rules manually or in Section 10+ as needed." "NOTE"
        } else {
            Write-Log "Get-NetFirewallRule not available; skipping rule review." "WARN"
        }
    } | Out-Null

    $Script:NextSectionTitle = 'Local Users, Groups, and Password Policy'
    $transition = Invoke-SectionPause -NextSectionNumber 4 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 3 -Title "Windows Defender & Firewall Hardening" -Status "PASS" -Notes "Defender/firewall configured (best effort); exclusions/rules reviewed"
    return $true
}
# -----------------------------------------------------------------------------
# SECTION 4: LOCAL USERS, GROUPS, AND PASSWORD POLICY
# -----------------------------------------------------------------------------
function Invoke-AccountPolicyHardening {
    [CmdletBinding()]
    param()

    Write-SectionHeader 4 "Local Users, Groups, and Password Policy"

    Invoke-Step -Name "Enumerate local users" -Action {
        $users = Get-LocalUser | Select-Object Name, Enabled, LastLogon, PasswordRequired, PasswordExpires
        foreach ($u in $users) {
            Write-Log ("User: {0} | Enabled={1} | PwReq={2} | PwExpires={3} | LastLogon={4}" -f $u.Name, $u.Enabled, $u.PasswordRequired, $u.PasswordExpires, $u.LastLogon) "INFO"
        }
    } | Out-Null

    Invoke-Step -Name "Enumerate Administrators group membership" -Action {
        try {
            $admins = Get-LocalGroupMember -Group 'Administrators' -ErrorAction Stop
            foreach ($m in $admins) {
                Write-Log ("Administrators member: {0} ({1})" -f $m.Name, $m.ObjectClass) "INFO"
            }
            Write-Log "Review admin members manually against authorized admin list from README." "NOTE"
        } catch {
            Write-Log "Could not enumerate Administrators group: $($_.Exception.Message)" "WARN"
        }
    } | Out-Null

    Invoke-Step -Name "Disable Guest account (recommended)" -Action {
        $guest = Get-LocalUser -Name 'Guest' -ErrorAction SilentlyContinue
        if ($null -eq $guest) {
            Write-Log "Guest account not found (may be renamed). Skipping." "NOTE"
            return
        }
        if ($guest.Enabled) {
            if (Get-Confirmation -Prompt "Disable built-in Guest account?" -DefaultYes) {
                Disable-LocalUser -Name 'Guest' -ErrorAction Stop
                Write-Log "Guest account disabled." "PASS"
            } else {
                Write-Log "Guest account left enabled by operator choice." "WARN"
            }
        } else {
            Write-Log "Guest account already disabled." "PASS"
        }
    } | Out-Null

    Invoke-Step -Name "Disable default built-in Administrator account" -Action {
        $admin = Get-LocalUser -Name 'Administrator' -ErrorAction SilentlyContinue
        if ($null -eq $admin) {
            Write-Log "Built-in Administrator account not found (possibly renamed)." "NOTE"
            return
        }

        if (-not $admin.Enabled) {
            Write-Log "Built-in Administrator account already disabled." "PASS"
            return
        }

        # Safety check: warn if no other enabled local Administrators member is obvious
        $otherEnabledAdmin = $false
        try {
            $adminGroupName = (Get-LocalGroup | Where-Object { $_.SID.Value -eq 'S-1-5-32-544' } | Select-Object -First 1).Name
            if ([string]::IsNullOrWhiteSpace($adminGroupName)) { $adminGroupName = 'Administrators' }
            $members = Get-LocalGroupMember -Group $adminGroupName -ErrorAction Stop
            foreach ($m in $members) {
                $name = $m.Name
                $leaf = if ($name -like '*\*') { ($name -split '\\')[-1] } else { $name }
                if ($leaf.Equals('Administrator', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                $local = Get-LocalUser -Name $leaf -ErrorAction SilentlyContinue
                if ($null -ne $local -and $local.Enabled) {
                    $otherEnabledAdmin = $true
                    break
                }
            }
        } catch {
            Write-Log "Could not fully verify alternate admin accounts before disabling Administrator: $($_.Exception.Message)" "WARN"
        }

        if (-not $otherEnabledAdmin) {
            Write-Host "CAUTION: No other enabled local admin account was confirmed. Disabling Administrator could lock you out." -ForegroundColor Yellow
            if (-not (Get-Confirmation -Prompt "Disable default built-in Administrator account anyway?")) {
                Write-Log "Built-in Administrator left enabled because no alternate admin was confirmed and operator declined." "WARN"
                return
            }
        } else {
            Write-Host "CAUTION: Confirm another admin account works before disabling the default Administrator." -ForegroundColor Yellow
            if (-not (Get-Confirmation -Prompt "Disable default built-in Administrator account now?" -DefaultYes)) {
                Write-Log "Built-in Administrator left enabled by operator choice." "WARN"
                return
            }
        }

        Disable-LocalUser -Name 'Administrator' -ErrorAction Stop
        Write-Log "Default built-in Administrator account disabled." "PASS"
    } | Out-Null

    Invoke-Step -Name "Set password/lockout policy (local)" -Action {
        # net accounts affects local SAM policy. In domain environments, domain GPO may override.
        Write-Log "Applying local password/lockout policy via 'net accounts' (domain GPO may override)." "NOTE"
        & net accounts /minpwlen:12 | Out-Null
        & net accounts /maxpwage:90 | Out-Null
        & net accounts /minpwage:1 | Out-Null
        & net accounts /uniquepw:5 | Out-Null
        & net accounts /lockoutthreshold:5 | Out-Null
        & net accounts /lockoutduration:30 | Out-Null
        & net accounts /lockoutwindow:30 | Out-Null
        Write-Log "Password policy set: minlen=12 maxage=90 minage=1 history=5 lockout=5/30/30." "PASS"
        Write-Log "NOTE: Complexity/other fine-grained policies may require secpol.msc or secedit; verify manually." "NOTE"
    } | Out-Null

    Invoke-Step -Name "Review users for blank passwords / password not required (report)" -Action {
        $users = Get-LocalUser
        foreach ($u in $users) {
            if (-not $u.PasswordRequired -and $u.Enabled) {
                Write-Log "User '$($u.Name)' has PasswordRequired=False and is enabled. Fix this." "WARN"
                if (Get-Confirmation -Prompt "Require password for '$($u.Name)' ?" -DefaultYes) {
                    # Set-LocalUser can't toggle PasswordRequired directly in all cases; use ADSI
                    try {
                        $adsi = [ADSI]"WinNT://./$($u.Name),user"
                        $adsi.PasswordRequired = $true
                        $adsi.SetInfo()
                        Write-Log "PasswordRequired set to true for '$($u.Name)'." "PASS"
                    } catch {
                        Write-Log "Could not enforce PasswordRequired for '$($u.Name)': $($_.Exception.Message)" "WARN"
                    }
                }
            }
        }
    } | Out-Null

    Invoke-Step -Name "Optional: prompt to change a local user password (unmasked input)" -Action {
        if (Get-Confirmation -Prompt "Do you need to change another local user's password now?") {
            $targetUser = Read-Host "Enter local username"
            $pw1 = Get-PlainTextInput -Prompt "Enter new password (visible/plain text)"
            $pw2 = Get-PlainTextInput -Prompt "Re-enter new password (visible/plain text)"
            if ($pw1 -ne $pw2) { throw "Passwords did not match." }
            if ([string]::IsNullOrWhiteSpace($pw1)) { throw "Empty password not allowed." }
            $secure = ConvertTo-SecureString -String $pw1 -AsPlainText -Force
            Set-LocalUser -Name $targetUser -Password $secure -ErrorAction Stop
            Write-Log "Password changed for '$targetUser' (not logged)." "PASS"
            $pw1 = $null; $pw2 = $null; $secure = $null; [GC]::Collect()
        } else {
            Write-Log "No additional password changes requested." "SKIP"
        }
    } | Out-Null

    $Script:NextSectionTitle = 'Services Hardening'
    $transition = Invoke-SectionPause -NextSectionNumber 5 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 4 -Title "Local Users, Groups, and Password Policy" -Status "PASS" -Notes "Local account/policy baseline applied; manual admin review required"
    return $true
}
# -----------------------------------------------------------------------------
# SECTION 5: SERVICES HARDENING (INTERACTIVE / CAUTIOUS)
# -----------------------------------------------------------------------------
function Invoke-ServicesHardening {
    [CmdletBinding()]
    param()

    Write-SectionHeader 5 "Services Hardening (Interactive / Cautious)"

    Write-Log "Service hardening can break required functionality. Confirm each change against the README/scenario." "WARN"

    # ServiceName => [RecommendedStartup, Rationale, RiskNote]
    $candidates = @(
        @{ Name='RemoteRegistry'; Startup='Disabled'; Rationale='Prevents remote registry access'; Risk='May break remote admin tools' },
        @{ Name='Telnet';         Startup='Disabled'; Rationale='Insecure plaintext remote access'; Risk='Rarely needed' },
        @{ Name='FTPSVC';         Startup='Disabled'; Rationale='FTP server often unauthorized/insecure'; Risk='Breaks FTP server if required' },
        @{ Name='SNMP';           Startup='Disabled'; Rationale='SNMP can leak info / weak configs'; Risk='Breaks monitoring if required' },
        @{ Name='SSDPSRV';        Startup='Disabled'; Rationale='SSDP/UPnP discovery can be abused'; Risk='May affect device discovery' },
        @{ Name='upnphost';       Startup='Disabled'; Rationale='UPnP host not needed on hardened hosts'; Risk='May affect UPnP scenarios' },
        @{ Name='RemoteAccess';   Startup='Disabled'; Rationale='Routing/Remote Access service often unnecessary'; Risk='Breaks RRAS/VPN server roles' },
        @{ Name='Spooler';        Startup='Disabled'; Rationale='Print Spooler has had serious vulns'; Risk='Breaks printing' },
        @{ Name='Fax';            Startup='Disabled'; Rationale='Fax service rarely needed'; Risk='Breaks fax' },
        @{ Name='XblAuthManager'; Startup='Disabled'; Rationale='Xbox auth service unnecessary on secured workstation'; Risk='Breaks Xbox services' },
        @{ Name='XblGameSave';    Startup='Disabled'; Rationale='Xbox game save unnecessary'; Risk='Breaks Xbox services' },
        @{ Name='XboxNetApiSvc';  Startup='Disabled'; Rationale='Xbox networking unnecessary'; Risk='Breaks Xbox services' }
    )

    foreach ($c in $candidates) {
        $svc = Get-Service -Name $c.Name -ErrorAction SilentlyContinue
        if (-not $svc) {
            Write-Log "Service '$($c.Name)' not present. Skipping." "INFO"
            continue
        }
        $msg = "Set service '$($c.Name)' ($($svc.DisplayName)) to $($c.Startup) ? Rationale: $($c.Rationale). Risk: $($c.Risk)"
        if (Get-Confirmation -Prompt $msg) {
            Invoke-Step -Name "Harden service $($c.Name)" -Action {
                if ($c.Startup -eq 'Disabled' -and $svc.Status -ne 'Stopped') {
                    Stop-Service -Name $c.Name -Force -ErrorAction SilentlyContinue
                }
                Set-Service -Name $c.Name -StartupType $c.Startup -ErrorAction Stop
                if ($c.Startup -eq 'Disabled') {
                    try { Stop-Service -Name $c.Name -Force -ErrorAction SilentlyContinue } catch {}
                }
                $after = Get-Service -Name $c.Name
                Write-Log "Service '$($c.Name)' now StartupType=$($after.StartType) Status=$($after.Status)" "PASS"
            } | Out-Null
        } else {
            Write-Log "Skipped service change for '$($c.Name)'." "SKIP"
        }
    }

    # RDP-specific prompt (common CyberPatriot case)
    $term = Get-Service -Name 'TermService' -ErrorAction SilentlyContinue
    if ($term) {
        Write-Host ""
        Write-Host "Remote Desktop (TermService) is present. Only disable if README says RDP is not required." -ForegroundColor Yellow
        if (Get-Confirmation -Prompt "Disable Remote Desktop service (TermService)?") {
            Invoke-Step -Name "Disable Remote Desktop service (TermService)" -Action {
                try { Stop-Service -Name TermService -Force -ErrorAction SilentlyContinue } catch {}
                Set-Service -Name TermService -StartupType Disabled -ErrorAction Stop
                Write-Log "TermService disabled." "PASS"
            } | Out-Null
        } else {
            Write-Log "RDP service left unchanged." "NOTE"
        }
    }

    $Script:NextSectionTitle = 'Network & Protocol Hardening'
    $transition = Invoke-SectionPause -NextSectionNumber 6 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 5 -Title "Services Hardening" -Status "PASS" -Notes "Service changes applied per operator confirmations"
    return $true
}
# -----------------------------------------------------------------------------
# SECTION 6: NETWORK & PROTOCOL HARDENING
# -----------------------------------------------------------------------------
function Invoke-NetworkProtocolHardening {
    [CmdletBinding()]
    param()

    Write-SectionHeader 6 "Network & Protocol Hardening"

    Invoke-Step -Name "Disable SMBv1 (server/client features where applicable)" -Action {
        $changed = $false
        if (Test-CommandExists 'Get-WindowsOptionalFeature') {
            foreach ($feature in @('SMB1Protocol','SMB1Protocol-Client','SMB1Protocol-Server')) {
                $f = Get-WindowsOptionalFeature -Online -FeatureName $feature -ErrorAction SilentlyContinue
                if ($null -ne $f -and $f.State -eq 'Enabled') {
                    if (Get-Confirmation -Prompt "Disable Windows optional feature '$feature' ?" -DefaultYes) {
                        Disable-WindowsOptionalFeature -Online -FeatureName $feature -NoRestart -ErrorAction Stop | Out-Null
                        Write-Log "Disabled feature: $feature" "PASS"
                        $changed = $true
                    }
                } elseif ($null -ne $f) {
                    Write-Log "Feature '$feature' state: $($f.State)" "INFO"
                }
            }
        } else {
            Write-Log "WindowsOptionalFeature cmdlets unavailable; trying registry/feature fallback not implemented." "WARN"
        }
        # Also set SMB server config if cmdlet exists
        if (Test-CommandExists 'Set-SmbServerConfiguration') {
            try {
                Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force -ErrorAction Stop
                Write-Log "SMB1 server protocol disabled via Set-SmbServerConfiguration." "PASS"
                $changed = $true
            } catch {
                Write-Log "Could not set SMB server config: $($_.Exception.Message)" "WARN"
            }
        }
        if (-not $changed) { Write-Log "No SMBv1 changes made (already disabled or skipped)." "NOTE" }
    } | Out-Null

    Invoke-Step -Name "Disable LLMNR (DNS multicast name resolution)" -Action {
        $path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient'
        Set-RegistryDword -Path $path -Name 'EnableMulticast' -Value 0
        Write-Log "LLMNR disabled (EnableMulticast=0)." "PASS"
    } | Out-Null

    Invoke-Step -Name "Harden NetBIOS over TCP/IP (best effort)" -Action {
        # NetBIOS is per-adapter; can be disruptive. Do via registry global setting where possible and inform operator.
        $path = 'HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters'
        Set-RegistryDword -Path $path -Name 'NodeType' -Value 2 # P-node
        Write-Log "Set NetBT NodeType=2 (P-node). For full disable, review adapter WINS settings manually." "NOTE"
        if (Get-Confirmation -Prompt "Attempt to disable NetBIOS on active adapters via WMI? (may affect legacy name resolution)") {
            try {
                $adapters = Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter "IPEnabled=TRUE" -ErrorAction Stop
                foreach ($a in $adapters) {
                    $res = Invoke-CimMethod -InputObject $a -MethodName SetTcpipNetbios -Arguments @{ TcpipNetbiosOptions = 2 } -ErrorAction SilentlyContinue
                    if ($res -and $res.ReturnValue -eq 0) {
                        Write-Log "Disabled NetBIOS on adapter: $($a.Description)" "PASS"
                    } else {
                        Write-Log "Could not disable NetBIOS on adapter: $($a.Description) (may require reboot/unsupported)." "WARN"
                    }
                }
            } catch {
                Write-Log "NetBIOS adapter hardening failed: $($_.Exception.Message)" "WARN"
            }
        } else {
            Write-Log "Skipped per-adapter NetBIOS disable." "SKIP"
        }
    } | Out-Null

    Invoke-Step -Name "Remote Desktop hardening (if enabled/required)" -Action {
        $rdpKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
        $rdpEnabled = Get-RegistryValueOrNull -Path $rdpKey -Name 'fDenyTSConnections'
        if ($null -eq $rdpEnabled) {
            Write-Log "Could not read RDP fDenyTSConnections value." "WARN"
            return
        }
        if ($rdpEnabled -eq 0) {
            Write-Log "RDP is currently ENABLED (fDenyTSConnections=0)." "WARN"
            if (Get-Confirmation -Prompt "Keep RDP enabled? (Choose No to disable RDP)" -DefaultYes) {
                # Harden RDP if kept
                Set-RegistryDword -Path $rdpKey -Name 'fDenyTSConnections' -Value 0
                $nlaKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'
                Set-RegistryDword -Path $nlaKey -Name 'UserAuthentication' -Value 1
                Set-RegistryDword -Path $nlaKey -Name 'SecurityLayer' -Value 2
                Write-Log "RDP kept enabled but hardened: NLA required (UserAuthentication=1), SecurityLayer=2." "PASS"
                # Firewall rule check (informational)
                if (Test-CommandExists 'Get-NetFirewallRule') {
                    $rdpRules = Get-NetFirewallRule -DisplayGroup 'Remote Desktop' -ErrorAction SilentlyContinue | Where-Object { $_.Enabled -eq 'True' }
                    foreach ($r in $rdpRules) { Write-Log "RDP firewall rule enabled: $($r.DisplayName) ($($r.Profile))" "NOTE" }
                }
            } else {
                Set-RegistryDword -Path $rdpKey -Name 'fDenyTSConnections' -Value 1
                Write-Log "RDP disabled (fDenyTSConnections=1)." "PASS"
            }
        } else {
            Write-Log "RDP already disabled (fDenyTSConnections=$rdpEnabled)." "PASS"
        }
    } | Out-Null

    Invoke-Step -Name "Disable insecure remote assistance features (best effort)" -Action {
        $raKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance'
        Set-RegistryDword -Path $raKey -Name 'fAllowToGetHelp' -Value 0
        Set-RegistryDword -Path $raKey -Name 'fAllowFullControl' -Value 0
        Write-Log "Remote Assistance disabled (fAllowToGetHelp=0, fAllowFullControl=0)." "PASS"
    } | Out-Null

    $Script:NextSectionTitle = 'Audit Policy & Logging'
    $transition = Invoke-SectionPause -NextSectionNumber 7 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 6 -Title "Network & Protocol Hardening" -Status "PASS" -Notes "SMB/LLMNR/NetBIOS/RDP/Remote Assistance reviewed and hardened"
    return $true
}
# -----------------------------------------------------------------------------
# SECTION 7: AUDIT POLICY & LOGGING
# -----------------------------------------------------------------------------
function Invoke-AuditPolicyHardening {
    [CmdletBinding()]
    param()

    Write-SectionHeader 7 "Audit Policy & Logging"

    Invoke-Step -Name "Enable advanced audit policies (common CyberPatriot baseline)" -Action {
        if (-not (Test-CommandExists 'auditpol.exe')) {
            throw "auditpol.exe not found."
        }
        $commands = @(
            'auditpol /set /category:"Account Logon" /success:enable /failure:enable',
            'auditpol /set /category:"Account Management" /success:enable /failure:enable',
            'auditpol /set /category:"Logon/Logoff" /success:enable /failure:enable',
            'auditpol /set /category:"Policy Change" /success:enable /failure:enable',
            'auditpol /set /category:"Privilege Use" /failure:enable',
            'auditpol /set /category:"System" /success:enable /failure:enable',
            'auditpol /set /category:"Detailed Tracking" /success:enable /failure:enable',
            'auditpol /set /category:"Object Access" /failure:enable'
        )
        foreach ($cmd in $commands) {
            Write-Log "Running: $cmd" "INFO"
            cmd.exe /c $cmd | Out-Null
        }
        Write-Log "Advanced audit policy baseline applied." "PASS"
    } | Out-Null

    Invoke-Step -Name "Configure PowerShell logging (script block/module logging)" -Action {
        $psKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell'
        $sbKey = Join-Path $psKey 'ScriptBlockLogging'
        $modKey = Join-Path $psKey 'ModuleLogging'
        Set-RegistryDword -Path $sbKey -Name 'EnableScriptBlockLogging' -Value 1
        Set-RegistryDword -Path $modKey -Name 'EnableModuleLogging' -Value 1
        # ModuleNames * (best effort)
        $namesKey = Join-Path $modKey 'ModuleNames'
        if (-not (Test-Path $namesKey)) { New-Item -Path $namesKey -Force | Out-Null }
        New-ItemProperty -Path $namesKey -Name '*' -PropertyType String -Value '*' -Force | Out-Null
        Write-Log "PowerShell ScriptBlock/Module logging enabled." "PASS"
    } | Out-Null

    Invoke-Step -Name "Increase key event log sizes (Security/System/Application)" -Action {
        if (Test-CommandExists 'wevtutil.exe') {
            # 64 MB sizes (bytes)
            & wevtutil sl Security /ms:67108864 | Out-Null
            & wevtutil sl System /ms:67108864 | Out-Null
            & wevtutil sl Application /ms:67108864 | Out-Null
            Write-Log "Event log sizes set to 64MB for Security/System/Application." "PASS"
        } else {
            Write-Log "wevtutil.exe not available; skipped log size tuning." "WARN"
        }
    } | Out-Null

    Invoke-Step -Name "Ensure Windows Event Log service is running" -Action {
        Ensure-ServiceStartup -Name 'EventLog' -StartupType 'Automatic' -StartNow
        $svc = Get-Service -Name EventLog
        Write-Log "EventLog service status: $($svc.Status), startup: $($svc.StartType)" "PASS"
    } | Out-Null

    $Script:NextSectionTitle = 'Local Security / UAC / System Hardening'
    $transition = Invoke-SectionPause -NextSectionNumber 8 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 7 -Title "Audit Policy & Logging" -Status "PASS" -Notes "Audit policy and logging baselines applied"
    return $true
}
# -----------------------------------------------------------------------------
# SECTION 8: LOCAL SECURITY / UAC / SYSTEM HARDENING
# -----------------------------------------------------------------------------
function Invoke-LocalSecurityHardening {
    [CmdletBinding()]
    param()

    Write-SectionHeader 8 "Local Security / UAC / System Hardening"

    Invoke-Step -Name "Enable UAC and secure UAC prompts" -Action {
        $uacKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
        Set-RegistryDword -Path $uacKey -Name 'EnableLUA' -Value 1
        Set-RegistryDword -Path $uacKey -Name 'ConsentPromptBehaviorAdmin' -Value 2  # Prompt for consent on secure desktop
        Set-RegistryDword -Path $uacKey -Name 'PromptOnSecureDesktop' -Value 1
        # Optional: standard users prompted for creds
        Set-RegistryDword -Path $uacKey -Name 'ConsentPromptBehaviorUser' -Value 0
        Write-Log "UAC enabled with secure prompt settings (reboot may be required for full effect)." "PASS"
    } | Out-Null

    Invoke-Step -Name "Restrict blank password use and anonymous settings" -Action {
        $lsaKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'
        Set-RegistryDword -Path $lsaKey -Name 'LimitBlankPasswordUse' -Value 1
        Set-RegistryDword -Path $lsaKey -Name 'RestrictAnonymous' -Value 1
        Set-RegistryDword -Path $lsaKey -Name 'RestrictAnonymousSAM' -Value 1
        Set-RegistryDword -Path $lsaKey -Name 'EveryoneIncludesAnonymous' -Value 0
        Write-Log "LSA anonymous/blank-password restrictions applied." "PASS"
    } | Out-Null

    Invoke-Step -Name "Disable AutoAdminLogon / clear stored auto-logon secrets (best effort)" -Action {
        $winlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
        Set-RegistryDword -Path $winlogon -Name 'AutoAdminLogon' -Value 0
        # Remove DefaultPassword if present (do not log value)
        try {
            $props = Get-ItemProperty -Path $winlogon -ErrorAction Stop
            if ($null -ne $props.DefaultPassword) {
                Remove-ItemProperty -Path $winlogon -Name 'DefaultPassword' -ErrorAction Stop
                Write-Log "Removed DefaultPassword value from Winlogon (value not logged)." "PASS"
            } else {
                Write-Log "No DefaultPassword value found in Winlogon." "INFO"
            }
        } catch {
            Write-Log "Could not inspect/remove DefaultPassword: $($_.Exception.Message)" "WARN"
        }
        Write-Log "AutoAdminLogon disabled." "PASS"
    } | Out-Null

    Invoke-Step -Name "Enable Ctrl+Alt+Del requirement for logon" -Action {
        $sysKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
        Set-RegistryDword -Path $sysKey -Name 'DisableCAD' -Value 0
        Write-Log "Ctrl+Alt+Del requirement enabled (DisableCAD=0)." "PASS"
    } | Out-Null

    Invoke-Step -Name "Do not display last signed-in user name" -Action {
        $sysKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
        Set-RegistryDword -Path $sysKey -Name 'DontDisplayLastUserName' -Value 1
        Write-Log "Last signed-in user name hidden." "PASS"
    } | Out-Null

    Invoke-Step -Name "Configure SmartScreen / Explorer hardening (best effort)" -Action {
        $explorerPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
        Set-RegistryDword -Path $explorerPol -Name 'EnableSmartScreen' -Value 1
        # ShellSmartScreenLevel is string in some cases; set as string
        if (-not (Test-Path $explorerPol)) { New-Item -Path $explorerPol -Force | Out-Null }
        New-ItemProperty -Path $explorerPol -Name 'ShellSmartScreenLevel' -PropertyType String -Value 'Warn' -Force | Out-Null
        Write-Log "SmartScreen policy enabled (Warn)." "PASS"
    } | Out-Null

    Invoke-Step -Name "Optional: Enable LSA protection (RunAsPPL) - may impact compatibility" -Action {
        if (Get-Confirmation -Prompt "Enable LSA protection (RunAsPPL=1)? Recommended but can break some auth plugins") {
            $lsaKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'
            Set-RegistryDword -Path $lsaKey -Name 'RunAsPPL' -Value 1
            Write-Log "LSA protection (RunAsPPL) enabled. Reboot required." "PASS"
        } else {
            Write-Log "LSA protection not changed." "SKIP"
        }
    } | Out-Null

    Invoke-Step -Name "Optional: Clear page file at shutdown (slow shutdown)" -Action {
        if (Get-Confirmation -Prompt "Clear page file at shutdown? (Security benefit, slower shutdown)") {
            $mmKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
            Set-RegistryDword -Path $mmKey -Name 'ClearPageFileAtShutdown' -Value 1
            Write-Log "ClearPageFileAtShutdown enabled." "PASS"
        } else {
            Write-Log "ClearPageFileAtShutdown not changed." "SKIP"
        }
    } | Out-Null

    $Script:NextSectionTitle = 'Applications, Features, and Startup Review'
    $transition = Invoke-SectionPause -NextSectionNumber 9 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 8 -Title "Local Security / UAC / System Hardening" -Status "PASS" -Notes "UAC/LSA/logon hardening applied (some changes may require reboot)"
    return $true
}
# -----------------------------------------------------------------------------
# SECTION 9: APPLICATIONS, FEATURES, AND STARTUP REVIEW
# -----------------------------------------------------------------------------
function Invoke-AppFeatureHardening {
    [CmdletBinding()]
    param()

    Write-SectionHeader 9 "Applications, Features, and Startup Review (Interactive)"

    Invoke-Step -Name "Inventory installed software (report for manual review)" -Action {
        $paths = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
        $apps = foreach ($p in $paths) {
            Get-ItemProperty -Path $p -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName } |
                Select-Object DisplayName, DisplayVersion, Publisher, InstallDate
        }
        $apps = $apps | Sort-Object DisplayName -Unique
        Write-Log "Installed software entries found: $(@($apps).Count)" "INFO"
        $apps | Select-Object -First 60 | ForEach-Object {
            Write-Log ("  App: {0} | Ver={1} | Publisher={2}" -f $_.DisplayName, $_.DisplayVersion, $_.Publisher) "NOTE"
        }
        if (@($apps).Count -gt 60) { Write-Log "  ... (showing first 60 only; review full list manually)" "NOTE" }
        Write-Log "Manually uninstall unauthorized software via Settings/Control Panel based on README." "NOTE"
    } | Out-Null

    Invoke-Step -Name "Review startup commands (registry Run keys)" -Action {
        $runKeys = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
        )
        foreach ($k in $runKeys) {
            if (Test-Path $k) {
                $props = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
                if ($props) {
                    $props.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object {
                        Write-Log ("  Startup [$k] {0} = {1}" -f $_.Name, $_.Value) "NOTE"
                    }
                }
            }
        }
        Write-Log "Review startup entries for unauthorized/persistent programs." "NOTE"
    } | Out-Null

    Invoke-Step -Name "Review Windows optional features (simple checks)" -Action {
        if (Test-CommandExists 'Get-WindowsOptionalFeature') {
            $interesting = @('TelnetClient','TFTP','SimpleTCP','MicrosoftWindowsPowerShellV2','MicrosoftWindowsPowerShellV2Root','SMB1Protocol')
            foreach ($name in $interesting) {
                $f = Get-WindowsOptionalFeature -Online -FeatureName $name -ErrorAction SilentlyContinue
                if ($f) {
                    Write-Log ("Feature {0}: {1}" -f $name, $f.State) "INFO"
                    if ($f.State -eq 'Enabled' -and $name -in @('TelnetClient','TFTP','SimpleTCP','SMB1Protocol','MicrosoftWindowsPowerShellV2','MicrosoftWindowsPowerShellV2Root')) {
                        if (Get-Confirmation -Prompt "Disable feature '$name' ? (recommended unless required)") {
                            Disable-WindowsOptionalFeature -Online -FeatureName $name -NoRestart -ErrorAction Stop | Out-Null
                            Write-Log "Disabled feature '$name'." "PASS"
                        }
                    }
                }
            }
        } else {
            Write-Log "Get-WindowsOptionalFeature unavailable; skipped feature review." "WARN"
        }
    } | Out-Null

    Invoke-Step -Name "Check for common unauthorized server features/roles (best effort)" -Action {
        # On client OS, some may not exist; on server, Get-WindowsFeature exists.
        if (Test-CommandExists 'Get-WindowsFeature') {
            $badRoles = @('Web-Server','FTP-Server','Telnet-Server','SNMP-Service')
            foreach ($r in $badRoles) {
                $feat = Get-WindowsFeature -Name $r -ErrorAction SilentlyContinue
                if ($feat -and $feat.Installed) {
                    Write-Log "Server feature installed: $r (verify if authorized)" "WARN"
                }
            }
        } else {
            Write-Log "Get-WindowsFeature not available (normal on Windows 10 client)." "INFO"
        }
    } | Out-Null

    $Script:NextSectionTitle = 'Shares, Filesystem, and Remote Access Review'
    $transition = Invoke-SectionPause -NextSectionNumber 10 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 9 -Title "Applications, Features, and Startup Review" -Status "PASS" -Notes "Inventory/review completed; manual removal may be required"
    return $true
}
# -----------------------------------------------------------------------------
# SECTION 10: SHARES, FILESYSTEM, AND REMOTE ACCESS SURFACE
# -----------------------------------------------------------------------------
function Invoke-SharesAndAccessHardening {
    [CmdletBinding()]
    param()

    Write-SectionHeader 10 "Shares, Filesystem, and Remote Access Review"

    Invoke-Step -Name "Enumerate SMB shares" -Action {
        if (Test-CommandExists 'Get-SmbShare') {
            $shares = Get-SmbShare -ErrorAction Stop
            foreach ($s in $shares) {
                Write-Log ("Share: {0} | Path={1} | Description={2}" -f $s.Name, $s.Path, $s.Description) "INFO"
            }
            $nonAdmin = $shares | Where-Object { $_.Name -notin @('ADMIN$','C$','IPC$') -and $_.Special -ne $true }
            foreach ($s in $nonAdmin) {
                Write-Log "Non-default share detected: $($s.Name)" "WARN"
                if (Get-Confirmation -Prompt "Remove non-default share '$($s.Name)' ? (Only if unauthorized)") {
                    Remove-SmbShare -Name $s.Name -Force -ErrorAction Stop
                    Write-Log "Removed share '$($s.Name)'." "PASS"
                } else {
                    Write-Log "Left share '$($s.Name)' in place." "NOTE"
                }
            }
        } else {
            Write-Log "Get-SmbShare unavailable; falling back to 'net share'." "WARN"
            & net share
        }
    } | Out-Null

    Invoke-Step -Name "Check hosts file for suspicious entries" -Action {
        $hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
        if (Test-Path $hostsPath) {
            $lines = Get-Content -Path $hostsPath -ErrorAction Stop | Where-Object { $_ -and $_ -notmatch '^\s*#' }
            if ($lines.Count -eq 0) {
                Write-Log "Hosts file has no active entries." "PASS"
            } else {
                Write-Log "Hosts file contains active entries (review manually):" "WARN"
                foreach ($l in $lines) { Write-Log "  HOSTS: $l" "WARN" }
            }
        } else {
            Write-Log "Hosts file not found at expected path." "WARN"
        }
    } | Out-Null

    Invoke-Step -Name "Review scheduled tasks for suspicious non-Microsoft entries (summary)" -Action {
        if (Test-CommandExists 'Get-ScheduledTask') {
            $tasks = Get-ScheduledTask -ErrorAction SilentlyContinue |
                Where-Object { $_.TaskPath -notlike '\Microsoft\*' } |
                Select-Object -First 60 TaskName, TaskPath, State
            $count = @($tasks).Count
            Write-Log "Non-Microsoft scheduled tasks (showing up to 60): $count" "NOTE"
            foreach ($t in $tasks) {
                Write-Log ("  Task: {0}{1} | State={2}" -f $t.TaskPath, $t.TaskName, $t.State) "NOTE"
            }
            Write-Log "Review tasks manually; disable/delete unauthorized ones in Task Scheduler." "NOTE"
        }
    } | Out-Null

    Invoke-Step -Name "Check common persistence locations (report)" -Action {
        $paths = @(
            "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup",
            "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup"
        )
        foreach ($p in $paths) {
            if (Test-Path $p) {
                $items = Get-ChildItem -Path $p -Force -ErrorAction SilentlyContinue
                if (-not $items) {
                    Write-Log "Startup folder empty: $p" "INFO"
                } else {
                    foreach ($it in $items) {
                        Write-Log "Startup item: $($it.FullName)" "WARN"
                    }
                }
            }
        }
    } | Out-Null

    $Script:NextSectionTitle = 'Browser / Remote Tools / Common Misconfig Checks'
    $transition = Invoke-SectionPause -NextSectionNumber 11 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 10 -Title "Shares, Filesystem, and Remote Access Review" -Status "PASS" -Notes "Shares/hosts/startup surfaces reviewed"
    return $true
}
# -----------------------------------------------------------------------------
# SECTION 11: BROWSER / REMOTE TOOLS / COMMON MISCONFIG CHECKS
# -----------------------------------------------------------------------------
function Invoke-CommonMisconfigHardening {
    [CmdletBinding()]
    param()

    Write-SectionHeader 11 "Browser / Remote Tools / Common Misconfig Checks"

    Invoke-Step -Name "Check for Remote Assistance / Remote Desktop registry state (summary)" -Action {
        $ra = 'HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance'
        $ts = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
        Write-Log ("Remote Assistance fAllowToGetHelp: {0}" -f (Get-RegistryValueOrNull -Path $ra -Name 'fAllowToGetHelp')) "INFO"
        Write-Log ("RDP fDenyTSConnections: {0}" -f (Get-RegistryValueOrNull -Path $ts -Name 'fDenyTSConnections')) "INFO"
    } | Out-Null

    Invoke-Step -Name "Disable Windows Script Host (optional, can break legit scripts)" -Action {
        if (Get-Confirmation -Prompt "Disable Windows Script Host (WSH)? This may break some admin scripts") {
            $wshKey = 'HKLM:\SOFTWARE\Microsoft\Windows Script Host\Settings'
            Set-RegistryDword -Path $wshKey -Name 'Enabled' -Value 0
            Write-Log "Windows Script Host disabled (Enabled=0)." "PASS"
        } else {
            Write-Log "WSH left unchanged." "SKIP"
        }
    } | Out-Null

    Invoke-Step -Name "Harden basic Internet Explorer/Legacy settings (best effort)" -Action {
        # Some policies still apply on Win10 and are common in CyberPatriot images
        $main = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
        if (-not (Test-Path $main)) { New-Item -Path $main -Force | Out-Null }
        New-ItemProperty -Path $main -Name 'WarnonBadCertRecving' -PropertyType DWord -Value 1 -Force | Out-Null
        Write-Log "IE setting WarnonBadCertRecving=1 applied (HKCU)." "PASS"
    } | Out-Null

    Invoke-Step -Name "Check WinRM service status" -Action {
        $svc = Get-Service -Name WinRM -ErrorAction SilentlyContinue
        if ($null -eq $svc) { Write-Log "WinRM service not found." "INFO"; return }
        Write-Log "WinRM status: $($svc.Status), Startup: $($svc.StartType)" "INFO"
        if ($svc.Status -eq 'Running' -or $svc.StartType -ne 'Disabled') {
            if (Get-Confirmation -Prompt "Disable WinRM service? (recommended if remote management not required)") {
                try { Stop-Service -Name WinRM -Force -ErrorAction SilentlyContinue } catch {}
                Set-Service -Name WinRM -StartupType Disabled -ErrorAction Stop
                Write-Log "WinRM disabled." "PASS"
            } else {
                Write-Log "WinRM left unchanged." "NOTE"
            }
        }
    } | Out-Null

    Invoke-Step -Name "Check for Telnet client/server remnants" -Action {
        $telnet = Get-Service -Name Telnet -ErrorAction SilentlyContinue
        if ($telnet) {
            Write-Log "Telnet service still present: $($telnet.Status)/$($telnet.StartType)" "WARN"
        } else {
            Write-Log "Telnet service not present." "PASS"
        }
    } | Out-Null

    $Script:NextSectionTitle = 'Local Security Policy Export / Review'
    $transition = Invoke-SectionPause -NextSectionNumber 12 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 11 -Title "Browser / Remote Tools / Common Misconfig Checks" -Status "PASS" -Notes "Common misconfig checks completed"
    return $true
}
# -----------------------------------------------------------------------------
# SECTION 12: LOCAL SECURITY POLICY EXPORT / REVIEW (BEST EFFORT)
# -----------------------------------------------------------------------------
function Invoke-LocalSecurityPolicyReview {
    [CmdletBinding()]
    param()

    Write-SectionHeader 12 "Local Security Policy Export / Review (Best Effort)"

    $exportPath = Join-Path $env:TEMP "SuCS-secpol-export.inf"

    Invoke-Step -Name "Export local security policy with secedit" -Action {
        if (-not (Test-CommandExists 'secedit.exe')) {
            Write-Log "secedit.exe not found; cannot export local security policy." "WARN"
            return
        }
        $out = & secedit /export /cfg $exportPath 2>&1
        $code = $LASTEXITCODE
        if ($code -ne 0 -or -not (Test-Path $exportPath)) {
            Write-Log "secedit export may have failed (exit=$code). Output: $($out | Out-String)" "WARN"
            return
        }
        Write-Log "Local security policy exported to: $exportPath" "PASS"
    } | Out-Null

    Invoke-Step -Name "Review key local security policy values (from export)" -Action {
        if (-not (Test-Path $exportPath)) {
            Write-Log "No exported policy file to review." "SKIP"
            return
        }
        $content = Get-Content -Path $exportPath -ErrorAction Stop
        $keys = @(
            'PasswordComplexity','MinimumPasswordLength','PasswordHistorySize','MaximumPasswordAge','MinimumPasswordAge',
            'LockoutBadCount','LockoutDuration','ResetLockoutCount',
            'EnableAdminAccount','EnableGuestAccount',
            'LimitBlankPasswordUse','DontDisplayLastUserName'
        )
        foreach ($k in $keys) {
            $line = $content | Where-Object { $_ -match "^\s*$k\s*=" } | Select-Object -First 1
            if ($line) {
                Write-Log "Policy: $line" "INFO"
            }
        }
        Write-Log "Review full export manually for deeper checks (User Rights Assignment, Security Options)." "NOTE"
    } | Out-Null

    Invoke-Step -Name "Check DEP policy (report)" -Action {
        if (Test-CommandExists 'bcdedit.exe') {
            try {
                $bcd = & bcdedit /enum "{current}" 2>&1 | Out-String
                if ($bcd -match 'nx\s+(\S+)') {
                    Write-Log "BCD NX/DEP setting: $($Matches[1]) (expected: OptOut or AlwaysOn depending on policy)" "INFO"
                } else {
                    Write-Log "Could not parse NX setting from bcdedit output." "NOTE"
                }
            } catch {
                Write-Log "bcdedit check failed: $($_.Exception.Message)" "WARN"
            }
        }
    } | Out-Null

    Invoke-Step -Name "Check Secure Desktop / UAC registry summary" -Action {
        $uacKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
        $vals = @('EnableLUA','ConsentPromptBehaviorAdmin','PromptOnSecureDesktop','DisableCAD','DontDisplayLastUserName')
        foreach ($v in $vals) {
            $val = Get-RegistryValueOrNull -Path $uacKey -Name $v
            Write-Log ("UAC/System policy {0} = {1}" -f $v, $val) "INFO"
        }
    } | Out-Null

    $Script:NextSectionTitle = 'Malware Scan / Defender Response Actions'
    $transition = Invoke-SectionPause -NextSectionNumber 13 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 12 -Title "Local Security Policy Export / Review" -Status "PASS" -Notes "Policy exported/reviewed (best effort)"
    return $true
}

# -----------------------------------------------------------------------------
# SECTION 13: MALWARE SCAN / DEFENDER RESPONSE ACTIONS
# -----------------------------------------------------------------------------
function Invoke-MalwareScanActions {
    [CmdletBinding()]
    param()

    Write-SectionHeader 13 "Malware Scan / Defender Response Actions"

    $defenderAvailable = Test-CommandExists 'Get-MpComputerStatus'
    if (-not $defenderAvailable) {
        Write-Log "Defender cmdlets unavailable. Use installed AV solution to run a full scan manually." "WARN"
        $Script:NextSectionTitle = 'System Integrity & Update Verification'
        $transition = Invoke-SectionPause -NextSectionNumber 14 -NextSectionTitle $Script:NextSectionTitle
        if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
        Add-SectionResult -Number 13 -Title "Malware Scan / Defender Response Actions" -Status "SKIP" -Notes "Defender cmdlets unavailable"
        return $true
    }

    Invoke-Step -Name "Check current threat detections" -Action {
        try {
            $detections = Get-MpThreatDetection -ErrorAction SilentlyContinue
            $threats = Get-MpThreat -ErrorAction SilentlyContinue
            if (@($threats).Count -gt 0) {
                Write-Log "ACTIVE/KNOWN THREATS FOUND: $(@($threats).Count)" "WARN"
                foreach ($t in $threats) {
                    Write-Log ("  Threat: {0} | SeverityID={1} | Resources={2}" -f $t.ThreatName, $t.SeverityID, ($t.Resources -join '; ')) "WARN"
                }
                if (Get-Confirmation -Prompt "Attempt to remove active threats via Start-MpScan/Remove-MpThreat? (Use Defender UI if unsure)" -DefaultYes) {
                    try {
                        Remove-MpThreat -ErrorAction Stop
                        Write-Log "Remove-MpThreat invoked." "PASS"
                    } catch {
                        Write-Log "Remove-MpThreat failed: $($_.Exception.Message)" "WARN"
                    }
                }
            } else {
                Write-Log "No active threats reported by Get-MpThreat." "PASS"
            }
            if (@($detections).Count -gt 0) {
                Write-Log "Threat detection history entries: $(@($detections).Count) (review in Windows Security)." "NOTE"
            }
        } catch {
            Write-Log "Could not query threat status: $($_.Exception.Message)" "WARN"
        }
    } | Out-Null

    Invoke-Step -Name "Run Defender scan (operator choice)" -Action {
        Write-Host "Scan options:" -ForegroundColor Cyan
        Write-Host "  1) Quick scan (recommended first)"
        Write-Host "  2) Full scan (slow, thorough)"
        Write-Host "  3) Skip scan now"
        $choice = Read-Host "Select option [1-3]"
        switch ($choice) {
            '1' {
                Write-Log "Starting Defender Quick Scan (this may take a few minutes)..." "INFO"
                try {
                    Start-MpScan -ScanType QuickScan -ErrorAction Stop
                    Write-Log "Quick scan completed." "PASS"
                } catch {
                    Write-Log "Quick scan failed: $($_.Exception.Message)" "WARN"
                }
            }
            '2' {
                Write-Log "Starting Defender Full Scan (this can take a long time)..." "WARN"
                if (Get-Confirmation -Prompt "Full scan can take 30+ minutes. Continue?") {
                    try {
                        Start-MpScan -ScanType FullScan -ErrorAction Stop
                        Write-Log "Full scan completed." "PASS"
                    } catch {
                        Write-Log "Full scan failed: $($_.Exception.Message)" "WARN"
                    }
                } else {
                    Write-Log "Full scan cancelled by operator." "SKIP"
                }
            }
            default {
                Write-Log "Scan skipped by operator." "SKIP"
            }
        }
    } | Out-Null

    $Script:NextSectionTitle = 'System Integrity & Update Verification'
    $transition = Invoke-SectionPause -NextSectionNumber 14 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 13 -Title "Malware Scan / Defender Response Actions" -Status "PASS" -Notes "Threats checked; scan run per operator choice"
    return $true
}

# -----------------------------------------------------------------------------
# SECTION 14: SYSTEM INTEGRITY & UPDATE VERIFICATION
# -----------------------------------------------------------------------------
function Invoke-SystemIntegrityChecks {
    [CmdletBinding()]
    param()

    Write-SectionHeader 14 "System Integrity & Update Verification"

    Invoke-Step -Name "Check pending reboot indicators" -Action {
        $pending = $false
        $checks = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
        )
        foreach ($p in $checks) {
            if (Test-Path $p) {
                Write-Log "Pending reboot indicator present: $p" "WARN"
                $pending = $true
            }
        }
        try {
            $pfr = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue
            if ($pfr) {
                Write-Log "PendingFileRenameOperations exists (reboot may be required)." "WARN"
                $pending = $true
            }
        } catch {}
        if (-not $pending) { Write-Log "No common pending reboot indicators found." "PASS" }
    } | Out-Null

    Invoke-Step -Name "Run DISM RestoreHealth (optional, slow)" -Action {
        if (Get-Confirmation -Prompt "Run 'DISM /Online /Cleanup-Image /RestoreHealth'? (can take a while)") {
            Write-Log "Running DISM RestoreHealth..." "INFO"
            & DISM /Online /Cleanup-Image /RestoreHealth
            $code = $LASTEXITCODE
            if ($code -eq 0) { Write-Log "DISM RestoreHealth completed successfully." "PASS" }
            else { Write-Log "DISM RestoreHealth returned exit code $code." "WARN" }
        } else {
            Write-Log "DISM skipped." "SKIP"
        }
    } | Out-Null

    Invoke-Step -Name "Run System File Checker (optional, slow)" -Action {
        if (Get-Confirmation -Prompt "Run 'sfc /scannow'? (can take a while)") {
            Write-Log "Running SFC /scannow..." "INFO"
            & sfc /scannow
            $code = $LASTEXITCODE
            if ($code -eq 0) { Write-Log "SFC completed (exit 0)." "PASS" }
            else { Write-Log "SFC returned exit code $code (review CBS.log if needed)." "WARN" }
        } else {
            Write-Log "SFC skipped." "SKIP"
        }
    } | Out-Null

    Invoke-Step -Name "Check Windows Update service and last settings reminder" -Action {
        $svc = Get-Service -Name wuauserv -ErrorAction SilentlyContinue
        if ($svc) { Write-Log "wuauserv: $($svc.Status) / $($svc.StartType)" "INFO" }
        Write-Log "Reminder: verify updates installed/rebooted in Windows Settings if required by scenario." "NOTE"
    } | Out-Null

    $Script:NextSectionTitle = 'User Account Remediation'
    $transition = Invoke-SectionPause -NextSectionNumber 15 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 14 -Title "System Integrity & Update Verification" -Status "PASS" -Notes "Integrity checks run per operator choice"
    return $true
}
# -----------------------------------------------------------------------------
# SECTION 15: USER ACCOUNT REMEDIATION (INTERACTIVE)
# -----------------------------------------------------------------------------
function Invoke-UserRemediation {
    [CmdletBinding()]
    param()

    Write-SectionHeader 15 "User Account Remediation (Interactive)"

    Write-Log "This section is interactive and should be driven by the scenario README/authorized users list." "NOTE"
    Write-Log "Password prompts are UNMASKED by user request; values are not logged or stored." "NOTE"

    Invoke-Step -Name "Bulk password change (optional, excludes one operator-specified account)" -Action {
        Write-Host "WARNING: This sets the SAME password for ALL enabled local users except the one excluded account you specify." -ForegroundColor Yellow
        if (-not (Get-Confirmation -Prompt "Change passwords for ALL enabled local users now (with one optional excluded account)?" )) {
            Write-Log "Bulk password change skipped by operator." "SKIP"
            return
        }

        $excludeUser = Read-Host "Enter ONE username to exclude from bulk password change (leave blank to exclude none)"
        if ($null -eq $excludeUser) { $excludeUser = '' }
        $excludeUser = $excludeUser.Trim()

        $pw1 = Get-PlainTextInput -Prompt "Enter NEW password to apply to selected users (visible/plain text)"
        $pw2 = Get-PlainTextInput -Prompt "Re-enter NEW password (visible/plain text)"
        if ($pw1 -ne $pw2) { throw "Passwords did not match. Bulk password change aborted." }
        if ([string]::IsNullOrWhiteSpace($pw1)) { throw "Empty password not allowed. Bulk password change aborted." }

        $secure = ConvertTo-SecureString -String $pw1 -AsPlainText -Force
        $users = Get-LocalUser | Sort-Object Name
        $changed = 0
        $skipped = 0

        foreach ($u in $users) {
            if (-not $u.Enabled) {
                Write-Log "Bulk password: skipped disabled user '$($u.Name)'." "SKIP"
                $skipped++
                continue
            }
            if (-not [string]::IsNullOrWhiteSpace($excludeUser) -and $u.Name.Equals($excludeUser, [System.StringComparison]::OrdinalIgnoreCase)) {
                Write-Log "Bulk password: excluded operator-specified user '$($u.Name)'." "NOTE"
                $skipped++
                continue
            }

            try {
                Set-LocalUser -Name $u.Name -Password $secure -ErrorAction Stop
                Write-Log "Bulk password changed for '$($u.Name)' (value not logged)." "PASS"
                $changed++
            } catch {
                Write-Log "Bulk password change FAILED for '$($u.Name)': $($_.Exception.Message)" "WARN"
            }
        }

        Write-Log "Bulk password change complete. Changed=$changed Skipped=$skipped Excluded='$excludeUser'." "INFO"
        if ([string]::IsNullOrWhiteSpace($excludeUser)) {
            Write-Log "No exclusion account was specified; all enabled local users were targeted." "WARN"
        }
        $pw1 = $null; $pw2 = $null; $secure = $null
        [GC]::Collect()
    } | Out-Null

    Invoke-Step -Name "Review local users and prompt for actions (individual)" -Action {
        $users = Get-LocalUser | Sort-Object Name
        foreach ($u in $users) {
            Write-Host ""
            Write-Host ("User: {0} (Enabled={1}, PasswordRequired={2})" -f $u.Name, $u.Enabled, $u.PasswordRequired) -ForegroundColor Cyan
            $action = Read-Host "Action for '$($u.Name)' ? [K]eep / [D]isable / [E]nable / [P]assword change / [S]kip user"
            if ($null -eq $action) { $action = '' }
            switch ($action.Trim().ToUpperInvariant()) {
                'D' {
                    if (Get-Confirmation -Prompt "Disable user '$($u.Name)' ?" ) {
                        Disable-LocalUser -Name $u.Name -ErrorAction Stop
                        Write-Log "Disabled user '$($u.Name)'." "PASS"
                    } else { Write-Log "Did not disable '$($u.Name)'." "SKIP" }
                }
                'E' {
                    if (Get-Confirmation -Prompt "Enable user '$($u.Name)' ?" ) {
                        Enable-LocalUser -Name $u.Name -ErrorAction Stop
                        Write-Log "Enabled user '$($u.Name)'." "PASS"
                    } else { Write-Log "Did not enable '$($u.Name)'." "SKIP" }
                }
                'P' {
                    $pw1 = Get-PlainTextInput -Prompt "Enter new password for '$($u.Name)' (visible/plain text)"
                    $pw2 = Get-PlainTextInput -Prompt "Re-enter new password for '$($u.Name)' (visible/plain text)"
                    if ($pw1 -ne $pw2) { throw "Passwords did not match for '$($u.Name)'." }
                    if ([string]::IsNullOrWhiteSpace($pw1)) { throw "Empty password not allowed for '$($u.Name)'." }
                    $secure = ConvertTo-SecureString -String $pw1 -AsPlainText -Force
                    Set-LocalUser -Name $u.Name -Password $secure -ErrorAction Stop
                    Write-Log "Password changed for '$($u.Name)' (value not logged)." "PASS"
                    $pw1 = $null; $pw2 = $null; $secure = $null; [GC]::Collect()
                }
                default {
                    Write-Log "No change for user '$($u.Name)'." "SKIP"
                }
            }
        }
    } | Out-Null

    Invoke-Step -Name "Review Administrators group membership (interactive removal)" -Action {
        try {
            $admins = Get-LocalGroupMember -Group 'Administrators' -ErrorAction Stop
            foreach ($m in $admins) {
                Write-Host ""
                Write-Host "Administrators member: $($m.Name) ($($m.ObjectClass))" -ForegroundColor Yellow
                Write-Host "WARNING: Removing the wrong account (your current user or last enabled admin) can lock you out of admin access." -ForegroundColor Yellow
                if (Get-Confirmation -Prompt "Remove '$($m.Name)' from Administrators?") {
                    try {
                        Remove-LocalGroupMember -Group 'Administrators' -Member $m.Name -ErrorAction Stop
                        Write-Log "Removed '$($m.Name)' from Administrators." "PASS"
                    } catch {
                        Write-Log "Failed to remove '$($m.Name)' from Administrators: $($_.Exception.Message)" "WARN"
                    }
                } else {
                    Write-Log "Kept '$($m.Name)' in Administrators." "NOTE"
                }
            }
        } catch {
            Write-Log "Could not review/modify Administrators group: $($_.Exception.Message)" "WARN"
        }
    } | Out-Null

    $Script:NextSectionTitle = 'Evidence Collection & Documentation'
    $transition = Invoke-SectionPause -NextSectionNumber 16 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 15 -Title "User Account Remediation" -Status "PASS" -Notes "Interactive user/admin remediation completed"
    return $true
}
# -----------------------------------------------------------------------------
# SECTION 16: EVIDENCE COLLECTION & DOCUMENTATION
# -----------------------------------------------------------------------------
function Invoke-EvidenceCollection {
    [CmdletBinding()]
    param()

    Write-SectionHeader 16 "Evidence Collection & Documentation"

    $reportDir = Split-Path -Path $Script:LogFile -Parent
    if ([string]::IsNullOrWhiteSpace($reportDir)) { $reportDir = (Get-Location).Path }
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $evidenceDir = Join-Path $reportDir "Evidence_$stamp"

    Invoke-Step -Name "Create evidence output directory" -Action {
        if (-not (Test-Path -LiteralPath $evidenceDir)) {
            New-Item -ItemType Directory -Path $evidenceDir -Force | Out-Null
        }
        Write-Log "Evidence directory: $evidenceDir" "PASS"
    } | Out-Null

    Invoke-Step -Name "Export local users and groups" -Action {
        Get-LocalUser | Select-Object * | Out-File -FilePath (Join-Path $evidenceDir 'local-users.txt') -Encoding UTF8
        Get-LocalGroup | Select-Object Name, Description | Out-File -FilePath (Join-Path $evidenceDir 'local-groups.txt') -Encoding UTF8
        foreach ($g in @('Administrators','Users','Remote Desktop Users','Guests')) {
            try {
                $members = Get-LocalGroupMember -Group $g -ErrorAction Stop | Select-Object Name, ObjectClass, PrincipalSource
                $members | Out-File -FilePath (Join-Path $evidenceDir ("group-{0}.txt" -f ($g -replace '[^A-Za-z0-9_-]','_'))) -Encoding UTF8
            } catch {
                "Could not query group ${g}: $($_.Exception.Message)" | Out-File -FilePath (Join-Path $evidenceDir ("group-{0}.txt" -f ($g -replace '[^A-Za-z0-9_-]','_'))) -Encoding UTF8
            }
        }
        Write-Log "Exported local users/groups." "PASS"
    } | Out-Null

    Invoke-Step -Name "Export network/listening port information" -Action {
        try { & ipconfig /all | Out-File -FilePath (Join-Path $evidenceDir 'ipconfig-all.txt') -Encoding UTF8 } catch {}
        if (Test-CommandExists 'Get-NetTCPConnection') {
            Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
                Sort-Object LocalPort | Select-Object LocalAddress,LocalPort,OwningProcess,State |
                Out-File -FilePath (Join-Path $evidenceDir 'listening-ports.txt') -Encoding UTF8
        } else {
            & netstat -ano | Out-File -FilePath (Join-Path $evidenceDir 'netstat-ano.txt') -Encoding UTF8
        }
        Write-Log "Exported network/listener info." "PASS"
    } | Out-Null

    Invoke-Step -Name "Export firewall/service/task/share summaries" -Action {
        if (Test-CommandExists 'Get-NetFirewallProfile') {
            Get-NetFirewallProfile | Format-List * | Out-File -FilePath (Join-Path $evidenceDir 'firewall-profiles.txt') -Encoding UTF8
        }
        Get-Service | Sort-Object DisplayName | Select-Object Name,DisplayName,Status,StartType |
            Out-File -FilePath (Join-Path $evidenceDir 'services.txt') -Encoding UTF8
        if (Test-CommandExists 'Get-SmbShare') {
            Get-SmbShare | Format-List * | Out-File -FilePath (Join-Path $evidenceDir 'smb-shares.txt') -Encoding UTF8
        }
        if (Test-CommandExists 'Get-ScheduledTask') {
            Get-ScheduledTask | Select-Object TaskName,TaskPath,State |
                Out-File -FilePath (Join-Path $evidenceDir 'scheduled-tasks.txt') -Encoding UTF8
        }
        Write-Log "Exported firewall/service/share/task summaries." "PASS"
    } | Out-Null

    Invoke-Step -Name "Export policy/security summaries" -Action {
        try { & auditpol /get /category:* | Out-File -FilePath (Join-Path $evidenceDir 'auditpol.txt') -Encoding UTF8 } catch {}
        try { & net accounts | Out-File -FilePath (Join-Path $evidenceDir 'net-accounts.txt') -Encoding UTF8 } catch {}
        try { & secedit /export /cfg (Join-Path $evidenceDir 'secpol-export.inf') | Out-Null } catch {}
        if (Test-CommandExists 'Get-MpComputerStatus') {
            try { Get-MpComputerStatus | Format-List * | Out-File -FilePath (Join-Path $evidenceDir 'defender-status.txt') -Encoding UTF8 } catch {}
            try { Get-MpPreference | Format-List * | Out-File -FilePath (Join-Path $evidenceDir 'defender-preferences.txt') -Encoding UTF8 } catch {}
        }
        Write-Log "Exported policy/security summaries." "PASS"
    } | Out-Null

    Invoke-Step -Name "Export installed programs and startup entries" -Action {
        $paths = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
        $apps = foreach ($p in $paths) {
            Get-ItemProperty -Path $p -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName } |
                Select-Object DisplayName, DisplayVersion, Publisher, InstallDate
        }
        $apps | Sort-Object DisplayName -Unique | Out-File -FilePath (Join-Path $evidenceDir 'installed-programs.txt') -Encoding UTF8

        $runKeys = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
        )
        $startupLines = @()
        foreach ($k in $runKeys) {
            if (Test-Path $k) {
                $props = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
                if ($props) {
                    $props.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object {
                        $startupLines += "[$k] $($_.Name) = $($_.Value)"
                    }
                }
            }
        }
        $startupLines | Out-File -FilePath (Join-Path $evidenceDir 'startup-run-keys.txt') -Encoding UTF8
        Write-Log "Exported installed programs/startup entries." "PASS"
    } | Out-Null

    Write-Log "Evidence collection complete: $evidenceDir" "PASS"
    $Script:NextSectionTitle = 'Final Review & Report'
    $transition = Invoke-SectionPause -NextSectionNumber 17 -NextSectionTitle $Script:NextSectionTitle
    if ($transition -eq 'Quit' -or $Script:QuitRequested) { throw "Execution stopped by user at section boundary." }
    Add-SectionResult -Number 16 -Title "Evidence Collection & Documentation" -Status "PASS" -Notes "Evidence exported to $evidenceDir"
    return $true
}
# -----------------------------------------------------------------------------
# SECTION 17: FINAL REVIEW & REPORT
# -----------------------------------------------------------------------------
function Invoke-FinalReport {
    [CmdletBinding()]
    param()

    Write-SectionHeader 17 "Final Review & Report"

    $endTime = Get-Date
    $duration = $endTime - $Script:StartTime

    Write-Log "Session ID: $($Script:SessionId)" "INFO"
    Write-Log "Start Time: $($Script:StartTime)" "INFO"
    Write-Log "End Time:   $endTime" "INFO"
    Write-Log "Duration:   $($duration.ToString())" "INFO"
    Write-Log "Log File:   $($Script:LogFile)" "INFO"

    Write-Host ""
    Write-Host "Section Results:" -ForegroundColor Cyan
    foreach ($r in $Script:SectionResults) {
        $color = switch ($r.Status) {
            'PASS' { 'Green' }
            'WARN' { 'Yellow' }
            'FAIL' { 'Red' }
            'SKIP' { 'DarkYellow' }
            default { 'Gray' }
        }
        $line = "[{0}] Section {1}: {2} - {3}" -f $r.Status, $r.Section, $r.Title, $r.Notes
        Write-Host $line -ForegroundColor $color
        Write-Log $line "INFO"
    }

    $fails = @($Script:SectionResults | Where-Object { $_.Status -eq 'FAIL' }).Count
    $warns = @($Script:SectionResults | Where-Object { $_.Status -eq 'WARN' }).Count
    $passes = @($Script:SectionResults | Where-Object { $_.Status -eq 'PASS' }).Count
    $skips = @($Script:SectionResults | Where-Object { $_.Status -eq 'SKIP' }).Count

    Write-Host ""
    Write-Host "Summary: PASS=$passes WARN=$warns FAIL=$fails SKIP=$skips" -ForegroundColor Cyan
    Write-Log "Summary: PASS=$passes WARN=$warns FAIL=$fails SKIP=$skips" "INFO"

    Write-Host ""
    Write-Host "Manual follow-up checklist (common CyberPatriot items):" -ForegroundColor Yellow
    $manual = @(
        "Read the README/scenario and score report carefully (authorized users/admins, required services, critical apps)",
        "Install all required Windows updates and reboot if needed",
        "Remove unauthorized users/software/media files per scenario rules",
        "Verify password policies and local security policies in secpol.msc if domain GPO is not overriding",
        "Check scheduled tasks, startup folders, and services for persistence/malware",
        "Verify firewall rules and disabled insecure services (RDP/SMBv1/Telnet/FTP) match scenario requirements",
        "Run AV scan and review quarantined items",
        "Answer forensic questions after securing the system (but do not destroy evidence)"
    )
    foreach ($m in $manual) {
        Write-Host " - $m"
        Write-Log "Manual follow-up: $m" "NOTE"
    }

    if ($fails -gt 0 -or $warns -gt 0) {
        Write-Log "Script finished with warnings/failures. Review log before closing." "WARN"
    } else {
        Write-Log "Script finished with no recorded failures/warnings." "PASS"
    }

    Add-SectionResult -Number 17 -Title "Final Review & Report" -Status "PASS" -Notes "Summary displayed; manual checklist provided"
    return $true
}
# -----------------------------------------------------------------------------
# MAIN EXECUTION
# -----------------------------------------------------------------------------
function Invoke-SuCSHardening {
    [CmdletBinding()]
    param()

    Initialize-Logging -Path $LogPath

    Write-Host ""
    Write-Host "==============================================================" -ForegroundColor Cyan
    Write-Host "  SuCS - Windows 10 Hardening (Southern Utah Cyber Security)" -ForegroundColor Cyan
    Write-Host "==============================================================" -ForegroundColor Cyan
    Write-Host "Session ID : $($Script:SessionId)"
    Write-Host "Log File   : $($Script:LogFile)"
    Write-Host "Fail-Safe  : $($Script:FailSafeMode)"
    Write-Host "AutoConfirm: $($Script:AutoConfirmMode)"
    Write-Host ""
    Write-Host "Notes:" -ForegroundColor Yellow
    Write-Host " - Review the CyberPatriot README/forensics before making changes." 
    Write-Host " - This script pauses between sections for manual review."
    Write-Host " - Password prompts are UNMASKED by request and are NOT stored/logged."
    Write-Host ""

    $startInput = Read-Host "SuCS hardening run now? [Y/n or Section#]"
    if ($null -eq $startInput) { $startInput = '' }
    $startInput = $startInput.Trim()

    $startSection = 0
    if ([string]::IsNullOrWhiteSpace($startInput) -or $startInput -match '^(y|yes)$') {
        $startSection = 0
    } elseif ($startInput -match '^(n|no|q|quit)$') {
        Write-Log "Operator cancelled before start." "WARN"
        return
    } elseif ($startInput -match '^\d+$') {
        $startSection = [int]$startInput
        if ($startSection -lt 0 -or $startSection -gt 17) {
            throw "Invalid section number '$startSection'. Valid range is 0-17."
        }
        Write-Log "Operator requested to jump directly to Section $startSection." "NOTE"
    } else {
        throw "Invalid input '$startInput'. Enter Y, N, or a section number (0-17)."
    }

    $sections = @(
        @{ Number=0;  Title='Pre-Flight Checks & Initialization';            Action={ Invoke-PreflightChecks } },
        @{ Number=1;  Title='Install Image / VM Configuration';              Action={ Invoke-VMConfiguration } },
        @{ Number=2;  Title='Windows Update Configuration & Hardening';      Action={ Invoke-WindowsUpdateHardening } },
        @{ Number=3;  Title='Windows Defender & Firewall Hardening';         Action={ Invoke-DefenderFirewallHardening } },
        @{ Number=4;  Title='Local Users, Groups, and Password Policy';      Action={ Invoke-AccountPolicyHardening } },
        @{ Number=5;  Title='Services Hardening';                            Action={ Invoke-ServicesHardening } },
        @{ Number=6;  Title='Network & Protocol Hardening';                  Action={ Invoke-NetworkProtocolHardening } },
        @{ Number=7;  Title='Audit Policy & Logging';                        Action={ Invoke-AuditPolicyHardening } },
        @{ Number=8;  Title='Local Security / UAC / System Hardening';       Action={ Invoke-LocalSecurityHardening } },
        @{ Number=9;  Title='Applications, Features, and Startup Review';    Action={ Invoke-AppFeatureHardening } },
        @{ Number=10; Title='Shares, Filesystem, and Remote Access Review'; Action={ Invoke-SharesAndAccessHardening } },
        @{ Number=11; Title='Browser / Remote Tools / Common Misconfig Checks'; Action={ Invoke-CommonMisconfigHardening } },
        @{ Number=12; Title='Local Security Policy Export / Review';         Action={ Invoke-LocalSecurityPolicyReview } },
        @{ Number=13; Title='Malware Scan / Defender Response Actions';     Action={ Invoke-MalwareScanActions } },
        @{ Number=14; Title='System Integrity & Update Verification';        Action={ Invoke-SystemIntegrityChecks } },
        @{ Number=15; Title='User Account Remediation';                      Action={ Invoke-UserRemediation } },
        @{ Number=16; Title='Evidence Collection & Documentation';           Action={ Invoke-EvidenceCollection } },
        @{ Number=17; Title='Final Review & Report';                         Action={ Invoke-FinalReport } }
    )

    foreach ($s in $sections) {
        $num = [int]$s.Number
        $title = [string]$s.Title

        if ($num -lt $startSection) {
            continue
        }

        if ($null -ne $Script:SkipNextSectionNumber -and $num -eq [int]$Script:SkipNextSectionNumber) {
            Write-Log "Section $num skipped by operator choice at previous section boundary: $title" "SKIP"
            Add-SectionResult -Number $num -Title $title -Status "SKIP" -Notes "Skipped from previous section boundary prompt"
            $Script:SkipNextSectionNumber = $null
            continue
        }

        try {
            & $s.Action

            # Most sections add their own PASS result; avoid duplicate if already present
            $already = $Script:SectionResults | Where-Object { $_.Section -eq $num } | Select-Object -First 1
            if (-not $already) {
                Add-SectionResult -Number $num -Title $title -Status "PASS" -Notes "Completed"
            }

            # For the final section, no next-section prompt is needed
            if ($num -eq 17) { break }

        } catch {
            $msg = $_.Exception.Message

            # User requested quit at a section boundary prompt
            if ($msg -eq 'Execution stopped by user at section boundary.') {
                Write-Log "Run stopped by operator at section boundary (after Section $num context)." "WARN"
                break
            }

            Write-Log "Section $num FAILED: $title :: $msg" "ERROR"
            $already = $Script:SectionResults | Where-Object { $_.Section -eq $num } | Select-Object -First 1
            if (-not $already) {
                Add-SectionResult -Number $num -Title $title -Status "FAIL" -Notes $msg
            }

            if ($Script:FailSafeMode) {
                Write-Host ""
                Write-Host "FAIL-SAFE STOP: Section $num failed." -ForegroundColor Red
                Write-Host "Error: $msg" -ForegroundColor Red
                Write-Host "Fix the issue manually, then you can rerun the script." -ForegroundColor Yellow
                $cont = Read-Host "Type 'continue' to proceed to next section, or press Enter to stop"
                if ($cont -ne 'continue') {
                    Write-Log "Execution stopped by fail-safe after Section $num failure." "ERROR"
                    break
                }
                Write-Log "Operator chose to continue past failed Section $num." "WARN"
            } else {
                Write-Log "Fail-safe disabled; continuing after Section $num failure." "WARN"
            }
        }
    }

    # If final report didn't run (e.g., aborted early), print a minimal summary
    $hasFinal = $Script:SectionResults | Where-Object { $_.Section -eq 17 } | Select-Object -First 1
    if (-not $hasFinal) {
        Write-Host ""
        Write-Host "Run ended before Section 17. Partial summary:" -ForegroundColor Yellow
        foreach ($r in $Script:SectionResults) {
            Write-Host ("[{0}] Section {1}: {2}" -f $r.Status, $r.Section, $r.Title)
        }
        Write-Log "Run ended before final report. Partial results recorded." "WARN"
        Write-Log "Log file: $($Script:LogFile)" "INFO"
    }
}

# Entrypoint
try {
    Invoke-SuCSHardening
} catch {
    # Last-resort catch to ensure error is visible and logged when possible
    $errMsg = $_.Exception.Message
    if ($Script:LogFile) {
        try { Write-Log "FATAL: $errMsg" "ERROR" } catch {}
    }
    Write-Host "FATAL ERROR: $errMsg" -ForegroundColor Red
    Write-Host "Check the log file (if created) for details." -ForegroundColor Yellow
    exit 1
}
