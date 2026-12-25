# ============================================================================
#  scripts\lib\backup.ps1 - Copy a file, keeping a backup of a different one
# ============================================================================

function Copy-WithBackup {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination,
        [string]$BackupPath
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

    if (-not $BackupPath) {
        $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
        $BackupPath = "$Destination.bak-$stamp"
    }
    $backupDir = Split-Path -Parent $BackupPath
    if (-not (Test-Path -Path $backupDir)) {
        New-Item -ItemType Directory -Path $backupDir -Force -ErrorAction Stop | Out-Null
    }
    # Stop here when the backup fails, so the old file is never lost
    Copy-Item -Path $Destination -Destination $BackupPath -Force -ErrorAction Stop
    Copy-Item -Path $Source -Destination $Destination -Force
    return "backed-up"
}
