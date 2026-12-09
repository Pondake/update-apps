<div align="center">

# Update-Apps

**One list for all your Windows updates.**

winget and Chocolatey side by side: pick what to update, skip the rest.

[![Latest release](https://img.shields.io/github/v/release/Pondake/update-apps?label=release&color=2ea043)](https://github.com/Pondake/update-apps/releases/latest)
[![License: MIT](https://img.shields.io/github/license/Pondake/update-apps?color=blue)](LICENSE)
![Windows 10 | 11](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4?logo=windows&logoColor=white)
[![Ko-fi](https://img.shields.io/badge/Ko--fi-support%20me-FF5E5B?logo=kofi&logoColor=white)](https://ko-fi.com/pondake)

[**Download Update-Apps.bat**](https://github.com/Pondake/update-apps/releases/latest/download/Update-Apps.bat)

</div>

---

## Why

winget and Chocolatey each have their own update command, and both often list
the same program. Update-Apps scans both, puts every update in one list sorted
by risk, and lets you choose. It also catches the problems that make updates
fail: duplicate entries, programs that are still open, and Ids that winget cut
off.

## What it looks like

```text
==============================================================================
  7 update(s) available
==============================================================================
  MAJOR: 1     minor: 3     patch: 3     unknown: 0
  Duplicates hidden: 1  (listed after install, [D] to view)

  #   [x]  Name                             Current         New             Type    Src
------------------------------------------------------------------------------
  1   [x]  AppControl 1.4                   1.4.0.415       2.0.0.1088      MAJOR   winget
  2   [x]  GitHub CLI                       2.103.3         2.106.1         minor   winget
  3   [x]  Notepad++ (64-bit x64)           8.9.8.1         8.10.0.1        minor   winget
  4   [x]  starship                         1.27.0          1.28.0          minor   winget
  5   [x]  Git                              2.56.0.2        2.56.1.2        patch   winget
  6   [ ]  Go Programming Language amd64 g. 1.27.3          1.27.4          patch   winget
  7   [x]  Obsidian                         1.15.0          1.15.1          patch   winget
------------------------------------------------------------------------------
  Selected: 6 of 7

  Toggle items by number:  3     2,5,7     4-9
  [A] select all   [S] safe only (minor+patch)   [P] patch only   [N] none   [D] duplicates
  [ENTER] install selected                       [Q] quit
```

## Features

- **One list, two package managers.** Scans `winget upgrade` and
  `choco outdated` and shows everything together.
- **Sorted by risk.** Each update is marked MAJOR, minor or patch. Presets
  select only the safe ones (`S`) or only patches (`P`).
- **Duplicates handled.** A program that both managers track is updated once.
  A second round can clean up the extra record.
- **Running programs detected.** Before installing, you see which selected
  programs are still open, and you can skip or close them.
- **Clear results.** Each update ends as updated, already up to date, needs a
  restart, or failed. Failures show the installer log and, for known causes,
  what to do next. A busy Windows Installer (error 1618) gets one retry.
- **No surprise pauses.** Clicking in the window does not freeze the script.
- **Tidy logs.** Every run writes a UTF-8 log to `%TEMP%`; only the last 10
  are kept.
- **Single file.** One `.bat`, nothing to install. It asks for administrator
  rights by itself.
- **Updates itself.** At start it checks the latest GitHub release and offers
  to replace itself with the new version.

## Quick start

1. [Download `Update-Apps.bat`](https://github.com/Pondake/update-apps/releases/latest/download/Update-Apps.bat).
2. Double-click it and accept the administrator prompt.
3. Pick what to update and press **Enter**.

Windows may warn about a file from the internet. Click **More info** >
**Run anyway**, or unblock it once:

```powershell
Unblock-File .\Update-Apps.bat
```

Tip: put a shortcut to the file on your desktop.

## Keys

| Key | Action |
| --- | --- |
| `3`, `2,5,7`, `4-9` | Toggle items by number or range |
| `A` | Select all |
| `S` | Safe only: minor and patch |
| `P` | Patch only |
| `N` | Select none |
| `D` | Show the hidden duplicates |
| `Enter` | Install the selected updates |
| `Q` | Quit without installing |

## How it works

<details>
<summary><b>Duplicates</b></summary>

The same program often shows up more than once:

| Case | Example | What happens |
| --- | --- | --- |
| winget sees a program that Chocolatey installed | `Git.Git` (winget) + `git` + `git.install` (choco) | The winget entry stays, the Chocolatey ones are hidden |
| Chocolatey packages that depend on each other | `python` > `python3` > `python314` | The top package stays (upgrading it upgrades the rest) |
| winget lists the same Id twice | per-user and machine-wide install | The first stays, the rest are reported |

Chocolatey packages are grouped by the dependencies in their `.nuspec`. A
group counts as the same program as a winget entry when:

1. Chocolatey's own record of the Uninstall entry it created
   (`.chocolatey\<id>.<version>\.registry`) has the name winget shows, or
2. the names match after dropping versions and punctuation
   (`Notepad++ (64-bit x64)` = `notepadplusplus`, `GitHub Desktop` =
   `github-desktop`), with equal versions when the winget name holds one, or
3. the Chocolatey id matches part of the winget Id and the versions are equal.

After the updates, a second round lists the duplicates. For the
winget + Chocolatey case it can remove the Chocolatey records with
`choco uninstall <ids> --skip-powershell --skip-autouninstaller`. The program
itself stays installed, and from then on only winget updates it. Records that
another Chocolatey package depends on (for example `git`, needed by
`gitextensions`) are kept. Nothing is removed until you type `y`.

</details>

<details>
<summary><b>Running programs</b></summary>

Installers often fail while their program is open, for example Git with an
open Git Bash. Some installers also close the program themselves. Before
installing, the script looks for processes that run from the program's
folders (Windows Uninstall registry, Chocolatey's install record, and the
Store/MSIX package folder), or that carry the program's own name, such as
`claude.exe`. If it finds any, you choose:

- **Enter**: try anyway
- **S**: skip those programs
- **C**: close them first. The script asks each window to close, waits 3
  seconds, then ends what is left. Unsaved work in those programs is lost.

</details>

<details>
<summary><b>Cut-off Ids</b></summary>

winget shortens long values to fit the console and ends them with `…`. The
script widens the console buffer during the scan, and looks up any Id that is
still cut off with `winget list`. If that gives no single match, the entry is
skipped and the summary tells you to update it by hand.

</details>

<details>
<summary><b>Self-update</b></summary>

Each release has its version written into the `.bat` (`$AppVersion`). At
start the script asks the GitHub API for the latest release. If that is newer,
it asks `Update now? [Y/n]`, downloads the new `Update-Apps.bat` next to the
old one, and checks it: it must look like the script and match the SHA-256 in
the release notes. Then the launcher swaps the file in and starts it again.

A copy from a git checkout has version `dev` and skips the check. Without
internet the check is skipped too.

</details>

<details>
<summary><b>One file, two languages</b></summary>

`Update-Apps.bat` is a batch/PowerShell polyglot. Lines that start with `;`
are the batch launcher: it asks for administrator rights, copies the
PowerShell part to a temp file and runs it. Everything else is PowerShell.

</details>

## Configuration

Open `Update-Apps.bat` in a text editor and change the settings near the top.

| Setting | Default | What it does |
| --- | --- | --- |
| `$Exclude` | `@()` | Packages to never touch. Substring match on name or id. |
| `$KeepLogs` | `10` | How many logs to keep in `%TEMP%`, this run included. |
| `$UpdateCheck` | `$true` | Check GitHub for a newer version at start. |
| `$UpdateRepo` | `Pondake/update-apps` | Repository to update from, for forks. |

A self-update replaces the whole file, so your own settings are reset. Note
them down, or set `$UpdateCheck = $false` if you keep a changed copy.

```powershell
$Exclude = @('Firefox', 'Oracle.JavaRuntimeEnvironment')
```

Pinned Chocolatey packages are always skipped.

## Requirements

- Windows 10 or 11 with Windows PowerShell 5.1 (built in)
- winget ([App Installer](https://apps.microsoft.com/detail/9NBLGGH4NNS1)),
  Chocolatey, or both

## Releases

Every change to the script on `main` publishes a new
[release](https://github.com/Pondake/update-apps/releases) automatically, with
the `.bat` attached and its SHA-256 in the notes. The download link above
always points to the newest one.

## Support

If Update-Apps saves you some time, you can buy me a coffee:

[![Support me on Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/pondake)

## License

[MIT](LICENSE)
