# ============================================================================
#  libs\blur_explorer\uninstall.ps1 - Unregister ExplorerBlurMica DLL
# ============================================================================
. "$PSScriptRoot\..\tui\tui.ps1"
$ErrorActionPreference = "Continue"

Write-TuiHeader "ExplorerBlurMica -- Uninstall"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-TuiWarn "Administrator privileges required to unregister ExplorerBlurMica."
    Write-TuiInfo "Requesting UAC elevation..."
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit 0
}

$dllPath = "$PSScriptRoot\ExplorerBlurMica.dll"
$unregistered = $true
if (Test-Path $dllPath) {
    Write-TuiInfo "Unregistering DLL via regsvr32 /u..."
    $regsvr = Start-Process regsvr32.exe -ArgumentList "/u /s `"$dllPath`"" -Wait -PassThru
    if ($regsvr.ExitCode -eq 0) {
        Write-TuiOk "ExplorerBlurMica DLL unregistered"
    } else {
        Write-TuiErr "Unregistration failed with exit code $($regsvr.ExitCode)"
        $unregistered = $false
    }
}

$appDataDir = "$env:APPDATA\ExplorerBlurMica"
if (Test-Path $appDataDir) {
    Remove-Item -Path $appDataDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-TuiOk "Removed configuration directory at $appDataDir"
}

if ($unregistered) {
    Write-TuiOk "ExplorerBlurMica uninstalled successfully!"
} else {
    Write-TuiErr "ExplorerBlurMica was not uninstalled -- see the error above."
}
Wait-TuiPause
if (-not $unregistered) {
    exit 1
}

