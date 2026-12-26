# ============================================================================
#  scripts\sync-ai.ps1 - Sync Claude rules, agents, skills and settings from the Arch dots
# ============================================================================
param(
    [string]$SourceDir,
    [string]$PluginSourceDir,
    [string]$ClaudeDir = "$env:USERPROFILE\.claude",
    [string]$StateDir = "$env:LOCALAPPDATA\dots-windows",
    [string]$BinDir = "$env:USERPROFILE\.local\bin"
)

. "$PSScriptRoot\..\libs\tui\tui.ps1"
. "$PSScriptRoot\lib\backup.ps1"
$ErrorActionPreference = "Continue"

# ============================================================================
# Config
# ============================================================================
$repoUrl = "https://github.com/AzPepoze/dots-arch-hyprland.git"
$claudeSubdir = "dots/base/home/claude"
$pluginSubdir = "ai/opencode-plugin"
$pluginTargetFolder = "skills/opencode"
$pluginPrefix = "$pluginTargetFolder/"
$pluginManifestRel = ".claude-plugin/plugin.json"
$pluginHistoryName = "history.tsv"
$launcherName = "opencode-workers"
$launcherTargetRel = "$pluginTargetFolder/skills/opencode-workers/opencode-workers"
$archFolderName = "arch"
$manifestName = "ai-manifest.json"
$backupFolderName = "ai-backups"
$topLevelFiles = @("CLAUDE.md", "statusline.sh")
$syncedFolders = @("agents", "output-styles", "skills")
$skippedSkills = @("hyprland", "quickshell", "x11-ui-testing", "evolution-data-server", "linux-packaging")
$protectedPrefix = "skills/synced/"
$settingKeys = @(
    "hooks", "statusLine", "enabledPlugins", "pluginConfigs", "skillOverrides", "tui",
    "askUserQuestionTimeout", "autoCompactEnabled", "precomputeCompactionEnabled",
    "idleCompaction", "modelSettings"
)
$outputStyleName = "my-replies"
$unsyncedHookPattern = '\.claude[\\/]hooks[\\/]'

# ============================================================================
# Helpers
# ============================================================================
function Get-LocalPath {
    param([string]$Root, [string]$RelPath)
    $separator = [System.IO.Path]::DirectorySeparatorChar.ToString()
    return (Join-Path $Root $RelPath.Replace("/", $separator))
}

function Get-FileSha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function New-ParentFolder {
    param([string]$Path)
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
}

function Write-Utf8File {
    param([string]$Path, [string]$Text)
    $encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $encoding)
}

function New-SyncSummary {
    return @{ Copied = @(); Updated = @(); BackedUp = @(); Removed = @(); Unchanged = @(); Kept = @() }
}

function Read-Manifest {
    param([string]$Path)
    $manifest = @{}
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $manifest }
    try {
        $parsed = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop) -ErrorAction Stop
    } catch {
        Write-TuiWarn "Manifest is not valid JSON, so every existing file counts as edited: $Path"
        return $manifest
    }
    foreach ($prop in $parsed.PSObject.Properties) {
        $manifest[$prop.Name] = $prop.Value
    }
    return $manifest
}

function Write-Manifest {
    param([string]$Path, [hashtable]$Manifest)
    $json = ConvertTo-Json -InputObject $Manifest -Depth 100
    Write-Utf8File -Path $Path -Text $json
}

# ============================================================================
# Source clone
# ============================================================================
function Invoke-Git {
    param([string[]]$GitArgs)
    $output = & git -c core.autocrlf=false @GitArgs 2>&1
    return [PSCustomObject]@{ Succeeded = ($LASTEXITCODE -eq 0); Output = @($output) }
}

function Test-GitResult {
    param($Result, [string]$Message)
    if ($Result.Succeeded) { return $true }
    Write-TuiWarn $Message
    $Result.Output | ForEach-Object { Write-TuiDim "  $_" }
    return $false
}

function New-ArchClone {
    param([string]$ArchDir)
    $clone = Invoke-Git @("clone", "--depth", "1", "--no-checkout", $repoUrl, $ArchDir)
    if (-not (Test-GitResult $clone "Could not clone the Arch dots repo.")) { return $false }
    $config = Invoke-Git @("-C", $ArchDir, "config", "core.autocrlf", "false")
    if (-not (Test-GitResult $config "Could not store core.autocrlf in the clone.")) { return $false }
    return (Export-ArchFolders $ArchDir "HEAD")
}

function Update-ArchClone {
    param([string]$ArchDir)
    $branchResult = Invoke-Git @("-C", $ArchDir, "symbolic-ref", "--short", "HEAD")
    if (-not (Test-GitResult $branchResult "Could not read the branch of the Arch dots clone.")) { return $false }
    $branch = $branchResult.Output[0]
    $fetch = Invoke-Git @("-C", $ArchDir, "fetch", "--depth", "1", "origin", $branch)
    if (-not (Test-GitResult $fetch "Could not fetch the Arch dots repo.")) { return $false }
    return (Export-ArchFolders $ArchDir "FETCH_HEAD")
}

function Get-ArchDir {
    return (Join-Path $StateDir $archFolderName)
}

function Remove-ArchFolder {
    param([string]$ArchDir, [string]$Subdir)
    $folder = Get-LocalPath $ArchDir $Subdir
    if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force }
}

# The plugin folder is optional: a commit without it still exports the Claude folder.
function Test-ArchFolderInCommit {
    param([string]$ArchDir, [string]$Commit, [string]$Subdir)
    $listing = Invoke-Git @("-C", $ArchDir, "ls-tree", "--name-only", $Commit, "--", $Subdir)
    return ($listing.Succeeded -and $listing.Output.Count -gt 0)
}

# Git for Windows refuses a full or sparse checkout, because that repo has file names Windows can't store.
# Starting from an empty index and naming only the folders we need means Git only looks at those folders.
function Export-ArchFolders {
    param([string]$ArchDir, [string]$Commit)
    $empty = Invoke-Git @("-C", $ArchDir, "read-tree", "--empty")
    if (-not (Test-GitResult $empty "Could not reset the Arch dots clone.")) { return $false }
    Remove-ArchFolder $ArchDir $claudeSubdir
    Remove-ArchFolder $ArchDir $pluginSubdir
    $paths = @($claudeSubdir)
    if (Test-ArchFolderInCommit $ArchDir $Commit $pluginSubdir) { $paths += $pluginSubdir }
    $checkout = Invoke-Git (@("-C", $ArchDir, "checkout", $Commit, "--") + $paths)
    return (Test-GitResult $checkout "Could not check out the Claude folder of the Arch dots repo.")
}

function Sync-ArchClone {
    param([string]$ArchDir)
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        Write-TuiWarn "git is not installed, so the Arch dots repo cannot be fetched."
        return $false
    }
    $previousPrompt = $env:GIT_TERMINAL_PROMPT
    $env:GIT_TERMINAL_PROMPT = "0"
    try {
        if (Test-Path -LiteralPath (Join-Path $ArchDir ".git")) {
            return (Update-ArchClone $ArchDir)
        }
        return (New-ArchClone $ArchDir)
    } finally {
        $env:GIT_TERMINAL_PROMPT = $previousPrompt
    }
}

function Get-SourceRoot {
    param([bool]$UseClone)
    if (-not $UseClone) {
        if (-not (Test-Path -LiteralPath $SourceDir -PathType Container)) {
            Write-TuiWarn "Source folder not found: $SourceDir"
            return $null
        }
        return (Resolve-Path -LiteralPath $SourceDir).ProviderPath
    }
    $archDir = Get-ArchDir
    if (-not (Sync-ArchClone $archDir)) {
        Write-TuiWarn "AI setup skipped; no Claude files were changed."
        return $null
    }
    return (Get-LocalPath $archDir $claudeSubdir)
}

# $null means the plugin part is skipped, so its installed files and manifest entries stay as they are.
function Get-PluginSourceRoot {
    param([bool]$UseClone)
    if ($UseClone) { return (Get-LocalPath (Get-ArchDir) $pluginSubdir) }
    if ([string]::IsNullOrEmpty($PluginSourceDir)) { return $null }
    return $PluginSourceDir
}

# ============================================================================
# File sync
# ============================================================================
function Test-SkippedSourcePath {
    param([string]$RelPath)
    $parts = $RelPath.Split("/")
    if ($RelPath.StartsWith($protectedPrefix)) { return $true }
    return ($parts.Count -ge 2 -and $parts[0] -eq "skills" -and $parts[1] -in $skippedSkills)
}

function Get-SourceFiles {
    param([string]$SourceRoot)
    $rels = @()
    foreach ($name in $topLevelFiles) {
        if (Test-Path -LiteralPath (Get-LocalPath $SourceRoot $name) -PathType Leaf) { $rels += $name }
    }
    foreach ($folder in $syncedFolders) {
        $folderPath = Get-LocalPath $SourceRoot $folder
        if (-not (Test-Path -LiteralPath $folderPath -PathType Container)) { continue }
        foreach ($file in Get-ChildItem -LiteralPath $folderPath -Recurse -File) {
            $rel = $file.FullName.Substring($SourceRoot.Length).TrimStart("\", "/").Replace("\", "/")
            if (-not (Test-SkippedSourcePath $rel)) { $rels += $rel }
        }
    }
    return @($rels | Sort-Object)
}

function Copy-SourceFile {
    param([string]$SourcePath, [string]$DestPath)
    New-ParentFolder $DestPath
    Copy-Item -LiteralPath $SourcePath -Destination $DestPath -Force
}

function Sync-SourceFile {
    param(
        [string]$SourcePath,
        [string]$DestPath,
        [string]$RelPath,
        [hashtable]$Manifest,
        [string]$BackupRoot,
        [hashtable]$Summary
    )
    $sourceHash = Get-FileSha256 $SourcePath
    if (-not (Test-Path -LiteralPath $DestPath -PathType Leaf)) {
        Copy-SourceFile $SourcePath $DestPath
        $Summary.Copied += $RelPath
        return $sourceHash
    }
    $destHash = Get-FileSha256 $DestPath
    if ($destHash -eq $sourceHash) {
        $Summary.Unchanged += $RelPath
    } elseif ($Manifest.ContainsKey($RelPath) -and $Manifest[$RelPath] -eq $destHash) {
        Copy-SourceFile $SourcePath $DestPath
        $Summary.Updated += $RelPath
    } else {
        $backupPath = Get-LocalPath $BackupRoot $RelPath
        Copy-WithBackup -Source $SourcePath -Destination $DestPath -BackupPath $backupPath | Out-Null
        $Summary.BackedUp += $RelPath
    }
    return $sourceHash
}

function Remove-EmptyFolders {
    param([string]$ClaudeRoot, [string]$DestPath, [string]$RelPath)
    $topFolder = Get-LocalPath $ClaudeRoot ($RelPath.Split("/")[0])
    $folder = Split-Path -Parent $DestPath
    while ($folder.Length -gt $topFolder.Length -and (Test-Path -LiteralPath $folder -PathType Container)) {
        if (Get-ChildItem -LiteralPath $folder -Force) { return }
        Remove-Item -LiteralPath $folder
        $folder = Split-Path -Parent $folder
    }
}

function Remove-StaleFiles {
    param(
        [string]$ClaudeRoot,
        [hashtable]$OldManifest,
        [string[]]$SourceRels,
        [hashtable]$Summary
    )
    foreach ($rel in @($OldManifest.Keys)) {
        if ($SourceRels -contains $rel -or $rel.StartsWith($protectedPrefix)) { continue }
        $destPath = Get-LocalPath $ClaudeRoot $rel
        if (-not (Test-Path -LiteralPath $destPath -PathType Leaf)) { continue }
        if ((Get-FileSha256 $destPath) -ne $OldManifest[$rel]) {
            Write-TuiWarn "Removed from the source but edited, kept: $rel"
            $Summary.Kept += $rel
            continue
        }
        Remove-Item -LiteralPath $destPath -Force
        Remove-EmptyFolders $ClaudeRoot $destPath $rel
        $Summary.Removed += $rel
    }
}

# ============================================================================
# Settings merge
# ============================================================================
function Test-JsonObject {
    param($Value)
    return ($Value -is [System.Management.Automation.PSCustomObject])
}

function Read-SettingsObject {
    param([string]$Path)
    try {
        $value = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop) -ErrorAction Stop
    } catch {
        return $null
    }
    if (Test-JsonObject $value) { return $value }
    return $null
}

function Merge-SettingValue {
    param($TargetValue, $SourceValue)
    if (-not ((Test-JsonObject $TargetValue) -and (Test-JsonObject $SourceValue))) {
        if ($SourceValue -is [array]) { return ,$SourceValue }
        return $SourceValue
    }
    foreach ($prop in $SourceValue.PSObject.Properties) {
        $existing = $TargetValue.PSObject.Properties[$prop.Name]
        $existingValue = $null
        if ($existing) { $existingValue = $existing.Value }
        $mergedValue = Merge-SettingValue $existingValue $prop.Value
        Add-Member -InputObject $TargetValue -NotePropertyName $prop.Name -NotePropertyValue $mergedValue -Force
    }
    return $TargetValue
}

# The hooks folder is not synced: its scripts need Linux (fcntl). A hook whose script is missing
# exits with code 2, which Claude Code reads as "block this tool call".
function Remove-UnsyncedHooks {
    param($Hooks)
    foreach ($hookEvent in @($Hooks.PSObject.Properties)) {
        $groups = @($hookEvent.Value | Where-Object { -not (@($_.hooks.command) -match $unsyncedHookPattern) })
        if ($groups.Count -eq 0) {
            $Hooks.PSObject.Properties.Remove($hookEvent.Name)
        } else {
            $hookEvent.Value = $groups
        }
    }
}

function Select-SyncedSettings {
    param($Source)
    if (Test-JsonObject $Source.hooks) { Remove-UnsyncedHooks $Source.hooks }
    $synced = [PSCustomObject]@{}
    foreach ($key in $settingKeys) {
        $prop = $Source.PSObject.Properties[$key]
        if ($prop) { Add-Member -InputObject $synced -NotePropertyName $key -NotePropertyValue $prop.Value }
    }
    Add-Member -InputObject $synced -NotePropertyName "outputStyle" -NotePropertyValue $outputStyleName
    return $synced
}

function Merge-SettingsFile {
    param([string]$SourceRoot, [string]$ClaudeRoot, [string]$BackupRoot, [hashtable]$Summary)
    $sourcePath = Join-Path $SourceRoot "settings.json"
    $targetPath = Join-Path $ClaudeRoot "settings.json"
    $source = Read-SettingsObject $sourcePath
    if ($null -eq $source) {
        Write-TuiWarn "Source settings.json is missing or not a JSON object, skipped."
        return
    }
    $target = [PSCustomObject]@{}
    if (Test-Path -LiteralPath $targetPath -PathType Leaf) {
        $target = Read-SettingsObject $targetPath
        if ($null -eq $target) {
            Write-TuiWarn "settings.json is not valid JSON, left untouched: $targetPath"
            return
        }
    }
    $before = ConvertTo-Json -InputObject $target -Depth 100
    $merged = Merge-SettingValue $target (Select-SyncedSettings $source)
    $after = ConvertTo-Json -InputObject $merged -Depth 100
    if ($after -ceq $before) {
        $Summary.Unchanged += "settings.json"
        return
    }
    $tempPath = Join-Path $ClaudeRoot ("settings.json.tmp-" + [guid]::NewGuid().ToString("N"))
    try {
        Write-Utf8File -Path $tempPath -Text $after
        $result = Copy-WithBackup -Source $tempPath -Destination $targetPath -BackupPath (Join-Path $BackupRoot "settings.json")
    } finally {
        Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
    }
    if ($result -eq "copied") {
        $Summary.Copied += "settings.json"
    } else {
        $Summary.BackedUp += "settings.json"
    }
}

# ============================================================================
# OpenCode plugin
# ============================================================================
function Test-PluginSource {
    param([string]$PluginRoot)
    if (-not (Test-Path -LiteralPath $PluginRoot -PathType Container)) { return $false }
    return (Test-Path -LiteralPath (Get-LocalPath $PluginRoot $pluginManifestRel) -PathType Leaf)
}

function Get-PluginFiles {
    param([string]$PluginRoot)
    $rels = @()
    foreach ($file in Get-ChildItem -LiteralPath $PluginRoot -Recurse -File) {
        $rel = $file.FullName.Substring($PluginRoot.Length).TrimStart("\", "/").Replace("\", "/")
        if ($file.Name -ne $pluginHistoryName) { $rels += $rel }
    }
    return @($rels | Sort-Object)
}

# Keeps the plugin's old manifest entries, so a skipped plugin is never treated as removed.
function Keep-PluginEntries {
    param([hashtable]$OldManifest, [hashtable]$NewManifest)
    foreach ($rel in @($OldManifest.Keys)) {
        if ($rel.StartsWith($pluginPrefix)) { $NewManifest[$rel] = $OldManifest[$rel] }
    }
}

function Sync-OpenCodePlugin {
    param(
        [string]$PluginRoot,
        [string]$ClaudeRoot,
        [string]$BackupRoot,
        [hashtable]$OldManifest,
        [hashtable]$NewManifest,
        [hashtable]$Summary
    )
    if ([string]::IsNullOrEmpty($PluginRoot)) {
        Keep-PluginEntries $OldManifest $NewManifest
        return $false
    }
    if (-not (Test-PluginSource $PluginRoot)) {
        Write-TuiWarn "OpenCode plugin source is missing or has no $pluginManifestRel, so the installed plugin was kept: $PluginRoot"
        Keep-PluginEntries $OldManifest $NewManifest
        return $false
    }
    foreach ($rel in Get-PluginFiles $PluginRoot) {
        $targetRel = $pluginPrefix + $rel
        $sourcePath = Get-LocalPath $PluginRoot $rel
        $destPath = Get-LocalPath $ClaudeRoot $targetRel
        $NewManifest[$targetRel] = Sync-SourceFile $sourcePath $destPath $targetRel $OldManifest $BackupRoot $Summary
    }
    return $true
}

function Add-CopyResult {
    param([hashtable]$Summary, [string]$Result, [string]$RelPath)
    switch ($Result) {
        "copied" { $Summary.Copied += $RelPath }
        "unchanged" { $Summary.Unchanged += $RelPath }
        default { $Summary.BackedUp += $RelPath }
    }
}

# The launcher is not in the manifest: it is written only when the plugin was synced.
function Sync-OpenCodeLauncher {
    param([string]$ClaudeRoot, [string]$BinRoot, [string]$BackupRoot, [hashtable]$Summary)
    $claudeSlashes = $ClaudeRoot.Replace("\", "/")
    $text = "#!/bin/bash`n" + 'exec "' + $claudeSlashes + "/" + $launcherTargetRel + '" "$@"' + "`n"
    New-Item -ItemType Directory -Path $BinRoot -Force | Out-Null
    $launcherPath = Join-Path $BinRoot $launcherName
    $tempPath = Join-Path $BinRoot ("$launcherName.tmp-" + [guid]::NewGuid().ToString("N"))
    try {
        Write-Utf8File -Path $tempPath -Text $text
        $result = Copy-WithBackup -Source $tempPath -Destination $launcherPath -BackupPath (Get-LocalPath $BackupRoot "bin/$launcherName")
    } finally {
        Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
    }
    Add-CopyResult $Summary $result "bin/$launcherName"
}

# ============================================================================
# Scoop tools
# ============================================================================
function Test-AnyCommand {
    param([string[]]$Commands)
    foreach ($command in $Commands) {
        if (Get-Command $command -ErrorAction SilentlyContinue) { return $true }
    }
    return $false
}

# Installs $Package with scoop when none of $Commands exists. $Reason says why it is needed.
function Install-ScoopPackage {
    param([string[]]$Commands, [string]$Package, [string]$Reason)
    if (Test-AnyCommand $Commands) { return }
    if (-not (Get-Command scoop -ErrorAction SilentlyContinue)) {
        Write-TuiWarn "$Reason, and scoop is not available to install $Package."
        return
    }
    Write-TuiInfo "Installing $Package with scoop..."
    scoop install $Package | Out-Host
    if (-not (Test-AnyCommand $Commands)) {
        Write-TuiWarn "$Package could not be installed. $Reason."
    }
}

# ============================================================================
# Main logic
# ============================================================================
function Show-SyncSummary {
    param([hashtable]$Summary, [string]$BackupRoot)
    Write-TuiSeparator
    $line = "Copied {0}, updated {1}, backed up {2}, removed {3}, unchanged {4}" -f `
        $Summary.Copied.Count, $Summary.Updated.Count, $Summary.BackedUp.Count, $Summary.Removed.Count, $Summary.Unchanged.Count
    Write-TuiInfo $line
    if (Test-Path -LiteralPath $BackupRoot) {
        Write-TuiInfo "Backups of replaced files: $BackupRoot"
    }
}

function Invoke-AiSync {
    param([bool]$UseClone)
    New-Item -ItemType Directory -Path $StateDir -Force | Out-Null
    $sourceRoot = Get-SourceRoot $UseClone
    if (-not $sourceRoot) { return }
    # A moved or empty source folder must not look like "everything was removed"
    if (-not (Test-Path -LiteralPath (Join-Path $sourceRoot "CLAUDE.md") -PathType Leaf)) {
        Write-TuiWarn "No CLAUDE.md in the source, so no Claude files were changed: $sourceRoot"
        return
    }

    New-Item -ItemType Directory -Path $ClaudeDir -Force | Out-Null
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $backupRoot = Join-Path (Join-Path $StateDir $backupFolderName) $stamp
    $manifestPath = Join-Path $StateDir $manifestName
    $oldManifest = Read-Manifest $manifestPath
    $newManifest = @{}
    $summary = New-SyncSummary

    $sourceRels = Get-SourceFiles $sourceRoot
    foreach ($rel in $sourceRels) {
        $sourcePath = Get-LocalPath $sourceRoot $rel
        $destPath = Get-LocalPath $ClaudeDir $rel
        $newManifest[$rel] = Sync-SourceFile $sourcePath $destPath $rel $oldManifest $backupRoot $summary
    }
    $pluginSynced = Sync-OpenCodePlugin (Get-PluginSourceRoot $UseClone) $ClaudeDir $backupRoot $oldManifest $newManifest $summary
    Remove-StaleFiles $ClaudeDir $oldManifest @($newManifest.Keys) $summary
    Write-Manifest $manifestPath $newManifest

    Merge-SettingsFile $sourceRoot $ClaudeDir $backupRoot $summary
    if ($pluginSynced) { Sync-OpenCodeLauncher $ClaudeDir $BinDir $backupRoot $summary }
    if ($UseClone) {
        Install-ScoopPackage @("jq", "python3") "jq" "The status line needs jq or python3"
        if ($pluginSynced) { Install-ScoopPackage @("sqlite3") "sqlite" "The worker stats need sqlite3" }
    }
    Show-SyncSummary $summary $backupRoot
}

# ============================================================================
# Entry point
# ============================================================================
$ClaudeDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ClaudeDir)
$StateDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($StateDir)
$BinDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($BinDir)
if ($PluginSourceDir) {
    $PluginSourceDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($PluginSourceDir)
}
$useClone = -not $PSBoundParameters.ContainsKey("SourceDir")
Invoke-AiSync -UseClone $useClone
