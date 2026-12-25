# ============================================================================
#  scripts\lib\backup.ps1 - Copy a file, keeping a backup of a different one
# ============================================================================

function Copy-WithBackup {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )

    if (-not (Test-Path -Path $Destination -PathType Leaf)) {
        Copy-Item -Path $Source -Destination $Destination -Force
        return "copied"
    }

    $sourceHash = (Get-FileHash -Path $Source -Algorithm SHA256).Hash
    $destinationHash = (Get-FileHash -Path $Destination -Algorithm SHA256).Hash
    if ($sourceHash -eq $destinationHash) {
        return "unchanged"
    }

    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    Copy-Item -Path $Destination -Destination "$Destination.bak-$stamp" -Force
    Copy-Item -Path $Source -Destination $Destination -Force
    return "backed-up"
}
