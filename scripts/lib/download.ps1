# ============================================================================
#  scripts\lib\download.ps1 - Download a file with curl.exe or Invoke-WebRequest
# ============================================================================

function Save-Download {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$Destination
    )

    Remove-Item -Path $Destination -Force -ErrorAction SilentlyContinue
    $hasCurl = [bool](Get-Command curl.exe -ErrorAction SilentlyContinue)

    if ($hasCurl) {
        curl.exe -f -L -# -o $Destination $Url
        $succeeded = ($LASTEXITCODE -eq 0)
    } else {
        try {
            Invoke-WebRequest -Uri $Url -OutFile $Destination -ErrorAction Stop
            $succeeded = $true
        } catch {
            $succeeded = $false
        }
    }

    if (-not $succeeded) {
        Remove-Item -Path $Destination -Force -ErrorAction SilentlyContinue
    }
    return $succeeded
}
