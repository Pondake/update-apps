# Update-Apps

One-click updater for Windows that combines **winget** and **Chocolatey** in a
single interactive list.

- Self-elevates to administrator.
- Scans `winget upgrade --include-unknown` and `choco outdated`.
- Shows every update with its type (MAJOR / minor / patch), sorted by risk.
- Lets you pick what to install: toggle by number or range, or use a preset
  (all, minor+patch only, patch only, none).
- Warns before installing when a selected program is still running, and
  offers to skip it or close it first.
- Reports each result as updated, already up to date, needs a Windows
  restart, or failed (with the path to the installer log).
- Logs everything to `%TEMP%\Update-Apps_<timestamp>.log` (UTF-8). Keeps
  the last 10 logs and deletes older ones at start (`$KeepLogs`).

## Duplicates

The same program often shows up more than once:

| Case | Example | What the script does |
| --- | --- | --- |
| winget sees a program that Chocolatey installed | `Git.Git` (winget) + `git.install` (choco) | Keeps the winget entry, hides the Chocolatey one |
| Chocolatey meta package + its dependency | `starship` + `starship.install` | Keeps the meta package (upgrading it upgrades the dependency) |
| winget lists the same Id twice | per-user and machine-wide install | Keeps the first, reports the rest |

A winget entry and a Chocolatey package count as the same program when the
Chocolatey id (without `.install` / `.portable` / ...) matches a part of the
winget id or its name, **and** the installed versions are equal.

Only one entry per program is offered for update. After the update round the
script lists the duplicates and offers a second round: for the
winget + Chocolatey case it can drop the Chocolatey record
(`choco uninstall <id> --skip-powershell --skip-autouninstaller`). The program
files stay; from then on only winget updates the program. Nothing is removed
without a `y` confirmation.

Press `D` in the main list to view the duplicates before installing.

## Running programs

Installers often fail while their program is open (Git with an open Git Bash,
for example). Before installing, the script looks up each program's install
folder in the Windows Uninstall registry and checks for processes running from
it. If it finds any, you choose: try anyway, skip those programs, or close
them first. Closing asks each window to close, waits 3 seconds, then ends
what is left, so unsaved work in those programs is lost.

## Cut-off Ids

winget shortens long values to fit the console and ends them with `…`. The
script widens the console buffer during the scan and looks up any Id that is
still cut off with `winget list`. If that gives no single match, the entry is
marked and skipped, and the summary tells you to update it by hand.

## Download

Get the latest `Update-Apps.bat` from the
[latest release](../../releases/latest), or directly:
<https://github.com/Pondake/update-apps/releases/latest/download/Update-Apps.bat>

Every change to the script on `main` publishes a new release automatically.

Windows may warn about a file downloaded from the internet. Right-click the
file, choose Properties and tick **Unblock**, or run
`Unblock-File .\Update-Apps.bat` in PowerShell.

## Usage

Double-click `Update-Apps.bat`, or put a shortcut to it on your desktop.

The `.bat` file is a polyglot: the lines starting with `;` are the batch
launcher, everything else is PowerShell. The launcher copies the PowerShell
part to a temp file and runs it.

## Excluding packages

Edit `$Exclude` near the top of the PowerShell part. Matching is a substring
match on name or id:

```powershell
$Exclude = @('Firefox', 'Oracle.JavaRuntimeEnvironment')
```

Pinned Chocolatey packages are skipped automatically.

## Requirements

- Windows 10/11 with Windows PowerShell 5.1
- winget (App Installer) and/or Chocolatey
