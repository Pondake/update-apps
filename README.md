# Update-Apps

One-click updater for Windows that combines **winget** and **Chocolatey** in a
single interactive list.

- Self-elevates to administrator.
- Scans `winget upgrade --include-unknown` and `choco outdated`.
- Shows every update with its type (MAJOR / minor / patch), sorted by risk.
- Lets you pick what to install: toggle by number or range, or use a preset
  (all, minor+patch only, patch only, none).
- Logs everything to `%TEMP%\Update-Apps_<timestamp>.log`.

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
