# ============================================================================
#  scripts\startup.ps1 - Startup Task Runner & Logon Scheduler
#
#  Usage:
#    .\startup.ps1 -Mode Run       # Launch all items in startup\
#    .\startup.ps1 -Mode Enable    # Register Windows Logon Scheduled Task
#    .\startup.ps1 -Mode Disable   # Remove the Logon Scheduled Task
#    .\startup.ps1 -Mode Status    # Print whether the Logon Task is registered
#    .\startup.ps1 -Mode Setup     # Alias for Enable (kept for compatibility)
# ============================================================================
param(
    [ValidateSet("Run", "Enable", "Disable", "Status", "Setup")]
    [string]$Mode = "Run"
)

. "$PSScriptRoot\..\libs\tui\tui.ps1"
. "$PSScriptRoot\lib\logon-task.ps1"
$ErrorActionPreference = "Continue"

$repoRoot   = (Resolve-Path "$PSScriptRoot\..").Path
$startupDir = (Resolve-Path "$PSScriptRoot\..\startup").Path
$taskName   = "RunStartupFolder"
$logPath    = "$env:LOCALAPPDATA\dots-windows\logs\startup.log"
$logMaxLines = 500
$ahkSettleSeconds = 2

# ----------------------------------------------------------------------------
# Log helpers
# ----------------------------------------------------------------------------
function Write-StartupLog {
    param([string]$Message)

    $logDir = Split-Path $logPath
    if (-not (Test-Path $logDir)) {
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    }

    $stamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Add-Content -Path $logPath -Value "$stamp $Message"

    $lines = @(Get-Content -Path $logPath)
    if ($lines.Count -gt $logMaxLines) {
        $lines | Select-Object -Last $logMaxLines | Set-Content -Path $logPath
    }
}

# ----------------------------------------------------------------------------
# AutoHotkey helpers (only processes whose command line points into this repo)
# ----------------------------------------------------------------------------
function Get-RepoAutoHotkeyProcesses {
    $ahkProcesses = @(Get-CimInstance -ClassName Win32_Process -Filter "Name LIKE 'AutoHotkey%'")
    return @($ahkProcesses | Where-Object {
        $_.CommandLine -and $_.CommandLine.IndexOf($repoRoot, [System.StringComparison]::OrdinalIgnoreCase) -ge 0
    })
}

function Stop-RepoAutoHotkey {
    Get-RepoAutoHotkeyProcesses | ForEach-Object {
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
    }
}

function Get-AliveAutoHotkeyText {
    $alive = @(Get-RepoAutoHotkeyProcesses | ForEach-Object { "$($_.Name) (pid $($_.ProcessId))" })
    if ($alive.Count -eq 0) {
        return "none"
    }
    return ($alive -join ", ")
}

# ----------------------------------------------------------------------------
# Task helpers
# ----------------------------------------------------------------------------
function Register-StartupTask {
    $taskScript = (Resolve-Path "$PSScriptRoot\startup.ps1").Path

    Write-Host "${script:C_DIM}  Task Name: ${script:C_WHITE}$taskName${script:C_RESET}"
    Write-Host "${script:C_DIM}  Script:    ${script:C_DIM}$taskScript -Mode Run${script:C_RESET}"
    Write-Host ""

    if (Register-LogonTask -Name $taskName -ScriptPath $taskScript -Mode "Run") {
        Write-TuiOk "Logon task '$taskName' created successfully"
        Write-TuiDim "  It will automatically run your startup tasks whenever you log in."
    } else {
        Write-TuiErr "Failed to create scheduled task '$taskName'"
    }
}

function Unregister-StartupTask {
    if (-not (Test-LogonTask -Name $taskName)) {
        Write-TuiWarn "Logon task '$taskName' is not registered (already disabled)."
        return
    }

    if (Unregister-LogonTask -Name $taskName) {
        Write-TuiOk "Logon task '$taskName' removed successfully"
        Write-TuiDim "  startup\ will no longer run automatically at logon."
    } else {
        Write-TuiErr "Failed to remove scheduled task '$taskName'"
    }
}

# ----------------------------------------------------------------------------
# Run mode
# ----------------------------------------------------------------------------
function Invoke-StartupRun {
    Write-TuiHeader "Startup -- Launching Tasks"
    Write-TuiDim "  Running all tasks in startup\ ..."
    Write-Host ""

    if (-not (Test-Path $startupDir)) {
        Write-TuiErr "Startup folder not found at '$startupDir'"
        exit 1
    }

    Write-TuiOk "Found startup folder"
    Write-TuiSeparator
    Write-StartupLog "Startup run started"

    Write-TuiInfo "Terminating existing AutoHotkey processes..."
    Stop-RepoAutoHotkey
    Start-Sleep -Milliseconds 500

    $tasks = Get-ChildItem -Path $startupDir | Where-Object { $_.Extension -match '\.(ahk|lnk)$' }

    if (-not $tasks -or $tasks.Count -eq 0) {
        Write-TuiWarn "No .ahk or .lnk files found in '$startupDir'"
    } else {
        foreach ($t in $tasks) {
            Write-TuiInfo "$($t.Name) --> launching"
            Write-StartupLog "Launching $($t.Name)"
            Start-Process -FilePath $t.FullName -WorkingDirectory $startupDir
            Start-Sleep -Milliseconds 250
        }
    }

    Start-Sleep -Seconds $ahkSettleSeconds
    Write-StartupLog "AutoHotkey alive: $(Get-AliveAutoHotkeyText)"

    Write-TuiSeparator
    Write-TuiOk "All startup tasks launched"
    exit 0
}

# ----------------------------------------------------------------------------
# Dispatch
# ----------------------------------------------------------------------------
$normalized = $Mode.ToLower()

if ($normalized -eq "status") {
    if (Test-LogonTask -Name $taskName) { Write-TuiOk "Startup at logon is ENABLED" } else { Write-TuiWarn "Startup at logon is DISABLED" }
    exit 0
}

if ($normalized -eq "run") {
    Invoke-StartupRun
}

# ==========================================================================
# ENABLE / DISABLE / SETUP: Manage the Logon Scheduled Task (needs admin)
# ==========================================================================
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-TuiWarn "Administrator privileges required to modify the logon task."
    Write-TuiInfo "Requesting UAC elevation..."
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Mode $Mode" -Verb RunAs
    return
}

if ($normalized -eq "disable") {
    Write-TuiHeader "Startup -- Disable"
    Write-TuiDim "  Removes the Windows Scheduled Task that runs startup\ at logon."
    Write-Host ""
    Unregister-StartupTask
} else {
    Write-TuiHeader "Startup -- Enable"
    Write-TuiDim "  Configures a Windows Scheduled Task to run startup\ at logon."
    Write-Host ""
    Register-StartupTask
}
