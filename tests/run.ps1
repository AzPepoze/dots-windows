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
$aiSyncScript = Join-Path $repoRoot "scripts/sync-ai.ps1"
$aiSkippedSkills = @("hyprland", "quickshell", "x11-ui-testing", "evolution-data-server", "linux-packaging")
$statusLineInput = '{"model":{"display_name":"Test"},"context_window":{"total_input_tokens":50000,"context_window_size":200000,"used_percentage":25}}'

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

function Write-CheckFile {
    param([string]$Path, [string]$Text)
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

function Read-CheckText {
    param([string]$Path)
    return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8)
}

function New-SyncFolders {
    $root = New-CheckFolder
    return [PSCustomObject]@{
        Root = $root
        Source = (Join-Path $root "source")
        Claude = (Join-Path $root "claude")
        State = (Join-Path $root "state")
        Plugin = (Join-Path $root "plugin")
        Bin = (Join-Path $root "bin")
    }
}

function New-FakeClaudeSource {
    param([string]$Folder)
    Write-CheckFile (Join-Path $Folder "CLAUDE.md") "rules v1"
    Write-CheckFile (Join-Path $Folder "statusline.sh") "status v1"
    Write-CheckFile (Join-Path $Folder "settings.json") '{"model":"sonnet"}'
    Write-CheckFile (Join-Path $Folder "agents/gather.md") "gather v1"
    Write-CheckFile (Join-Path $Folder "agents/old.md") "old v1"
    Write-CheckFile (Join-Path $Folder "output-styles/my-replies.md") "style v1"
    Write-CheckFile (Join-Path $Folder "skills/alpha/SKILL.md") "alpha v1"
    foreach ($skill in $aiSkippedSkills) {
        Write-CheckFile (Join-Path $Folder "skills/$skill/SKILL.md") "linux only"
    }
}

function Invoke-SyncAiScript {
    param([string]$Source, [string]$Claude, [string]$State, [string]$Bin, [string]$Plugin = "")
    $arguments = @{ SourceDir = $Source; ClaudeDir = $Claude; StateDir = $State; BinDir = $Bin }
    if ($Plugin) { $arguments.PluginSourceDir = $Plugin }
    $output = & $aiSyncScript @arguments *>&1
    return (@($output | ForEach-Object { "$_" }) -join "`n")
}

function Get-FileSnapshot {
    param([string]$Folder)
    $lines = Get-ChildItem -LiteralPath $Folder -Recurse -File | ForEach-Object {
        $_.FullName.Substring($Folder.Length) + "|" + $_.LastWriteTimeUtc.Ticks
    }
    return (@($lines | Sort-Object) -join "`n")
}

function Get-BackupFolders {
    param([string]$State)
    return @(Get-ChildItem -LiteralPath (Join-Path $State "ai-backups") -Directory -ErrorAction SilentlyContinue)
}

function Get-JsonPath {
    param($Value, [string[]]$Names)
    $current = $Value
    foreach ($name in $Names) {
        if ($null -eq $current) { return $null }
        $prop = $current.PSObject.Properties[$name]
        if ($null -eq $prop) { return $null }
        $current = $prop.Value
    }
    return $current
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

function Test-AiSyncFirstRun {
    $folders = New-SyncFolders
    try {
        New-FakeClaudeSource $folders.Source
        Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin | Out-Null
        $failures = @()
        foreach ($rel in @("CLAUDE.md", "statusline.sh", "settings.json", "agents/gather.md", "agents/old.md", "output-styles/my-replies.md", "skills/alpha/SKILL.md")) {
            if (-not (Test-Path -LiteralPath (Join-Path $folders.Claude $rel))) { $failures += "missing after first run: $rel" }
        }
        foreach ($skill in $aiSkippedSkills) {
            if (Test-Path -LiteralPath (Join-Path $folders.Claude "skills/$skill")) { $failures += "skipped skill was copied: $skill" }
        }
        $before = Get-FileSnapshot $folders.Claude
        $output = Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin
        if ($output -notmatch "Copied 0, updated 0, backed up 0, removed 0") { $failures += "second run reported changes" }
        if ((Get-FileSnapshot $folders.Claude) -cne $before) { $failures += "second run changed a file (content or LastWriteTime)" }
        if (@(Get-BackupFolders $folders.State).Count -ne 0) { $failures += "second run made a backup folder" }
        foreach ($failure in $failures) { Write-TuiErr $failure }
        return ($failures.Count -eq 0)
    } finally {
        Remove-Item -LiteralPath $folders.Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-AiSyncEditedAndUnedited {
    $folders = New-SyncFolders
    try {
        New-FakeClaudeSource $folders.Source
        Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin | Out-Null
        Write-CheckFile (Join-Path $folders.Claude "agents/gather.md") "my own edit"
        Write-CheckFile (Join-Path $folders.Source "agents/gather.md") "gather v2"
        Write-CheckFile (Join-Path $folders.Source "agents/old.md") "old v2"
        Write-CheckFile (Join-Path $folders.Source "skills/alpha/SKILL.md") "alpha v2"
        Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin | Out-Null
        $failures = @()
        $backups = Get-BackupFolders $folders.State
        if ($backups.Count -ne 1) {
            $failures += "expected one backup folder, found $($backups.Count)"
        } else {
            $backupRoot = $backups[0].FullName
            if ((Read-CheckText (Join-Path $backupRoot "agents/gather.md")) -cne "my own edit") { $failures += "edited file was not backed up with its content" }
            if (Test-Path -LiteralPath (Join-Path $backupRoot "agents/old.md")) { $failures += "unedited file was backed up" }
            if (Test-Path -LiteralPath (Join-Path $backupRoot "skills/alpha/SKILL.md")) { $failures += "unedited skill was backed up" }
            if (@(Get-ChildItem -LiteralPath $backupRoot -Recurse -File).Count -ne 1) { $failures += "backup folder holds more than the edited file" }
        }
        if ((Read-CheckText (Join-Path $folders.Claude "agents/gather.md")) -cne "gather v2") { $failures += "edited file was not replaced by the source" }
        if ((Read-CheckText (Join-Path $folders.Claude "agents/old.md")) -cne "old v2") { $failures += "unedited file was not replaced by the source" }
        if ((Read-CheckText (Join-Path $folders.Claude "skills/alpha/SKILL.md")) -cne "alpha v2") { $failures += "unedited skill was not replaced by the source" }
        if (@(Get-ChildItem -LiteralPath $folders.Claude -Recurse -File | Where-Object { $_.Name -like "*.bak*" }).Count -ne 0) { $failures += "a backup landed in the Claude folder" }
        foreach ($failure in $failures) { Write-TuiErr $failure }
        return ($failures.Count -eq 0)
    } finally {
        Remove-Item -LiteralPath $folders.Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-AiSyncRemovedFiles {
    $folders = New-SyncFolders
    try {
        New-FakeClaudeSource $folders.Source
        Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin | Out-Null
        Remove-Item -LiteralPath (Join-Path $folders.Source "agents/old.md") -Force
        Remove-Item -LiteralPath (Join-Path $folders.Source "skills/alpha/SKILL.md") -Force
        Remove-Item -LiteralPath (Join-Path $folders.Source "agents/gather.md") -Force
        Write-CheckFile (Join-Path $folders.Claude "agents/gather.md") "my own edit"
        Write-CheckFile (Join-Path $folders.Claude "skills/mine/SKILL.md") "my skill"
        Write-CheckFile (Join-Path $folders.Claude "skills/synced/notes.md") "synced notes"
        Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin | Out-Null
        $failures = @()
        if (Test-Path -LiteralPath (Join-Path $folders.Claude "agents/old.md")) { $failures += "unedited removed file was not deleted" }
        if (Test-Path -LiteralPath (Join-Path $folders.Claude "skills/alpha")) { $failures += "empty skill folder was not removed" }
        if ((Read-CheckText (Join-Path $folders.Claude "agents/gather.md")) -cne "my own edit") { $failures += "edited removed file was changed or deleted" }
        if ((Read-CheckText (Join-Path $folders.Claude "skills/mine/SKILL.md")) -cne "my skill") { $failures += "user's own skill was changed" }
        if ((Read-CheckText (Join-Path $folders.Claude "skills/synced/notes.md")) -cne "synced notes") { $failures += "skills/synced was changed" }
        $manifest = ConvertFrom-Json -InputObject (Read-CheckText (Join-Path $folders.State "ai-manifest.json"))
        $names = @($manifest.PSObject.Properties.Name)
        foreach ($gone in @("agents/old.md", "agents/gather.md", "skills/alpha/SKILL.md")) {
            if ($names -contains $gone) { $failures += "manifest still lists $gone" }
        }
        foreach ($failure in $failures) { Write-TuiErr $failure }
        return ($failures.Count -eq 0)
    } finally {
        Remove-Item -LiteralPath $folders.Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-AiSyncEmptySource {
    $folders = New-SyncFolders
    try {
        New-FakeClaudeSource $folders.Source
        Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin | Out-Null
        Get-ChildItem -LiteralPath $folders.Source -Force | Remove-Item -Recurse -Force
        Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin | Out-Null
        $kept = (Test-Path -LiteralPath (Join-Path $folders.Claude "CLAUDE.md")) -and (Test-Path -LiteralPath (Join-Path $folders.Claude "agents/gather.md"))
        if (-not $kept) { Write-TuiErr "an empty source deleted synced files" }
        return $kept
    } finally {
        Remove-Item -LiteralPath $folders.Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-AiSettingsMerge {
    $folders = New-SyncFolders
    try {
        $sectionSign = [string][char]0x00A7
        $sourceSettings = '{"model":"sonnet","theme":"light","permissions":{"defaultMode":"ask"},"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"python3 ~/.claude/hooks/guard.py"}]}],"SessionStart":[{"matcher":"compact","hooks":[{"type":"command","command":"echo SECTION"}]}]},"statusLine":{"type":"command","command":"bash ~/.claude/statusline.sh"},"enabledPlugins":{"plugin@market":true},"pluginConfigs":{"plugin@market":{"options":{"mode":"source"}}},"modelSettings":{"claude-sonnet-5-5":{"effortLevel":"medium"}}}'.Replace("SECTION", $sectionSign)
        $targetSettings = '{"model":"opus","theme":"dark","permissions":{"defaultMode":"auto"},"hooks":{"SessionStart":[{"matcher":"old"},{"matcher":"older"}],"winOnly":{"l2":{"l3":{"l4":{"l5":{"l6":"keep-hook"}}}}}},"pluginConfigs":{"plugin@market":{"options":{"mode":"windows"}},"winPlugin":{"l2":{"l3":{"l4":{"l5":{"l6":"keep-plugin"}}}}}},"modelSettings":{"claude-win-only":{"effortLevel":"high"}},"customRoot":"stays"}'
        New-FakeClaudeSource $folders.Source
        Write-CheckFile (Join-Path $folders.Source "settings.json") $sourceSettings
        Write-CheckFile (Join-Path $folders.Claude "settings.json") $targetSettings
        Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin | Out-Null

        $settingsPath = Join-Path $folders.Claude "settings.json"
        $raw = Read-CheckText $settingsPath
        $bytes = [System.IO.File]::ReadAllBytes($settingsPath)
        $parsed = ConvertFrom-Json -InputObject $raw
        $failures = @()
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $failures += "settings.json has a BOM" }
        if (-not $raw.Contains("echo " + $sectionSign)) { $failures += "section sign was lost" }
        if ((Get-JsonPath $parsed @("model")) -cne "opus") { $failures += "model was changed" }
        if ((Get-JsonPath $parsed @("theme")) -cne "dark") { $failures += "theme was changed" }
        if ((Get-JsonPath $parsed @("permissions", "defaultMode")) -cne "auto") { $failures += "permissions were changed" }
        if ((Get-JsonPath $parsed @("customRoot")) -cne "stays") { $failures += "key missing in source was removed" }
        if ((Get-JsonPath $parsed @("modelSettings", "claude-win-only", "effortLevel")) -cne "high") { $failures += "Windows-only modelSettings entry was lost" }
        if ((Get-JsonPath $parsed @("modelSettings", "claude-sonnet-5-5", "effortLevel")) -cne "medium") { $failures += "source modelSettings entry not merged" }
        if ((Get-JsonPath $parsed @("hooks", "winOnly", "l2", "l3", "l4", "l5", "l6")) -cne "keep-hook") { $failures += "6-level Windows-only hooks value was lost" }
        if ((Get-JsonPath $parsed @("pluginConfigs", "winPlugin", "l2", "l3", "l4", "l5", "l6")) -cne "keep-plugin") { $failures += "6-level Windows-only pluginConfigs value was lost" }
        if ((Get-JsonPath $parsed @("pluginConfigs", "plugin@market", "options", "mode")) -cne "source") { $failures += "source leaf did not win in pluginConfigs" }
        if (@($parsed.hooks.SessionStart).Count -ne 1) { $failures += "SessionStart array was not replaced by the source array" }
        if ($raw.Contains("guard.py") -or $parsed.hooks.PSObject.Properties["PreToolUse"]) { $failures += "hook that runs an unsynced script was merged" }
        if (-not ($raw -match '"SessionStart"\s*:\s*\[')) { $failures += "SessionStart is no longer a JSON array" }
        $sessionItem = @($parsed.hooks.SessionStart)[0]
        if ((Get-JsonPath $sessionItem @("matcher")) -cne "compact") { $failures += "SessionStart item not from source" }
        if ((Get-JsonPath $parsed @("outputStyle")) -cne "my-replies") { $failures += "outputStyle was not set" }
        $backupFiles = @(Get-ChildItem -LiteralPath $folders.State -Recurse -File -Filter "settings.json")
        if ($backupFiles.Count -ne 1) {
            $failures += "expected one settings.json backup, found $($backupFiles.Count)"
        } elseif ((Read-CheckText $backupFiles[0].FullName) -cne $targetSettings) {
            $failures += "settings.json backup does not hold the old file"
        }
        foreach ($failure in $failures) { Write-TuiErr $failure }
        return ($failures.Count -eq 0)
    } finally {
        Remove-Item -LiteralPath $folders.Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-AiSettingsInvalidJson {
    $folders = New-SyncFolders
    try {
        New-FakeClaudeSource $folders.Source
        Write-CheckFile (Join-Path $folders.Claude "settings.json") "{ not json"
        Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin | Out-Null
        $failures = @()
        if ((Read-CheckText (Join-Path $folders.Claude "settings.json")) -cne "{ not json") { $failures += "invalid settings.json was changed" }
        if (-not (Test-Path -LiteralPath (Join-Path $folders.Claude "agents/gather.md"))) { $failures += "other parts did not run after invalid settings.json" }
        foreach ($failure in $failures) { Write-TuiErr $failure }
        return ($failures.Count -eq 0)
    } finally {
        Remove-Item -LiteralPath $folders.Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function New-FakePluginSource {
    param([string]$Folder)
    Write-CheckFile (Join-Path $Folder ".claude-plugin/plugin.json") '{"name":"opencode"}'
    Write-CheckFile (Join-Path $Folder "SKILL.md") "pane v1"
    Write-CheckFile (Join-Path $Folder "skills/opencode-workers/opencode-workers") "#!/bin/bash`necho v1"
    Write-CheckFile (Join-Path $Folder "docs/old.md") "old v1"
}

function Test-AiPluginSync {
    $folders = New-SyncFolders
    try {
        New-FakeClaudeSource $folders.Source
        New-FakePluginSource $folders.Plugin
        Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin $folders.Plugin | Out-Null
        $pluginTarget = Join-Path $folders.Claude "skills/opencode"
        $launcherPath = Join-Path $folders.Bin "opencode-workers"
        $failures = @()
        foreach ($rel in @(".claude-plugin/plugin.json", "SKILL.md", "skills/opencode-workers/opencode-workers", "docs/old.md")) {
            if (-not (Test-Path -LiteralPath (Join-Path $pluginTarget $rel) -PathType Leaf)) { $failures += "plugin file missing after first run: $rel" }
        }
        if (-not (Test-Path -LiteralPath $launcherPath -PathType Leaf)) {
            $failures += "launcher missing after first run"
        } else {
            $launcherBytes = [System.IO.File]::ReadAllBytes($launcherPath)
            if ($launcherBytes -contains 13) { $failures += "launcher has CR line endings" }
            if ($launcherBytes.Length -ge 3 -and $launcherBytes[0] -eq 0xEF -and $launcherBytes[1] -eq 0xBB -and $launcherBytes[2] -eq 0xBF) { $failures += "launcher has a BOM" }
            $claudeSlashes = $folders.Claude.Replace("\", "/")
            $expectedLauncher = "#!/bin/bash`n" + 'exec "' + $claudeSlashes + '/skills/opencode/skills/opencode-workers/opencode-workers" "$@"' + "`n"
            if ((Read-CheckText $launcherPath) -cne $expectedLauncher) { $failures += "launcher text is not the expected two lines" }
        }
        Write-CheckFile (Join-Path $pluginTarget "history.tsv") "history v1"
        $second = Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin $folders.Plugin
        if ($second -notmatch "Copied 0, updated 0, backed up 0, removed 0") { $failures += "second run with the plugin reported changes" }
        if ((Read-CheckText (Join-Path $pluginTarget "history.tsv")) -cne "history v1") { $failures += "history.tsv did not survive a sync" }
        Remove-Item -LiteralPath (Join-Path $folders.Plugin "docs/old.md") -Force
        Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin $folders.Plugin | Out-Null
        if (Test-Path -LiteralPath (Join-Path $pluginTarget "docs/old.md")) { $failures += "plugin file removed from the source was not removed" }
        Get-ChildItem -LiteralPath $folders.Plugin -Force | Remove-Item -Recurse -Force
        Invoke-SyncAiScript $folders.Source $folders.Claude $folders.State $folders.Bin $folders.Plugin | Out-Null
        if (-not (Test-Path -LiteralPath (Join-Path $pluginTarget ".claude-plugin/plugin.json") -PathType Leaf)) { $failures += "an emptied plugin source deleted installed files" }
        if ((Read-CheckText (Join-Path $pluginTarget "history.tsv")) -cne "history v1") { $failures += "history.tsv was lost after an emptied plugin source" }
        foreach ($failure in $failures) { Write-TuiErr $failure }
        return ($failures.Count -eq 0)
    } finally {
        Remove-Item -LiteralPath $folders.Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-AiStatusLineFromGitHub {
    $folders = New-SyncFolders
    try {
        $output = & $aiSyncScript -ClaudeDir $folders.Claude -StateDir $folders.State -BinDir $folders.Bin *>&1
        $secondOutput = & $aiSyncScript -ClaudeDir $folders.Claude -StateDir $folders.State -BinDir $folders.Bin *>&1
        $statusPath = Join-Path $folders.State "arch/dots/base/home/claude/statusline.sh"
        $failures = @()
        if (-not (Test-Path -LiteralPath $statusPath -PathType Leaf)) {
            $failures += "clone did not produce statusline.sh"
            $output | ForEach-Object { Write-Host "    $_" }
        } else {
            if (-not ("$secondOutput" -match "Copied 0, updated 0, backed up 0, removed 0")) { $failures += "second sync from the clone changed something: $secondOutput" }
            if ([System.IO.File]::ReadAllBytes($statusPath) -contains 13) { $failures += "source statusline.sh has CR line endings" }
            $gitBash = Join-Path (Join-Path (Join-Path $env:ProgramFiles "Git") "bin") "bash.exe"
            if (-not (Test-Path -LiteralPath $gitBash -PathType Leaf)) {
                $failures += "Git Bash not found: $gitBash"
            } else {
                $lines = @($statusLineInput | & $gitBash $statusPath 2>$null)
                if ($lines.Count -ne 1 -or $lines[0].Trim() -eq "") { $failures += "statusline.sh printed $($lines.Count) line(s), expected one non-empty line" }
            }
        }
        foreach ($failure in $failures) { Write-TuiErr $failure }
        return ($failures.Count -eq 0)
    } finally {
        Remove-Item -LiteralPath $folders.Root -Recurse -Force -ErrorAction SilentlyContinue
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
        @{ Name = "AI sync copies files and skips Linux skills"; Function = "Test-AiSyncFirstRun" }
        @{ Name = "AI sync backs up edits and replaces unedited files"; Function = "Test-AiSyncEditedAndUnedited" }
        @{ Name = "AI sync removes unedited files and keeps edited ones"; Function = "Test-AiSyncRemovedFiles" }
        @{ Name = "AI sync keeps everything when the source is empty"; Function = "Test-AiSyncEmptySource" }
        @{ Name = "AI settings merge keeps Windows-only values"; Function = "Test-AiSettingsMerge" }
        @{ Name = "AI settings leave invalid JSON untouched"; Function = "Test-AiSettingsInvalidJson" }
        @{ Name = "AI sync installs the OpenCode plugin"; Function = "Test-AiPluginSync" }
        @{ Name = "AI status line from the GitHub repo runs in bash"; Function = "Test-AiStatusLineFromGitHub" }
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
