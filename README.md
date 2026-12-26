# Dots-Windows

My personal dotfiles for windows.

---

## Quick Start (One-Liner Install)

Open **PowerShell** and run:

```powershell
irm https://raw.githubusercontent.com/AzPepoze/dots-windows/main/scripts/bootstrap.ps1 | iex
```

### What this does automatically:

1. Detects **Git** (downloads and runs the official Git for Windows installer if missing).
2. Clones the repository directly to **`C:\dots-windows`**.
3. Auto-installs **Scoop** if missing.
4. Launches the interactive **Dots-Windows Main Menu**.

> [!IMPORTANT]
> Installed at **`C:\dots-windows`**. Always run your commands and updates from this folder.

---

## Manual Installation

If you prefer to clone manually:

1. **Clone directly to `C:\dots-windows`:**

     ```powershell
     git clone https://github.com/AzPepoze/dots-windows.git C:\dots-windows
     cd C:\dots-windows
     ```

2. **Launch the Main Menu:**
     - **From PowerShell / Windows Terminal:**
          ```powershell
          cd C:\dots-windows
          .\scripts\main.ps1
          ```
     - **From Command Prompt (CMD):**
          ```cmd
          cd /d C:\dots-windows
          main
          ```
     - **From File Explorer:**
       Open `C:\dots-windows` and double-click `main.cmd`

---

## Updating & Further Use

For any future maintenance, navigate to `C:\dots-windows` and run:

- **PowerShell:**
     ```powershell
     cd C:\dots-windows
     .\scripts\update.ps1
     ```
- **Command Prompt (CMD):**
     ```cmd
     cd /d C:\dots-windows
     update
     ```

## AI Setup (Claude)

The **Sync AI Setup** menu entry copies your Claude rules, agents, output styles, skills and the OpenCode plugin from the Arch dots repo to `%USERPROFILE%\.claude`. It also runs during the config load.

- **Synced:** `CLAUDE.md`, `statusline.sh`, the `agents/`, `output-styles/` and `skills/` folders, the OpenCode plugin (`ai/opencode-plugin/` in the Arch repo, copied to `%USERPROFILE%\.claude\skills\opencode\`), and the Arch repo keys in `settings.json` (hooks, status line, plugins, model settings and similar).
- **OpenCode launcher:** the sync writes `%USERPROFILE%\.local\bin\opencode-workers` when it synced the plugin. Run `/opencode` in Claude Code to open the OpenCode pane.
- **Kept as it is:** your other `settings.json` keys (such as `model`, `theme` and `permissions`), your own skills, Windows-only entries, and `history.tsv` in the OpenCode plugin folder (the plugin writes it, so the sync never touches it).
- **Skipped:** the Linux-only skills `hyprland`, `quickshell`, `x11-ui-testing`, `evolution-data-server` and `linux-packaging`, the `hooks/` folder, and the settings hooks that run its scripts (they need Linux).
- **Edit in the Arch repo:** the source is `dots/base/home/claude/` in `https://github.com/AzPepoze/dots-arch-hyprland`. A local edit to a synced file is backed up and replaced by the next sync.
- **Backups:** `%LOCALAPPDATA%\dots-windows\ai-backups\<yyyyMMdd-HHmmss>\`. Each backup keeps the path of the file it came from.
- **Removed files:** a file removed from the Arch repo is deleted only if you did not edit it. An edited one is kept.

The sync needs Git and internet access. The status line needs `jq` or `python3`; the sync installs `jq` with Scoop when both are missing. The OpenCode worker stats need `sqlite3`; the sync installs the Scoop package `sqlite` when `sqlite3` is missing and the plugin was synced.

---

## Project Structure

```
C:\dots-windows/
├── .github/workflows/checks.yml      # CI: runs tests/run.ps1 on Windows (push and PR)
├── main.cmd                          # 1-line wrapper -> scripts/main.ps1
├── update.cmd                        # 1-line wrapper -> scripts/update.ps1
├── libs/
│   ├── tui/
│   │   └── tui.ps1                   # Shared TUI styling & interactive menus
│   └── blur_explorer/
│       ├── register.ps1              # Register ExplorerBlurMica DLL
│       └── uninstall.ps1             # Unregister ExplorerBlurMica DLL
├── scripts/
│   ├── bootstrap.ps1                 # Remote 1-liner installer (irm ... | iex)
│   ├── main.ps1                      # Interactive Main Menu
│   ├── update.ps1                    # Git pull + config reload
│   ├── run.ps1                       # Master setup orchestrator
│   ├── install.ps1                   # Interactive checkbox package installer
│   ├── load-config.ps1               # Syncs dotfiles, Terminal settings, wallpaper
│   ├── startup.ps1                   # Startup tasks & logon scheduled task
│   ├── sync-time.ps1                 # Dual-boot clock fix + automatic time sync
│   ├── sync-ai.ps1                   # Claude rules, agents, skills and settings from the Arch dots
│   ├── lib/
│   │   ├── backup.ps1                # Copy-WithBackup (keeps a .bak copy of replaced files)
│   │   ├── download.ps1              # Save-Download (curl.exe or Invoke-WebRequest)
│   │   ├── logon-task.ps1            # Register/Test/Unregister-LogonTask (scheduled tasks)
│   │   └── repo.ps1                  # Update-DotsRepo (git pull --ff-only)
│   └── set-wallpaper.ps1             # Wallpaper applicator (Win32 API)
├── utils/
│   └── add-vscode-context-menu.ps1   # VS Code context menu integration
├── tests/
│   └── run.ps1                       # Repo checks: syntax, downloads, backups, logon task
├── cursors/
│   └── apply-cursor.ps1              # Interactive cursor scheme picker
└── startup/
    ├── terminal.ahk                  # AutoHotkey startup shortcuts
    └── windows_workspace_shortcut.lnk
```

---

## Acknowledgements

- [ExplorerBlurMica](https://github.com/Maplespe/ExplorerBlurMica)
- [Chris Titus Tech Windows Utility](https://github.com/ChrisTitusTech/winutil)
- [Scoop Package Manager](https://scoop.sh/)
