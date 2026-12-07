;@echo off
;setlocal
;title Update-Apps
;rem ---------------------------------------------------------------
;rem  Update-Apps.bat - one-click updater for winget + Chocolatey
;rem  Self-elevates, shows what is available, lets you pick, updates.
;rem ---------------------------------------------------------------
;fltmc >nul 2>&1
;if errorlevel 1 (
;  echo Requesting administrator rights...
;  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs" >nul 2>&1
;  exit /b
;)
;set "PS1=%TEMP%\UpdateApps_%RANDOM%.ps1"
;findstr /v "^;" "%~f0" > "%PS1%"
;powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%"
;del "%PS1%" >nul 2>&1
;exit /b
# ============================================================
#  Update-Apps  -  interactive winget + Chocolatey updater
# ============================================================

$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
try { $Host.UI.RawUI.WindowTitle = 'Update-Apps' } catch {}

$LogFile = Join-Path $env:TEMP ("Update-Apps_{0}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))

# Packages you never want touched. Substring match on name or id.
# Example: $Exclude = @('Firefox','Oracle.JavaRuntimeEnvironment')
$Exclude = @()

function Write-Log($msg) { try { Add-Content -Path $LogFile -Value $msg -Encoding UTF8 } catch {} }

function Write-Rule($ch = '=') { Write-Host ($ch * 78) -ForegroundColor DarkGray }

function Write-Head($text) {
    Write-Host ''
    Write-Rule
    Write-Host ("  " + $text) -ForegroundColor Cyan
    Write-Rule
}

function Get-VerParts($v) {
    if (-not $v) { return $null }
    $m = [regex]::Match([string]$v, '\d+(\.\d+)*')
    if (-not $m.Success) { return $null }
    $out = @()
    foreach ($p in $m.Value.Split('.')) { $out += [int]$p }
    return $out
}

function Get-Kind($cur, $new) {
    $a = Get-VerParts $cur
    $b = Get-VerParts $new
    if (($null -eq $a) -or ($null -eq $b)) { return 'Unknown' }
    $n = [Math]::Max($a.Count, $b.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $x = 0; if ($i -lt $a.Count) { $x = $a[$i] }
        $y = 0; if ($i -lt $b.Count) { $y = $b[$i] }
        if ($x -ne $y) {
            if ($i -eq 0) { return 'MAJOR' }
            if ($i -eq 1) { return 'minor' }
            return 'patch'
        }
    }
    return 'patch'
}

function Get-KindColor($kind) {
    switch ($kind) {
        'MAJOR' { return 'Red' }
        'minor' { return 'Yellow' }
        'patch' { return 'Green' }
    }
    return 'DarkGray'
}

function Test-Excluded($name, $id) {
    foreach ($e in $Exclude) {
        if (-not $e) { continue }
        if ($name -and ($name -like "*$e*")) { return $true }
        if ($id   -and ($id   -like "*$e*")) { return $true }
    }
    return $false
}

# ------------------------------------------------------------
#  Scan: winget
# ------------------------------------------------------------
function Get-WingetUpgrades {
    $list = @()
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { return $list }

    $raw = ''
    try { $raw = (& winget upgrade --include-unknown --accept-source-agreements 2>&1 | Out-String) }
    catch { return $list }
    Write-Log "--- winget upgrade raw ---"
    Write-Log $raw

    $lines = @()
    foreach ($l in ($raw -split "`r?`n")) {
        $c = ([string]$l) -replace "[`b`r]", ''
        if ($c.Trim().Length -le 2 -and $c -match '^[\s\-\\/|]*$') { continue }
        $lines += $c
    }

    $hi = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^Name\s+Id\s+Version\s+Available') { $hi = $i; break }
    }
    if ($hi -lt 0) { return $list }

    $h    = $lines[$hi]
    $iId  = $h.IndexOf('Id')
    $iVer = $h.IndexOf('Version')
    $iAv  = $h.IndexOf('Available')
    $iSrc = $h.IndexOf('Source')
    if ($iSrc -lt 0) { $iSrc = $h.Length }
    if ($iId -lt 0 -or $iVer -lt 0 -or $iAv -lt 0) { return $list }

    for ($i = $hi + 1; $i -lt $lines.Count; $i++) {
        $l = $lines[$i]
        if ($l -match '^-{3,}') { continue }
        if ([string]::IsNullOrWhiteSpace($l)) { break }
        if ($l.Length -le $iAv) { continue }

        $name = $l.Substring(0, $iId).Trim()
        $id   = $l.Substring($iId, [Math]::Min($iVer - $iId, $l.Length - $iId)).Trim()
        $cur  = $l.Substring($iVer, [Math]::Min($iAv - $iVer, $l.Length - $iVer)).Trim()
        $new  = $l.Substring($iAv,  [Math]::Min($iSrc - $iAv, $l.Length - $iAv)).Trim()

        if (-not $id -or -not $new) { continue }
        if (Test-Excluded $name $id) { continue }

        $list += [pscustomobject]@{
            Mgr       = 'winget'
            Name      = $name
            Id        = $id
            Current   = $cur
            Available = $new
            Kind      = (Get-Kind $cur $new)
            Selected  = $true
        }
    }
    return $list
}

# ------------------------------------------------------------
#  Scan: chocolatey
# ------------------------------------------------------------
function Get-ChocoUpgrades {
    $list = @()
    if (-not (Get-Command choco -ErrorAction SilentlyContinue)) { return $list }

    $raw = ''
    try { $raw = (& choco outdated -r --limit-output 2>&1 | Out-String) } catch { return $list }
    Write-Log "--- choco outdated raw ---"
    Write-Log $raw

    foreach ($l in ($raw -split "`r?`n")) {
        $t = ([string]$l).Trim()
        if (-not $t -or ($t -notmatch '\|')) { continue }
        $p = $t.Split('|')
        if ($p.Count -lt 3) { continue }
        $name = $p[0].Trim(); $cur = $p[1].Trim(); $new = $p[2].Trim()
        $pinned = $false
        if ($p.Count -ge 4 -and $p[3].Trim() -eq 'true') { $pinned = $true }
        if (-not $name -or -not $new -or $pinned) { continue }
        if (Test-Excluded $name $name) { continue }

        $list += [pscustomobject]@{
            Mgr       = 'choco'
            Name      = $name
            Id        = $name
            Current   = $cur
            Available = $new
            Kind      = (Get-Kind $cur $new)
            Selected  = $true
        }
    }
    return $list
}

# ------------------------------------------------------------
#  Duplicates
#  One app can show up more than once: winget sees a program that
#  Chocolatey installed (same files, two managers), Chocolatey lists
#  a meta package next to its .install dependency, or winget lists
#  the same Id twice. Only one entry per app is updated; the rest
#  are reported for a second round.
# ------------------------------------------------------------
function Get-ChocoBase($id) {
    return (([string]$id).ToLower() -replace '\.(install|portable|app|commandline)$', '')
}

function Test-SameVersion($a, $b) {
    $x = Get-VerParts $a
    $y = Get-VerParts $b
    if (($null -eq $x) -or ($null -eq $y)) { return $false }
    $n = [Math]::Max($x.Count, $y.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $p = 0; if ($i -lt $x.Count) { $p = $x[$i] }
        $q = 0; if ($i -lt $y.Count) { $q = $y[$i] }
        if ($p -ne $q) { return $false }
    }
    return $true
}

function Split-Duplicates($items) {
    $winget = @($items | Where-Object { $_.Mgr -eq 'winget' })
    $choco  = @($items | Where-Object { $_.Mgr -eq 'choco' })

    foreach ($w in $winget) { $w | Add-Member -NotePropertyName Key -NotePropertyValue ('w:' + $w.Id.ToLower()) -Force }

    foreach ($g in ($choco | Group-Object { Get-ChocoBase $_.Id })) {
        $base = $g.Name
        $key  = 'c:' + $base
        foreach ($w in $winget) {
            $words = @($w.Id.ToLower().Split('.')) + @(([string]$w.Name).ToLower().Trim())
            if ($words -notcontains $base) { continue }
            $sameVer = $false
            foreach ($c in $g.Group) { if (Test-SameVersion $c.Current $w.Current) { $sameVer = $true } }
            if ($sameVer) { $key = $w.Key; break }
        }
        foreach ($c in $g.Group) { $c | Add-Member -NotePropertyName Key -NotePropertyValue $key -Force }
    }

    $keep = @(); $groups = @()
    foreach ($g in (@($winget + $choco) | Group-Object Key)) {
        if ($g.Count -eq 1) { $keep += $g.Group[0]; continue }

        $members = @($g.Group)
        $first = $members | Where-Object { $_.Mgr -eq 'winget' } | Select-Object -First 1
        if (-not $first) {
            $base  = Get-ChocoBase $members[0].Id
            $first = $members | Where-Object { $_.Id.ToLower() -eq $base } | Select-Object -First 1
        }
        if (-not $first) { $first = $members[0] }
        $extra = @($members | Where-Object { -not [object]::ReferenceEquals($_, $first) })

        $type = 'cross'
        if (@($members | Where-Object { $_.Mgr -eq 'winget' }).Count -eq 0) { $type = 'choco-meta' }
        elseif (@($members | Where-Object { $_.Mgr -eq 'choco' }).Count -eq 0) { $type = 'winget-twice' }

        $keep += $first
        $groups += [pscustomobject]@{ Type = $type; Keep = $first; Extra = $extra }
    }
    return [pscustomobject]@{ Items = $keep; Groups = $groups }
}

function Show-DuplicateList($groups) {
    for ($i = 0; $i -lt $groups.Count; $i++) {
        $g = $groups[$i]
        $label = switch ($g.Type) {
            'cross'        { 'winget + Chocolatey track the same program' }
            'choco-meta'   { 'Chocolatey meta package + its dependency (normal, no action needed)' }
            'winget-twice' { 'winget lists this Id more than once' }
        }
        Write-Host ("  {0,-4}{1}" -f ($i + 1), $g.Keep.Name) -NoNewline
        Write-Host ("   - {0}" -f $label) -ForegroundColor DarkGray
        Write-Host ("        keep   {0,-7}{1,-32} {2}" -f $g.Keep.Mgr, $g.Keep.Id, $g.Keep.Current) -ForegroundColor Green
        foreach ($e in $g.Extra) {
            Write-Host ("        extra  {0,-7}{1,-32} {2}" -f $e.Mgr, $e.Id, $e.Current) -ForegroundColor Yellow
        }
    }
}

function Invoke-DedupRound($groups) {
    if ($groups.Count -eq 0) { return }

    Write-Head ("Duplicates: {0} app(s) listed more than once" -f $groups.Count)
    Write-Host '  Only the "keep" entry was offered for update.' -ForegroundColor DarkGray
    Write-Host ''
    Show-DuplicateList $groups

    $fixable = @()
    for ($i = 0; $i -lt $groups.Count; $i++) { if ($groups[$i].Type -eq 'cross') { $fixable += ($i + 1) } }

    $twice = @($groups | Where-Object { $_.Type -eq 'winget-twice' })
    if ($twice.Count -gt 0) {
        Write-Host ''
        Write-Host '  "winget lists this Id more than once" usually means two installs' -ForegroundColor DarkGray
        Write-Host '  (per-user and machine-wide). Check with: winget list --id <Id>' -ForegroundColor DarkGray
        Write-Host '  and remove one under Settings > Apps.' -ForegroundColor DarkGray
    }

    if ($fixable.Count -eq 0) { return }

    Write-Host ''
    Write-Host '  For "winget + Chocolatey" apps you can drop the Chocolatey record.' -ForegroundColor Cyan
    Write-Host '  The program stays installed; from then on only winget updates it.' -ForegroundColor Cyan
    Write-Host ("  Fixable: {0}" -f ($fixable -join ', ')) -ForegroundColor Cyan
    Write-Host ''
    $in = ([string](Read-Host '  Numbers to fix (e.g. 1,3 or A for all), ENTER to skip')).Trim()
    if (-not $in) { Write-Host '  Skipped.' -ForegroundColor DarkGray; return }

    $pick = @()
    if ($in -match '^[Aa]$') { $pick = $fixable }
    else {
        foreach ($tok in ($in -split '[,\s]+')) {
            if ($tok -match '^\d+$' -and ($fixable -contains [int]$tok)) { $pick += [int]$tok }
        }
    }
    $pick = @($pick | Sort-Object -Unique)
    if ($pick.Count -eq 0) { Write-Host '  Nothing valid picked. Skipped.' -ForegroundColor Yellow; return }

    $todo = @()
    foreach ($n in $pick) {
        # Meta package first, then its .install/.portable dependency.
        $todo += @($groups[$n - 1].Extra | Where-Object { $_.Mgr -eq 'choco' } |
            Sort-Object @{ Expression = { if ($_.Id.ToLower() -eq (Get-ChocoBase $_.Id)) { 0 } else { 1 } } })
    }

    Write-Host ''
    Write-Host '  This removes these Chocolatey records (program files are not touched):' -ForegroundColor Yellow
    foreach ($t in $todo) { Write-Host ("   - {0}" -f $t.Id) -ForegroundColor Yellow }
    $ok = ([string](Read-Host '  Continue? [y/N]')).Trim()
    if ($ok -notmatch '^[Yy]') { Write-Host '  Skipped.' -ForegroundColor DarkGray; return }

    foreach ($t in $todo) {
        Write-Log ("=== choco record removal {0} ===" -f $t.Id)
        $global:LASTEXITCODE = 0
        & choco uninstall $t.Id -y --skip-powershell --skip-autouninstaller 2>&1 | Tee-Object -FilePath $LogFile -Append | Out-Host
        if ($LASTEXITCODE -eq 0) { Write-Host ("  OK      {0}" -f $t.Id) -ForegroundColor Green }
        else { Write-Host ("  FAILED  {0}   (exit code {1})" -f $t.Id, $LASTEXITCODE) -ForegroundColor Red }
    }
}

# ------------------------------------------------------------
#  Render
# ------------------------------------------------------------
function Show-Table($items) {
    Clear-Host
    $maj = @($items | Where-Object { $_.Kind -eq 'MAJOR' }).Count
    $min = @($items | Where-Object { $_.Kind -eq 'minor' }).Count
    $pat = @($items | Where-Object { $_.Kind -eq 'patch' }).Count
    $unk = @($items | Where-Object { $_.Kind -eq 'Unknown' }).Count
    $sel = @($items | Where-Object { $_.Selected }).Count

    Write-Head ("{0} update(s) available" -f $items.Count)
    Write-Host ("  MAJOR: {0}     minor: {1}     patch: {2}     unknown: {3}" -f $maj, $min, $pat, $unk)
    if ($Dupes.Count -gt 0) {
        Write-Host ("  Duplicates hidden: {0}  (listed after install, [D] to view)" -f $Dupes.Count) -ForegroundColor Yellow
    }
    Write-Host ''
    Write-Host ("  {0,-4}{1,-5}{2,-32} {3,-15} {4,-15} {5,-8}{6}" -f '#', '[x]', 'Name', 'Current', 'New', 'Type', 'Src') -ForegroundColor DarkGray
    Write-Rule '-'

    for ($i = 0; $i -lt $items.Count; $i++) {
        $it = $items[$i]
        $nm = $it.Name
        if (-not $nm) { $nm = $it.Id }
        if ($nm.Length -gt 32) { $nm = $nm.Substring(0, 31) + '.' }
        $box = '[ ]'
        if ($it.Selected) { $box = '[x]' }
        $boxColor = 'DarkGray'
        if ($it.Selected) { $boxColor = 'White' }
        $cur = $it.Current
        if (-not $cur) { $cur = '?' }
        if ($cur.Length -gt 15) { $cur = $cur.Substring(0, 14) + '.' }
        $new = $it.Available
        if ($new.Length -gt 15) { $new = $new.Substring(0, 14) + '.' }

        Write-Host ("  {0,-4}" -f ($i + 1)) -NoNewline
        Write-Host ("{0,-5}" -f $box) -NoNewline -ForegroundColor $boxColor
        Write-Host ("{0,-32} " -f $nm) -NoNewline
        Write-Host ("{0,-15} " -f $cur) -NoNewline -ForegroundColor DarkGray
        Write-Host ("{0,-15} " -f $new) -NoNewline -ForegroundColor Gray
        Write-Host ("{0,-8}" -f $it.Kind) -NoNewline -ForegroundColor (Get-KindColor $it.Kind)
        Write-Host $it.Mgr -ForegroundColor DarkGray
    }

    Write-Rule '-'
    Write-Host ("  Selected: {0} of {1}" -f $sel, $items.Count) -ForegroundColor Cyan
    Write-Host ''
    Write-Host '  Toggle items by number:  3     2,5,7     4-9' -ForegroundColor DarkGray
    Write-Host '  [A] select all   [S] safe only (minor+patch)   [P] patch only   [N] none   [D] duplicates' -ForegroundColor DarkGray
    Write-Host '  [ENTER] install selected                       [Q] quit' -ForegroundColor DarkGray
    Write-Host ''
}

function Switch-Selection($items, $token) {
    if ($token -match '^(\d+)\s*-\s*(\d+)$') {
        $a = [int]$Matches[1]; $b = [int]$Matches[2]
        if ($a -gt $b) { $t = $a; $a = $b; $b = $t }
        for ($n = $a; $n -le $b; $n++) {
            if ($n -ge 1 -and $n -le $items.Count) { $items[$n - 1].Selected = -not $items[$n - 1].Selected }
        }
    }
    elseif ($token -match '^\d+$') {
        $n = [int]$token
        if ($n -ge 1 -and $n -le $items.Count) { $items[$n - 1].Selected = -not $items[$n - 1].Selected }
    }
}

# ------------------------------------------------------------
#  Install
# ------------------------------------------------------------
function Install-Selected($items) {
    $todo = @($items | Where-Object { $_.Selected })
    $ok = @(); $fail = @()
    $n = 0
    foreach ($it in $todo) {
        $n++
        Write-Host ''
        Write-Rule '-'
        Write-Host ("  [{0}/{1}]  {2}   {3}  ->  {4}" -f $n, $todo.Count, $it.Name, $it.Current, $it.Available) -ForegroundColor Cyan
        Write-Rule '-'
        Write-Log ("=== upgrading {0} {1} : {2} -> {3} ===" -f $it.Mgr, $it.Id, $it.Current, $it.Available)

        $global:LASTEXITCODE = 0
        if ($it.Mgr -eq 'winget') {
            & winget upgrade --id $it.Id --exact --silent --include-unknown --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 | Tee-Object -FilePath $LogFile -Append | Out-Host
        } else {
            & choco upgrade $it.Id -y --no-progress 2>&1 | Tee-Object -FilePath $LogFile -Append | Out-Host
        }
        $code = $LASTEXITCODE

        if ($null -eq $code -or $code -eq 0) {
            $ok += $it
            Write-Host ("  OK      {0}" -f $it.Name) -ForegroundColor Green
        } else {
            $fail += $it
            Write-Host ("  FAILED  {0}   (exit code {1})" -f $it.Name, $code) -ForegroundColor Red
        }
    }

    Write-Head 'Finished'
    Write-Host ("  Updated: {0}     Failed: {1}" -f $ok.Count, $fail.Count)
    if ($fail.Count -gt 0) {
        Write-Host ''
        Write-Host '  These need a manual look:' -ForegroundColor Yellow
        foreach ($f in $fail) { Write-Host ("   - {0}  ({1})" -f $f.Name, $f.Id) -ForegroundColor Yellow }
    }
    Write-Host ''
    Write-Host ("  Full log: {0}" -f $LogFile) -ForegroundColor DarkGray
}

# ------------------------------------------------------------
#  Main
# ------------------------------------------------------------
Clear-Host
Write-Head 'Update-Apps   (running as administrator)'

$hasWinget = [bool](Get-Command winget -ErrorAction SilentlyContinue)
$hasChoco  = [bool](Get-Command choco  -ErrorAction SilentlyContinue)

$wTxt = 'not installed - skipped'; $wCol = 'DarkGray'
if ($hasWinget) { $wTxt = 'found'; $wCol = 'Green' }
$cTxt = 'not installed - skipped'; $cCol = 'DarkGray'
if ($hasChoco) { $cTxt = 'found'; $cCol = 'Green' }

Write-Host ("  winget      : {0}" -f $wTxt) -ForegroundColor $wCol
Write-Host ("  chocolatey  : {0}" -f $cTxt) -ForegroundColor $cCol

if (-not $hasWinget -and -not $hasChoco) {
    Write-Host ''
    Write-Host '  Neither winget nor Chocolatey is available on this machine.' -ForegroundColor Red
    Write-Host '  Install "App Installer" from the Microsoft Store to get winget.' -ForegroundColor Yellow
    Write-Host ''
    Read-Host '  Press ENTER to close'
    exit 1
}

Write-Host ''
Write-Host '  Checking for updates, this takes a moment...' -ForegroundColor Yellow

$items = @()
$items += Get-WingetUpgrades
$items += Get-ChocoUpgrades

$split = Split-Duplicates $items
$items = @($split.Items)
$Dupes = @($split.Groups)

$order = @{ 'MAJOR' = 0; 'minor' = 1; 'patch' = 2; 'Unknown' = 3 }
$items = @($items | Sort-Object @{ Expression = { $order[[string]$_.Kind] } }, Name)

if ($items.Count -eq 0) {
    Write-Head 'Everything is up to date'
    Write-Host '  No updates found. Nothing to do.' -ForegroundColor Green
    Write-Host ''
    Read-Host '  Press ENTER to close'
    exit 0
}

$run = $true
while ($run) {
    Show-Table $items
    $in = ([string](Read-Host '  Your choice')).Trim()

    if ($in -eq '') {
        if (@($items | Where-Object { $_.Selected }).Count -eq 0) {
            Write-Host '  Nothing is selected.' -ForegroundColor Yellow
            Start-Sleep -Milliseconds 1000
        } else {
            $run = $false
        }
    }
    elseif ($in -match '^[Qq]$') {
        Write-Host ''
        Write-Host '  Cancelled. No updates installed.' -ForegroundColor Yellow
        Invoke-DedupRound $Dupes
        Write-Host ''
        Read-Host '  Press ENTER to close'
        exit 0
    }
    elseif ($in -match '^[Dd]$') {
        Write-Head 'Duplicates'
        Show-DuplicateList $Dupes
        Write-Host ''
        Read-Host '  Press ENTER to go back'
    }
    elseif ($in -match '^[Aa]$') { foreach ($i in $items) { $i.Selected = $true } }
    elseif ($in -match '^[Nn]$') { foreach ($i in $items) { $i.Selected = $false } }
    elseif ($in -match '^[Ss]$') { foreach ($i in $items) { $i.Selected = ($i.Kind -eq 'minor' -or $i.Kind -eq 'patch') } }
    elseif ($in -match '^[Pp]$') { foreach ($i in $items) { $i.Selected = ($i.Kind -eq 'patch') } }
    else {
        foreach ($tok in ($in -split '[,\s]+')) {
            if ($tok) { Switch-Selection $items $tok }
        }
    }
}

Clear-Host
Write-Head 'Installing updates'
Install-Selected $items
Invoke-DedupRound $Dupes
Write-Host ''
Read-Host '  Press ENTER to close'
