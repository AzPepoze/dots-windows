# ============================================================================
#  scripts\update.ps1 - Git Pull & Dotfile Configuration Reload
# ============================================================================
param(
    [switch]$Pulled
)

. "$PSScriptRoot\..\libs\tui\tui.ps1"
. "$PSScriptRoot\lib\repo.ps1"
$ErrorActionPreference = "Continue"

# ============================================================================
# Pull
# ============================================================================
function Invoke-DotsPull {
    $selfPath = "$PSScriptRoot\update.ps1"
    $selfHashBefore = (Get-FileHash -Path $selfPath -Algorithm SHA256).Hash

    Write-TuiInfo "Fetching and pulling latest changes..."
    Write-TuiSeparator
    $pulled = Update-DotsRepo
    Write-Host ""

    if (-not $pulled) {
        Write-TuiErr "Git pull failed -- dotfiles were not reloaded."
        exit 1
    }
    Write-TuiOk "Repository updated successfully"

    $selfHashAfter = (Get-FileHash -Path $selfPath -Algorithm SHA256).Hash
    if ($selfHashAfter -ne $selfHashBefore) {
        Write-TuiInfo "update.ps1 changed -- running the new version..."
        & $selfPath -Pulled
        exit $LASTEXITCODE
    }
}

# ============================================================================
# Main logic
# ============================================================================
function Invoke-DotsUpdate {
    Write-TuiHeader "Update Dots"

    if (-not $Pulled) {
        Invoke-DotsPull
    }

    Write-Host ""
    Write-TuiInfo "Reloading dotfile configurations..."
    & "$PSScriptRoot\load-config.ps1"

    Write-Host ""
    Write-TuiOk "Update completed successfully!"
}

# ============================================================================
# Entry point
# ============================================================================
Invoke-DotsUpdate
