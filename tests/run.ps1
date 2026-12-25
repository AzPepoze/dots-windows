# ============================================================================
#  tests\run.ps1 - Repository checks for dots-windows (Windows PowerShell 5.1)
#
#  Usage:
#    .\tests\run.ps1    # exits 1 when any check fails
# ============================================================================
. "$PSScriptRoot\..\libs\tui\tui.ps1"
. "$PSScriptRoot\..\scripts\lib\download.ps1"
. "$PSScriptRoot\..\scripts\lib\backup.ps1"
. "$PSScriptRoot\..\scripts\lib\logon-task.ps1"
$ErrorActionPreference = "Continue"

# ============================================================================
# Config
# ============================================================================
$repoRoot = (Resolve-Path "$PSScriptRoot\..").Path
$missingUrl = "https://raw.githubusercontent.com/AzPepoze/dots-windows/main/tests/does-not-exist.txt"
$smallFileUrl = "https://raw.githubusercontent.com/AzPepoze/dots-windows/main/update.cmd"
$gitReleaseApi = "https://api.github.com/repos/git-for-windows/git/releases/latest"
$gitAssetPattern = '^Git-[\d.]+-64-bit\.exe$'
$testTaskName = "DotsWindowsChecksTest"

# ============================================================================
# Helpers
# ============================================================================
function Get-TrackedFiles {
    param([string]$Pattern)
    return @(git -C $repoRoot ls-files -- $Pattern | ForEach-Object { Join-Path $repoRoot $_ })
}

function New-CheckFolder {
    $folder = Join-Path ([System.IO.Path]::GetTempPath()) ("dots-checks-" + [guid]::NewGuid().ToString("N"))
    return (New-Item -ItemType Directory -Path $folder -Force).FullName
}

# ============================================================================
# Checks
# ============================================================================
function Test-PowerShellParse {
    $failures = 0
    foreach ($file in Get-TrackedFiles -Pattern "*.ps1") {
        $tokens = $null
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$tokens, [ref]$errors)
        foreach ($err in $errors) {
            Write-TuiErr "$file`:$($err.Extent.StartLineNumber): $($err.Message)"
            $failures++
        }
    }
    return ($failures -eq 0)
}

function Test-AutoHotkeySyntax {
    $ahkCommand = Get-Command AutoHotkey64.exe -ErrorAction SilentlyContinue
    if (-not $ahkCommand) {
        Write-TuiErr "AutoHotkey64.exe not found in PATH"
        return $false
    }

    $failures = 0
    foreach ($file in Get-TrackedFiles -Pattern "*.ahk") {
        $output = & $ahkCommand.Source /ErrorStdOut /validate $file 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-TuiErr "AutoHotkey validation failed: $file"
            $output | ForEach-Object { Write-TuiDim "  $_" }
            $failures++
        }
    }
    return ($failures -eq 0)
}

function Test-SaveDownload {
    $folder = New-CheckFolder
    try {
        $missingPath = Join-Path $folder "missing.txt"
        $missingResult = Save-Download -Url $missingUrl -Destination $missingPath
        $missingOk = ($missingResult -eq $false) -and (-not (Test-Path $missingPath))

        $smallPath = Join-Path $folder "small.cmd"
        $smallResult = Save-Download -Url $smallFileUrl -Destination $smallPath
        $smallOk = ($smallResult -eq $true) -and (Test-Path $smallPath)

        if (-not $missingOk) { Write-TuiErr "Save-Download 404 URL: expected `$false and no file" }
        if (-not $smallOk) { Write-TuiErr "Save-Download small file: expected `$true and a file" }
        return ($missingOk -and $smallOk)
    } finally {
        Remove-Item -Path $folder -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Mirrors the Git asset lookup in scripts\bootstrap.ps1, which cannot use scripts\lib
function Test-GitInstallerUrl {
    try {
        $release = Invoke-RestMethod -Uri $gitReleaseApi -Headers @{ "User-Agent" = "dots-windows-checks" }
        $asset = $release.assets | Where-Object { $_.name -match $gitAssetPattern } | Select-Object -First 1
        if (-not $asset) {
            Write-TuiErr "No Git release asset matches $gitAssetPattern"
            return $false
        }
        $response = Invoke-WebRequest -Uri $asset.browser_download_url -Method Head -UseBasicParsing
        return ($response.StatusCode -eq 200)
    } catch {
        Write-TuiErr "Git installer lookup failed: $_"
        return $false
    }
}

function Test-CopyWithBackup {
    $folder = New-CheckFolder
    try {
        $source = Join-Path $folder "source.txt"
        $destination = Join-Path $folder "destination.txt"

        Set-Content -Path $source -Value "first"
        $copiedResult = Copy-WithBackup -Source $source -Destination $destination

        $unchangedResult = Copy-WithBackup -Source $source -Destination $destination

        $firstContent = Get-Content -Path $source -Raw
        Set-Content -Path $source -Value "second"
        $backedUpResult = Copy-WithBackup -Source $source -Destination $destination
        $backups = @(Get-ChildItem -Path $folder -Filter "destination.txt.bak-*")
        $backupKeptOld = ($backups.Count -eq 1) -and ((Get-Content -Path $backups[0].FullName -Raw) -eq $firstContent)

        $allOk = ($copiedResult -eq "copied") -and ($unchangedResult -eq "unchanged") -and ($backedUpResult -eq "backed-up") -and $backupKeptOld
        if (-not $allOk) { Write-TuiErr "Copy-WithBackup returned '$copiedResult', '$unchangedResult', '$backedUpResult'; backup kept old: $backupKeptOld" }
        return $allOk
    } finally {
        Remove-Item -Path $folder -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-LogonTaskRoundTrip {
    $scriptPath = Join-Path $repoRoot "scripts\startup.ps1"
    try {
        if (-not (Register-LogonTask -Name $testTaskName -ScriptPath $scriptPath -Mode "Run")) {
            Write-TuiErr "Register-LogonTask failed for '$testTaskName'"
            return $false
        }

        $settings = (Get-ScheduledTask -TaskName $testTaskName -ErrorAction Stop).Settings
        $batteryFlagsOk = ($settings.DisallowStartIfOnBatteries -eq $false) -and ($settings.StopIfGoingOnBatteries -eq $false)
        if (-not $batteryFlagsOk) { Write-TuiErr "Test task still has battery stop/start restrictions" }

        $removed = Unregister-LogonTask -Name $testTaskName
        $gone = -not (Test-LogonTask -Name $testTaskName)
        return ($batteryFlagsOk -and $removed -and $gone)
    } finally {
        if (Test-LogonTask -Name $testTaskName) {
            Unregister-LogonTask -Name $testTaskName | Out-Null
        }
    }
}

# ============================================================================
# Main logic
# ============================================================================
function Invoke-CheckRun {
    param([string]$Name, [string]$Function)

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    $passed = & $Function
    $stopwatch.Stop()

    $seconds = [math]::Round($stopwatch.Elapsed.TotalSeconds, 2)
    if ($passed -eq $true) {
        Write-TuiOk "$Name ($seconds s)"
    } else {
        Write-TuiErr "$Name ($seconds s)"
    }
    return [PSCustomObject]@{ Name = $Name; Passed = ($passed -eq $true); Seconds = $seconds }
}

function Invoke-AllChecks {
    $checks = @(
        @{ Name = "Every tracked .ps1 parses"; Function = "Test-PowerShellParse" }
        @{ Name = "Every tracked .ahk validates"; Function = "Test-AutoHotkeySyntax" }
        @{ Name = "Save-Download handles 404 and real files"; Function = "Test-SaveDownload" }
        @{ Name = "Git installer asset URL answers 200"; Function = "Test-GitInstallerUrl" }
        @{ Name = "Copy-WithBackup returns all three results"; Function = "Test-CopyWithBackup" }
        @{ Name = "Logon task has no battery restrictions"; Function = "Test-LogonTaskRoundTrip" }
    )

    $totalWatch = [System.Diagnostics.Stopwatch]::StartNew()
    Write-TuiHeader "Dots-Windows -- Checks"
    $results = @()
    foreach ($check in $checks) {
        $results += Invoke-CheckRun -Name $check.Name -Function $check.Function
    }
    $totalWatch.Stop()

    $failed = @($results | Where-Object { -not $_.Passed })
    $slowest = $results | Sort-Object -Property Seconds -Descending | Select-Object -First 1
    Write-TuiSeparator
    Write-TuiDim ("Wall time: {0} s (slowest: {1}, {2} s)" -f [math]::Round($totalWatch.Elapsed.TotalSeconds, 2), $slowest.Name, $slowest.Seconds)
    if ($failed.Count -gt 0) {
        Write-TuiErr "$($failed.Count) check(s) failed"
        exit 1
    }
    Write-TuiOk "All checks passed"
}

# ============================================================================
# Entry point
# ============================================================================
Invoke-AllChecks
