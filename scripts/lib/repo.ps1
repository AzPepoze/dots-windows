# ============================================================================
#  scripts\lib\repo.ps1 - Fast-forward pull of the dots-windows repository
# ============================================================================

function Update-DotsRepo {
    $repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
    git -C $repoRoot pull --ff-only | Out-Host
    return ($LASTEXITCODE -eq 0)
}
