# Update-Apps

Single-file Windows updater for winget + Chocolatey. See README.md for
behaviour.

## Layout

- `Update-Apps.bat` is a batch/PowerShell polyglot. Lines starting with `;`
  are the batch launcher (self-elevate, extract, run). Every other line is
  PowerShell. Never start a PowerShell line with `;`: `findstr /v "^;"` drops it.
- Keep the `.bat` ASCII-only. PowerShell 5.1 reads the extracted temp script
  as ANSI, so write other characters as `[char]0x2026` or regex `…`.
- Keep the line `$AppVersion = 'dev'` exactly as is: the release workflow
  replaces it with the tag and fails if it is missing.
- The launcher swaps in `<file>.new` on exit code 42 inside one `( ... )`
  block. cmd.exe reads a running .bat from disk, so never move that swap
  out of a single parsed block.
- Keep CRLF line endings for the `.bat` (enforced in `.gitattributes`).

## Rules

- Target Windows PowerShell 5.1: no `??`, `?.`, ternary, `&&`/`||` or other
  PowerShell 7-only syntax.
- winget output is parsed by column position from the header line. Keep that
  parsing in `Read-WingetTable`; do not switch to `--output json` without
  checking the installed winget supports it.
- Run package managers through `Invoke-Logged`, never `Tee-Object` to the
  log: in PowerShell 5.1 that writes UTF-16 into a UTF-8 file.
- Version parts are `[decimal]`, not `[int]`: some versions pass 2^31.
- Removing a Chocolatey record: one package per `choco uninstall`, always
  with `--skip-powershell --skip-autouninstaller --skip-hooks`, and no
  `-x` / `--force-dependencies` (it can reach dependencies outside the set).
- The script runs elevated. A Chocolatey upgrade of a per-user app (installed
  in the user profile) runs that app's installer as admin and can remove it:
  the `discord` package did. Keep such items unselected by default
  (`Set-UserScopeWarnings`). winget refuses that case itself.
- Destructive steps (uninstall, removing records) always need an explicit
  `y` confirmation in the prompt.
- This repo is public. No personal data: no user names, machine
  names, local paths, emails or tokens in code, docs, logs or commits.

## Checking changes

There are no tests. Parse-check the PowerShell part:

```powershell
$src = (Get-Content Update-Apps.bat | ? { $_ -notmatch '^;' }) -join "`n"
$e = $null
[void][System.Management.Automation.Language.Parser]::ParseInput($src, [ref]$null, [ref]$e)
$e
```

For logic changes, dot-source the functions (everything above `#  Main`) and
feed them fake items, so nothing is installed.
