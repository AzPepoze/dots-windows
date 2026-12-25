# ============================================================================
#  utils\add-vscode-context-menu.ps1 - Add "Open with Code" to Context Menu
# ============================================================================
. "$PSScriptRoot\..\libs\tui\tui.ps1"
$ErrorActionPreference = "Continue"

Write-TuiHeader "VS Code -- Context Menu"

# Check Administrator privileges
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-TuiWarn "Administrator privileges required to write registry keys."
    Write-TuiInfo "Requesting elevation..."
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit 0
}

# Writes under HKEY_CLASSES_ROOT by literal path: "*" is a wildcard in PSDrive paths
function Register-OpenWithCodeEntry {
    param(
        [string]$SubKey,
        [string]$Command,
        [string]$CodeExe
    )

    $menuKey = [Microsoft.Win32.Registry]::ClassesRoot.CreateSubKey($SubKey)
    try {
        $menuKey.SetValue("", "Open with Code")
        $menuKey.SetValue("Icon", "`"$CodeExe`",0")
    } finally {
        $menuKey.Close()
    }

    $commandKey = [Microsoft.Win32.Registry]::ClassesRoot.CreateSubKey("$SubKey\command")
    try {
        $commandKey.SetValue("", $Command)
    } finally {
        $commandKey.Close()
    }
}

# Locate VS Code executable
$codeCandidates = @(
    "$env:LOCALAPPDATA\Programs\Microsoft VS Code\Code.exe",
    "$env:ProgramFiles\Microsoft VS Code\Code.exe",
    "${env:ProgramFiles(x86)}\Microsoft VS Code\Code.exe"
)

$codeExe = $codeCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $codeExe) {
    Write-TuiErr "VS Code executable not found in standard paths."
    Write-TuiDim "  Checked:"
    foreach ($c in $codeCandidates) { Write-TuiDim "    $c" }
    Wait-TuiPause
    exit 1
}

Write-TuiOk "Found VS Code: $codeExe"
Write-TuiSection "Adding Registry Keys"

$targets = @(
    @{ SubKey = "*\shell\Open with Code"; Cmd = "`"$codeExe`" `"%1`""; Label = "File" },
    @{ SubKey = "Directory\shell\Open with Code"; Cmd = "`"$codeExe`" `"%1`""; Label = "Directory" },
    @{ SubKey = "Directory\Background\shell\Open with Code"; Cmd = "`"$codeExe`" `"%V`""; Label = "Background" }
)

$allSucceeded = $true
foreach ($t in $targets) {
    try {
        Register-OpenWithCodeEntry -SubKey $t.SubKey -Command $t.Cmd -CodeExe $codeExe
        Write-TuiOk "$($t.Label) context menu registered"
    } catch {
        $allSucceeded = $false
        Write-TuiErr "Failed to register $($t.Label) context menu: $_"
    }
}

Write-Host ""
if ($allSucceeded) {
    Write-TuiOk "'Open with Code' successfully added to context menus!"
} else {
    Write-TuiErr "'Open with Code' was not added to every context menu -- see the errors above."
}
Wait-TuiPause
