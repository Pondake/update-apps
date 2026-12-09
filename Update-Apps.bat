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
;powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" "%~f0"
;set "RC=%errorlevel%"
;del "%PS1%" >nul 2>&1
;rem Exit code 42: PowerShell downloaded a newer version next to this file.
;rem cmd.exe reads a .bat while running it, so the swap and restart run
;rem inside one block that is parsed in full before the file changes.
;if "%RC%"=="42" if exist "%~f0.new" (move /y "%~f0.new" "%~f0" >nul && start "" "%~f0" & exit /b)
;exit /b
# ============================================================
#  Update-Apps  -  interactive winget + Chocolatey updater
# ============================================================

$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

# Set by the release workflow; 'dev' in a git checkout.
$AppVersion = 'dev'
# Path of the .bat itself, passed in by the launcher.
$SelfPath = [string]$args[0]

# Check GitHub for a newer release at start. Set to $false to turn off.
$UpdateCheck = $true
$UpdateRepo  = 'Pondake/update-apps'
try { $Host.UI.RawUI.WindowTitle = 'Update-Apps' } catch {}

$LogFile = Join-Path $env:TEMP ("Update-Apps_{0}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))

# Logs to keep in %TEMP%, this run included. Older ones are deleted at start.
$KeepLogs = 10

function Remove-OldLogs {
    $old = @(Get-ChildItem -Path $env:TEMP -Filter 'Update-Apps_*.log' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^Update-Apps_\d{8}_\d{6}\.log$' -and $_.FullName -ne $LogFile } |
        Sort-Object LastWriteTime -Descending |
        Select-Object -Skip ([Math]::Max($KeepLogs - 1, 0)))
    foreach ($f in $old) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
}

# ------------------------------------------------------------
#  Self-update from GitHub releases
# ------------------------------------------------------------
# -1, 0 or 1 for tags like v2026.12.09.3.
function Compare-AppVersion($a, $b) {
    $x = Get-VerParts $a
    $y = Get-VerParts $b
    if (($null -eq $x) -or ($null -eq $y)) { return 0 }
    $n = [Math]::Max($x.Count, $y.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $p = 0; if ($i -lt $x.Count) { $p = $x[$i] }
        $q = 0; if ($i -lt $y.Count) { $q = $y[$i] }
        if ($p -lt $q) { return -1 }
        if ($p -gt $q) { return 1 }
    }
    return 0
}

function Get-LatestRelease {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
    $url = "https://api.github.com/repos/$UpdateRepo/releases/latest"
    $rel = Invoke-RestMethod -Uri $url -Headers @{ 'User-Agent' = 'Update-Apps'; 'Accept' = 'application/vnd.github+json' } -TimeoutSec 8 -ErrorAction Stop
    $asset = @($rel.assets | Where-Object { $_.name -eq 'Update-Apps.bat' }) | Select-Object -First 1
    if (-not $asset) { return $null }
    $sha = ''
    $m = [regex]::Match([string]$rel.body, '\b([0-9a-fA-F]{64})\b')
    if ($m.Success) { $sha = $m.Groups[1].Value.ToLower() }
    return [pscustomobject]@{ Tag = [string]$rel.tag_name; Url = [string]$asset.browser_download_url; Sha = $sha; Page = [string]$rel.html_url }
}

# Returns $true when a newer version is ready next to this file as
# "<name>.new"; the launcher then swaps it in and restarts.
function Invoke-SelfUpdate {
    if (-not $UpdateCheck) { return $false }
    if ($AppVersion -eq 'dev') {
        Write-Host '  version     : dev build (git checkout), update check skipped' -ForegroundColor DarkGray
        return $false
    }
    if (-not $SelfPath -or -not (Test-Path -LiteralPath $SelfPath)) { return $false }

    $rel = $null
    try { $rel = Get-LatestRelease } catch {
        Write-Host '  version     : could not reach GitHub, update check skipped' -ForegroundColor DarkGray
        Write-Log ("update check failed: {0}" -f $_.Exception.Message)
        return $false
    }
    if (-not $rel -or (Compare-AppVersion $AppVersion $rel.Tag) -ge 0) {
        Write-Host ("  version     : {0} (latest)" -f $AppVersion) -ForegroundColor Green
        return $false
    }

    Write-Host ("  version     : {0}, new version {1} available" -f $AppVersion, $rel.Tag) -ForegroundColor Yellow
    Write-Host ("                {0}" -f $rel.Page) -ForegroundColor DarkGray
    $in = ([string](Read-Host '  Update now? [Y/n]')).Trim()
    if ($in -match '^[Nn]') { return $false }

    $new = $SelfPath + '.new'
    try {
        Invoke-WebRequest -Uri $rel.Url -OutFile $new -UseBasicParsing -Headers @{ 'User-Agent' = 'Update-Apps' } -TimeoutSec 60 -ErrorAction Stop
        $bytes = [IO.File]::ReadAllBytes($new)
        $text  = [Text.Encoding]::ASCII.GetString($bytes)
        if ($bytes.Length -lt 10000 -or -not $text.StartsWith(';@echo off') -or $text -notmatch "\`$AppVersion = '") {
            throw 'the download does not look like Update-Apps.bat'
        }
        if ($rel.Sha) {
            $sha = (Get-FileHash -LiteralPath $new -Algorithm SHA256).Hash.ToLower()
            if ($sha -ne $rel.Sha) { throw 'SHA-256 does not match the release notes' }
        }
    } catch {
        Remove-Item -LiteralPath $new -Force -ErrorAction SilentlyContinue
        Write-Host ("  Update failed: {0}. Continuing with {1}." -f $_.Exception.Message, $AppVersion) -ForegroundColor Red
        Write-Log ("self-update failed: {0}" -f $_.Exception.Message)
        Start-Sleep -Seconds 2
        return $false
    }
    Write-Log ("self-update {0} -> {1}" -f $AppVersion, $rel.Tag)
    Write-Host ("  Downloaded {0}. Restarting..." -f $rel.Tag) -ForegroundColor Green
    Start-Sleep -Seconds 1
    return $true
}

# Packages you never want touched. Substring match on name or id.
# Example: $Exclude = @('Firefox','Oracle.JavaRuntimeEnvironment')
$Exclude = @()

# QuickEdit mode pauses the whole script as soon as you click or select
# text in the window ("Select" in the title) until a key is pressed.
# Turn it off for this console window only; the default stays as is.
function Disable-QuickEdit {
    try {
        Add-Type -Namespace UpdateApps -Name ConsoleMode -ErrorAction Stop -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true)] public static extern IntPtr GetStdHandle(int nStdHandle);
[DllImport("kernel32.dll", SetLastError = true)] public static extern bool GetConsoleMode(IntPtr hConsole, out uint mode);
[DllImport("kernel32.dll", SetLastError = true)] public static extern bool SetConsoleMode(IntPtr hConsole, uint mode);
'@
        $h = [UpdateApps.ConsoleMode]::GetStdHandle(-10)   # STD_INPUT_HANDLE
        [uint32]$mode = 0
        if (-not [UpdateApps.ConsoleMode]::GetConsoleMode($h, [ref]$mode)) { return }
        $new = $mode
        if ($new -band 0x40) { $new = $new - 0x40 }         # ENABLE_QUICK_EDIT_MODE off
        $new = $new -bor 0x80                                # ENABLE_EXTENDED_FLAGS on
        [void][UpdateApps.ConsoleMode]::SetConsoleMode($h, [uint32]$new)
    } catch {}
}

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
    # [decimal], not [int]: build numbers or date stamps can pass 2^31.
    $out = @()
    foreach ($p in $m.Value.Split('.')) {
        if ($p.Length -gt 28) { return $null }
        $out += [decimal]$p
    }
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
$Ellipsis = [string][char]0x2026

# Parses a winget table (upgrade or list) by the column positions of
# its header line. Returns rows with Name, Id, Version, Available.
function Read-WingetTable($raw) {
    $rows = @()
    $lines = @()
    foreach ($l in ($raw -split "`r?`n")) {
        $c = ([string]$l) -replace "[`b`r]", ''
        if ($c.Trim().Length -le 2 -and $c -match '^[\s\-\\/|]*$') { continue }
        $lines += $c
    }

    $hi = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^Name\s+Id\s+Version') { $hi = $i; break }
    }
    if ($hi -lt 0) { return $rows }

    $h    = $lines[$hi]
    $iId  = $h.IndexOf('Id')
    $iVer = $h.IndexOf('Version')
    $iAv  = $h.IndexOf('Available')
    $iSrc = $h.IndexOf('Source')
    if ($iSrc -lt 0) { $iSrc = $h.Length }
    $iVerEnd = $iSrc; if ($iAv -ge 0) { $iVerEnd = $iAv }

    for ($i = $hi + 1; $i -lt $lines.Count; $i++) {
        $l = $lines[$i]
        if ($l -match '^-{3,}') { continue }
        if ([string]::IsNullOrWhiteSpace($l)) { break }
        if ($l.Length -le $iVer) { continue }

        $new = ''
        if ($iAv -ge 0 -and $l.Length -gt $iAv) {
            $new = $l.Substring($iAv, [Math]::Min($iSrc - $iAv, $l.Length - $iAv)).Trim()
        }
        $id  = $l.Substring($iId, [Math]::Min($iVer - $iId, $l.Length - $iId)).Trim()
        $ver = $l.Substring($iVer, [Math]::Min($iVerEnd - $iVer, $l.Length - $iVer)).Trim()
        # Ids never contain spaces. This drops footer text such as
        # "1 package(s) have pins that prevent upgrade..." that winget
        # sometimes prints right under the table.
        if (-not $id -or -not $ver -or $id -match '\s') { continue }
        $rows += [pscustomobject]@{
            Name      = $l.Substring(0, $iId).Trim()
            Id        = $id
            Version   = $ver
            Available = $new
        }
    }
    return $rows
}

# winget cuts long values to fit the console and ends them with an
# ellipsis. Look the full Id up with "winget list"; $null if not found.
function Resolve-WingetId($id) {
    $prefix = $id.Substring(0, $id.IndexOf($Ellipsis)).TrimEnd('.')
    if ($prefix.Length -lt 3) { return $null }
    $raw = ''
    try { $raw = (& winget list --id $prefix --accept-source-agreements --disable-interactivity 2>&1 | Out-String) } catch { return $null }
    $hits = @(Read-WingetTable $raw | Where-Object {
        $_.Id.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) -and -not $_.Id.Contains($Ellipsis)
    })
    if ($hits.Count -eq 1) { return $hits[0].Id }
    return $null
}

function Get-WingetUpgrades {
    $list = @()
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { return $list }

    # A wide console buffer makes winget cut fewer columns.
    $ui = $Host.UI.RawUI
    $oldSize = $null
    try {
        $oldSize = $ui.BufferSize
        if ($oldSize.Width -lt 400) { $ui.BufferSize = New-Object Management.Automation.Host.Size(400, $oldSize.Height) }
    } catch { $oldSize = $null }

    $raw = ''
    try { $raw = (& winget upgrade --include-unknown --accept-source-agreements 2>&1 | Out-String) }
    catch {}
    Write-Log "--- winget upgrade raw ---"
    Write-Log $raw

    foreach ($r in (Read-WingetTable $raw)) {
        $name = $r.Name; $id = $r.Id; $cur = $r.Version; $new = $r.Available
        if (-not $id -or -not $new) { continue }

        $note = ''
        if ($id.Contains($Ellipsis)) {
            $full = Resolve-WingetId $id
            if ($full) { $id = $full } else { $note = 'Id cut off by winget' }
        }
        if (Test-Excluded $name $id) { continue }

        $list += [pscustomobject]@{
            Mgr       = 'winget'
            Name      = $name
            Id        = $id
            Current   = $cur
            Available = $new
            Kind      = (Get-Kind $cur $new)
            Selected  = (-not $note)
            Note      = $note
        }
    }

    if ($oldSize) { try { $ui.BufferSize = $oldSize } catch {} }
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
            Note      = ''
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
$ChocoRoot = $env:ChocolateyInstall
if (-not $ChocoRoot) { $ChocoRoot = Join-Path $env:ProgramData 'chocolatey' }
$script:ChocoDepCache  = $null
$script:ChocoSnapCache = @{}

function Get-ChocoBase($id) {
    return (([string]$id).ToLower() -replace '\.(install|portable|app|commandline)$', '')
}

# Lower-case name without versions, "(64-bit)" and punctuation, so
# "Notepad++ (64-bit x64)" and "notepadplusplus" compare equal.
function Get-NormName($s) {
    $t = ([string]$s).ToLower() -replace '\(.*?\)', ' '
    $t = $t -replace '\bv?\d+(\.\d+)+\S*', ' '
    $t = $t -replace '\+\+', 'plusplus'
    return ($t -replace '[^a-z0-9]', '')
}

function Test-HasVersion($s) {
    return ((([string]$s) -replace '\(.*?\)', '') -match '\d+\.\d+')
}

# Installed Chocolatey packages and the ids they depend on, from the
# .nuspec files in the lib folder. Keys and values are lower-case.
function Get-ChocoDepMap {
    if ($null -ne $script:ChocoDepCache) { return $script:ChocoDepCache }
    $map = @{}
    foreach ($d in @(Get-ChildItem -Path (Join-Path $ChocoRoot 'lib') -Directory -ErrorAction SilentlyContinue)) {
        $deps = @()
        $nus = Join-Path $d.FullName ($d.Name + '.nuspec')
        if (Test-Path -LiteralPath $nus) {
            try {
                $x = New-Object System.Xml.XmlDocument
                $x.Load($nus)
                $deps = @($x.GetElementsByTagName('dependency') | ForEach-Object { ([string]$_.GetAttribute('id')).ToLower() } | Where-Object { $_ })
            } catch {}
        }
        $map[$d.Name.ToLower()] = $deps
    }
    $script:ChocoDepCache = $map
    return $map
}

# Chocolatey records which Uninstall entries a package created in
# .chocolatey\<id>.<version>\.registry. Returns their names and folders.
function Get-ChocoSnapshot($id, $version) {
    $k = ("{0}|{1}" -f $id, $version).ToLower()
    if ($script:ChocoSnapCache.ContainsKey($k)) { return $script:ChocoSnapCache[$k] }
    $out = @()
    $f = Join-Path $ChocoRoot (".chocolatey\{0}.{1}\.registry" -f $id, $version)
    if (Test-Path -LiteralPath $f) {
        try {
            $x = New-Object System.Xml.XmlDocument
            $x.Load($f)
            foreach ($key in @($x.GetElementsByTagName('key'))) {
                $dir = ''
                $loc = $key.SelectSingleNode('InstallLocation')
                if ($loc) { $dir = ([string]$loc.InnerText).Trim('"', ' ').TrimEnd('\') }
                $out += [pscustomobject]@{ Name = [string]$key.GetAttribute('displayName'); Dir = $dir }
            }
        } catch {}
    }
    $script:ChocoSnapCache[$k] = $out
    return $out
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

# Chocolatey packages that belong together: a meta package and what it
# depends on (git + git.install, python + python3 + python314). Returns
# lists of items; the first item of each list is the one others need.
function Get-ChocoGroups($choco) {
    $deps = Get-ChocoDepMap
    $byId = @{}
    foreach ($c in $choco) { $byId[$c.Id.ToLower()] = $c }
    $grp = @{}
    foreach ($id in $byId.Keys) { $grp[$id] = $id }

    $changed = $true
    while ($changed) {
        $changed = $false
        foreach ($a in @($byId.Keys)) {
            $links = @($deps[$a]) + @(Get-ChocoBase $a)
            foreach ($b in $links) {
                if (-not $b -or $b -eq $a -or -not $byId.ContainsKey($b)) { continue }
                $ga = $grp[$a]; $gb = $grp[$b]
                if ($ga -eq $gb) { continue }
                foreach ($k in @($grp.Keys)) { if ($grp[$k] -eq $gb) { $grp[$k] = $ga } }
                $changed = $true
            }
        }
    }

    $lists = @()
    foreach ($g in ($byId.Keys | Group-Object { $grp[$_] })) {
        $ids = @($g.Group)
        $needed = @()
        foreach ($i in $ids) { $needed += @($deps[$i] | Where-Object { $ids -contains $_ }) }
        $roots = @($ids | Where-Object { $needed -notcontains $_ } | Sort-Object Length)
        $order = @($roots) + @($ids | Where-Object { $roots -notcontains $_ } | Sort-Object Length)
        $lists += ,@($order | ForEach-Object { $byId[$_] })
    }
    return ,$lists
}

# 2 = Chocolatey recorded the same Uninstall entry winget shows,
# 1 = same name (and same version when the name holds one), 0 = no.
function Get-MatchScore($w, $group) {
    $wName = ([string]$w.Name).ToLower()
    foreach ($c in $group) {
        foreach ($s in (Get-ChocoSnapshot $c.Id $c.Current)) {
            if ($s.Name -and $s.Name.ToLower() -eq $wName) { return 2 }
        }
    }
    $norms = @($group | ForEach-Object { Get-NormName (Get-ChocoBase $_.Id) } | Where-Object { $_.Length -ge 2 })
    $sameVer = $false
    foreach ($c in $group) { if (Test-SameVersion $c.Current $w.Current) { $sameVer = $true } }

    $wn = Get-NormName $w.Name
    if ($wn -and ($norms -contains $wn) -and ($sameVer -or -not (Test-HasVersion $w.Name))) { return 1 }

    $parts = @($w.Id.Split('.') | ForEach-Object { Get-NormName $_ })
    foreach ($n in $norms) { if (($parts -contains $n) -and $sameVer) { return 1 } }
    return 0
}

function Split-Duplicates($items) {
    $winget = @($items | Where-Object { $_.Mgr -eq 'winget' })
    $choco  = @($items | Where-Object { $_.Mgr -eq 'choco' })
    $keep = @(); $groups = @()

    # winget Id listed twice: keep the first.
    $wKeep = @()
    foreach ($g in ($winget | Group-Object { $_.Id.ToLower() })) {
        $wKeep += $g.Group[0]
        if ($g.Count -gt 1) {
            $groups += [pscustomobject]@{ Type = 'winget-twice'; Keep = $g.Group[0]; Extra = @($g.Group | Select-Object -Skip 1); Blocker = '' }
        }
    }

    # Attach each Chocolatey group to the winget entry it matches best.
    $cGroups = Get-ChocoGroups $choco
    $claimed = @{}
    $attached = @{}
    foreach ($level in 2, 1) {
        for ($i = 0; $i -lt $cGroups.Count; $i++) {
            if ($attached.ContainsKey($i)) { continue }
            foreach ($w in $wKeep) {
                if ($claimed.ContainsKey($w.Id)) { continue }
                if ((Get-MatchScore $w $cGroups[$i]) -eq $level) { $claimed[$w.Id] = $i; $attached[$i] = $w; break }
            }
        }
    }

    foreach ($w in $wKeep) {
        $keep += $w
        if ($claimed.ContainsKey($w.Id)) {
            $groups += [pscustomobject]@{ Type = 'cross'; Keep = $w; Extra = @($cGroups[$claimed[$w.Id]]); Blocker = '' }
        }
    }
    for ($i = 0; $i -lt $cGroups.Count; $i++) {
        if ($attached.ContainsKey($i)) { continue }
        $g = @($cGroups[$i])
        $keep += $g[0]
        if ($g.Count -gt 1) {
            $groups += [pscustomobject]@{ Type = 'choco-meta'; Keep = $g[0]; Extra = @($g | Select-Object -Skip 1); Blocker = '' }
        }
    }

    # A Chocolatey record that another installed package depends on
    # cannot be removed (gitextensions needs git, for example).
    $deps = Get-ChocoDepMap
    foreach ($g in ($groups | Where-Object { $_.Type -eq 'cross' })) {
        $ids = @($g.Extra | ForEach-Object { $_.Id.ToLower() })
        $users = @()
        foreach ($k in $deps.Keys) {
            if ($ids -contains $k) { continue }
            foreach ($d in $deps[$k]) { if ($ids -contains $d) { $users += $k } }
        }
        $g.Blocker = (@($users | Sort-Object -Unique) -join ', ')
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
        if ($g.Blocker) {
            Write-Host ("        kept: Chocolatey package {0} depends on it" -f $g.Blocker) -ForegroundColor DarkGray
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
    for ($i = 0; $i -lt $groups.Count; $i++) {
        if ($groups[$i].Type -eq 'cross' -and -not $groups[$i].Blocker) { $fixable += ($i + 1) }
    }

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

    $sets = @($pick | ForEach-Object { ,@($groups[$_ - 1].Extra | Where-Object { $_.Mgr -eq 'choco' }) })

    Write-Host ''
    Write-Host '  This removes these Chocolatey records (program files are not touched):' -ForegroundColor Yellow
    foreach ($s in $sets) { Write-Host ("   - {0}" -f (($s | ForEach-Object { $_.Id }) -join ', ')) -ForegroundColor Yellow }
    $ok = ([string](Read-Host '  Continue? [y/N]')).Trim()
    if ($ok -notmatch '^[Yy]') { Write-Host '  Skipped.' -ForegroundColor DarkGray; return }

    Write-Host '  Chocolatey may wait 20 seconds on "uninstall ... as well?". That is expected.' -ForegroundColor DarkGray

    for ($si = 0; $si -lt $sets.Count; $si++) {
        $s = $sets[$si]
        $keepItem = $groups[$pick[$si] - 1].Keep
        $before = @(Get-InstallDirs $keepItem)

        # One package per command, the package that needs the others first.
        # No -x (--force-dependencies): it can also remove dependencies
        # outside this set, and it is not clear that --skip-powershell
        # applies to them. Removing package by package is predictable.
        foreach ($t in $s) {
            $argList = @('uninstall', $t.Id, '-y', '--skip-powershell', '--skip-autouninstaller', '--skip-hooks')
            Write-Log ("=== choco record removal {0} ===" -f $t.Id)
            $r = Invoke-Logged 'choco' $argList
            if ($r.Code -eq 0) { Write-Host ("  OK      {0}" -f $t.Id) -ForegroundColor Green }
            else { Write-Host ("  FAILED  {0}   (exit code {1})" -f $t.Id, $r.Code) -ForegroundColor Red }
        }

        # Safety net: the program must still be there. Stop if it is not.
        $script:ArpCache = $null
        $gone = @($before | Where-Object { -not (Test-Path -LiteralPath $_) })
        if ($before.Count -gt 0 -and $gone.Count -eq $before.Count) {
            Write-Host ''
            Write-Host ("  STOPPED: {0} is no longer installed after removing its Chocolatey record." -f $keepItem.Name) -ForegroundColor Red
            Write-Host ("  Reinstall it from a normal prompt: winget install --id {0}" -f $keepItem.Id) -ForegroundColor Red
            Write-Host '  Nothing else was removed.' -ForegroundColor Red
            Write-Log ("record removal stopped, {0} disappeared" -f $keepItem.Id)
            return
        }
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
        if ($it.Warn) {
            Write-Host ("{0}  ({1})" -f $it.Mgr, $it.Warn) -ForegroundColor Yellow
        } elseif ($it.Note) {
            Write-Host ("{0}  ({1}, skipped)" -f $it.Mgr, $it.Note) -ForegroundColor Yellow
        } else {
            Write-Host $it.Mgr -ForegroundColor DarkGray
        }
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
# Runs a package manager, shows its output and writes it to the log.
# One writer (Write-Log, UTF-8) keeps the log readable; Tee-Object in
# Windows PowerShell 5.1 would append UTF-16 to the same file.
function Invoke-Logged($exe, [string[]]$argList) {
    $lines = New-Object System.Collections.Generic.List[string]
    $global:LASTEXITCODE = 0
    & $exe @argList 2>&1 | ForEach-Object {
        $s = ([string]$_) -replace "[`b`r]", ''
        if ($s.Trim().Length -le 2 -and $s -match '^[\s\-\\/|]*$') { return }
        if ($s -match '[\u2588\u2592]') { return }
        Write-Host $s
        Write-Log $s
        $lines.Add($s)
    }
    return [pscustomobject]@{ Code = $LASTEXITCODE; Text = ($lines -join "`n") }
}

# ok | current | reboot | failed
function Get-Outcome($mgr, $code, $text) {
    if ($code -in 3010, 1641) { return 'reboot' }
    if ($mgr -eq 'winget') {
        # 0x8A15002B: no applicable update; 0x8A150109/0x8A15010A: reboot
        if ($code -eq -1978335189 -or $text -match 'No (available|applicable) upgrade found|No newer package versions') { return 'current' }
        if ($code -in -1978334967, -1978334966) { return 'reboot' }
    } else {
        if ($text -match 'upgraded 0/\d+ packages' -and $text -match 'is the latest version available') { return 'current' }
    }
    if ($null -eq $code -or $code -eq 0) {
        if ($text -match 'restart (your|the) (PC|computer)|reboot is required') { return 'reboot' }
        return 'ok'
    }
    return 'failed'
}

# Short advice for failures that have a known cause.
function Get-FailHint($id, $text) {
    if ($text -match 'install technology is different') { return 'Installed with another installer type. Uninstall it, then install the new version.' }
    if ($text -match 'cannot be run from an administrator context') { return ("Needs a normal, non-admin prompt: winget upgrade --id {0}" -f $id) }
    if ($text -match 'hash does not match|hashes do not match|did not meet .* checksum') { return 'Download did not match its checksum. Try again later.' }
    if ($text -match 'Another installation is already in progress') { return 'Another installer was busy. Run again later.' }
    if ($text -match 'exit code: 1603') { return 'The installer itself failed (1603). Its log has the details.' }
    if ($text -match 'Uninstall failed') { return 'The old version could not be removed first.' }
    if ($text -match 'depends on it') { return 'Another Chocolatey package depends on it.' }
    return ''
}

# ------------------------------------------------------------
#  Running programs
#  Installers often fail when the program is still open (Git with an
#  open Git Bash, for example). Find the install folder in the
#  Uninstall registry and look for processes running from it.
# ------------------------------------------------------------
$script:ArpCache  = $null
$script:AppxCache = $null

function Get-ArpEntries {
    if ($null -eq $script:ArpCache) {
        $script:ArpCache = @(Get-ItemProperty @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        ) -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName })
    }
    return $script:ArpCache
}

# MSIX/Store apps have no Uninstall entry; their files live under
# WindowsApps. Claude, for example, is installed that way.
function Get-AppxEntries {
    if ($null -eq $script:AppxCache) {
        $script:AppxCache = @()
        try { $script:AppxCache = @(Get-AppxPackage -ErrorAction Stop | Where-Object { $_.InstallLocation -and -not $_.IsFramework }) } catch {}
    }
    return $script:AppxCache
}

function Test-UsableDir($dir) {
    if (-not $dir) { return $false }
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return $false }
    # Never treat a shared root as one program's folder.
    $roots = @($env:SystemDrive, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData,
               $env:windir, "$env:windir\System32", $env:LOCALAPPDATA, "$env:LOCALAPPDATA\Programs",
               $env:APPDATA, $env:USERPROFILE, "$env:ProgramFiles\WindowsApps") |
        Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') }
    return ($roots -notcontains $dir)
}

function Get-ArpDir($e) {
    $dir = [string]$e.InstallLocation
    if (-not $dir -and $e.DisplayIcon) {
        $icon = ([string]$e.DisplayIcon -replace ',\s*-?\d+$', '').Trim('"', ' ')
        if ($icon) { try { $dir = Split-Path $icon -Parent } catch {} }
    }
    if (-not $dir) { return $null }
    return $dir.Trim('"', ' ').TrimEnd('\')
}

# Names a program can go by: its display name, the Chocolatey id
# without suffix, the last part of the winget Id.
function Get-ItemNames($it, [switch]$NoIdPart) {
    $names = @()
    if ($it.Mgr -eq 'choco') {
        $names += Get-ChocoBase $it.Id
        foreach ($s in (Get-ChocoSnapshot $it.Id $it.Current)) { $names += $s.Name }
    } else {
        $names += $it.Name
        if (-not $NoIdPart) { $names += @($it.Id.Split('.'))[-1] }
    }
    return @($names | Where-Object { $_ } | ForEach-Object { $_.ToLower() } | Sort-Object -Unique)
}

# Every folder the program may run from.
function Get-InstallDirs($it) {
    $dirs  = @()
    $names = @(Get-ItemNames $it)
    $keys  = @($names | ForEach-Object { Get-NormName $_ } | Where-Object { $_.Length -ge 3 })

    if ($it.Mgr -eq 'choco') {
        foreach ($s in (Get-ChocoSnapshot $it.Id $it.Current)) { $dirs += $s.Dir }
    }
    foreach ($e in (Get-ArpEntries)) {
        $dn = ([string]$e.DisplayName).ToLower()
        $hit = $names -contains $dn
        if (-not $hit -and $it.Name -and $it.Name.Contains($Ellipsis)) {
            $hit = $dn.StartsWith($it.Name.Substring(0, $it.Name.IndexOf($Ellipsis)).ToLower())
        }
        if ($hit) { $dirs += Get-ArpDir $e }
    }
    foreach ($a in (Get-AppxEntries)) {
        $parts = @(([string]$a.Name).Split('.') | ForEach-Object { Get-NormName $_ })
        foreach ($k in $keys) { if ($parts -contains $k) { $dirs += ([string]$a.InstallLocation).TrimEnd('\'); break } }
    }
    return @($dirs | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') } |
        Sort-Object -Unique | Where-Object { Test-UsableDir $_ })
}

# Chocolatey runs a package's installer in this elevated session. For an
# app installed per user (inside the user profile, like Discord) that can
# break or remove the install: the discord package reported "No prior
# Discord installs found" and ran DiscordSetup.exe as admin, after which
# Discord was gone. winget refuses this case by itself, so only
# Chocolatey items are checked. They stay in the list but unselected.
function Set-UserScopeWarnings($items) {
    $deps = Get-ChocoDepMap
    $profileDir = ([string]$env:USERPROFILE).TrimEnd('\') + '\'
    foreach ($it in $items) {
        $it | Add-Member -NotePropertyName Warn -NotePropertyValue '' -Force
        if ($it.Mgr -ne 'choco' -or $profileDir -eq '\') { continue }

        $check = @($it)
        foreach ($d in @($deps[$it.Id.ToLower()])) {
            if ($d) { $check += [pscustomobject]@{ Mgr = 'choco'; Name = $d; Id = $d; Current = $it.Current } }
        }
        foreach ($c in $check) {
            $inProfile = @(Get-InstallDirs $c | Where-Object { $_.StartsWith($profileDir, [StringComparison]::OrdinalIgnoreCase) })
            if ($inProfile.Count -gt 0) {
                $it.Warn = 'per-user app, not selected'
                $it.Selected = $false
                Write-Log ("per-user app via choco: {0} ({1})" -f $it.Id, ($inProfile -join '; '))
                break
            }
        }
    }
}

function Get-BusyApps($todo) {
    # Process.Path is looked up again on every read and turns $null when
    # the process exits meanwhile, so read it once into a plain string.
    $procs = @()
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
        if ($p.Id -eq $PID) { continue }
        $path = $null
        try { $path = [string]$p.Path } catch {}
        if ($path) { $procs += [pscustomobject]@{ Proc = $p; Id = $p.Id; ProcessName = $p.ProcessName; FilePath = $path } }
    }
    $busy = @()
    foreach ($it in $todo) {
        $dirs = @(Get-InstallDirs $it)
        # Fallback: a process with the program's own name (claude.exe for
        # "claude"), for installs whose folder could not be found.
        $pn = @(Get-ItemNames $it -NoIdPart | ForEach-Object { ($_ -replace '\s*\(.*?\)', '' -replace '\s+v?\d+(\.\d+)+.*$', '').Trim() } |
            Where-Object { $_.Length -ge 3 })
        $hit = @($procs | Where-Object {
            $fp = $_.FilePath
            $inDir = $false
            foreach ($d in $dirs) { if ($fp.StartsWith($d + '\', [StringComparison]::OrdinalIgnoreCase)) { $inDir = $true; break } }
            $inDir -or ($pn -contains $_.ProcessName.ToLower())
        })
        if ($hit.Count -gt 0) { $busy += [pscustomobject]@{ Item = $it; Procs = $hit } }
    }
    return $busy
}

function Stop-BusyApps($busy) {
    $all = @($busy | ForEach-Object { $_.Procs } | ForEach-Object { $_.Proc })
    foreach ($p in $all) { try { [void]$p.CloseMainWindow() } catch {} }
    Start-Sleep -Seconds 3
    foreach ($p in $all) {
        try { $p.Refresh(); if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction Stop } } catch {}
    }
}

# Returns the items to install after the running-programs check.
function Confirm-NotBusy($todo) {
    $busy = @(Get-BusyApps $todo)
    if ($busy.Count -eq 0) { return $todo }

    Write-Head 'Some of these programs are running'
    foreach ($b in $busy) {
        $names = @($b.Procs | ForEach-Object { $_.ProcessName + '.exe' } | Sort-Object -Unique)
        Write-Host ("  {0,-32} {1}" -f $b.Item.Name, ($names -join ', ')) -ForegroundColor Yellow
    }
    Write-Host ''
    Write-Host '  Their installers may fail while they are open.' -ForegroundColor DarkGray
    Write-Host '  [ENTER] try anyway   [S] skip these   [C] close them first (unsaved work is lost)' -ForegroundColor DarkGray
    $in = ([string](Read-Host '  Your choice')).Trim()

    if ($in -match '^[Ss]$') {
        $skip = @($busy | ForEach-Object { $_.Item })
        return @($todo | Where-Object { $skip -notcontains $_ })
    }
    if ($in -match '^[Cc]$') {
        Stop-BusyApps $busy
        $left = @(Get-BusyApps @($busy | ForEach-Object { $_.Item }))
        foreach ($b in $left) { Write-Host ("  Still running: {0}" -f $b.Item.Name) -ForegroundColor Yellow }
    }
    return $todo
}

function Install-Selected($items) {
    $todo = @($items | Where-Object { $_.Selected -and -not $_.Note })
    $cut  = @($items | Where-Object { $_.Selected -and $_.Note })
    $todo = @(Confirm-NotBusy $todo)

    $res = @()
    $n = 0
    foreach ($it in $todo) {
        $n++
        Write-Host ''
        Write-Rule '-'
        Write-Host ("  [{0}/{1}]  {2}   {3}  ->  {4}" -f $n, $todo.Count, $it.Name, $it.Current, $it.Available) -ForegroundColor Cyan
        Write-Rule '-'
        Write-Log ("=== upgrading {0} {1} : {2} -> {3} ===" -f $it.Mgr, $it.Id, $it.Current, $it.Available)

        if ($it.Mgr -eq 'winget') {
            $cmd = @('upgrade', '--id', $it.Id, '--exact', '--silent', '--include-unknown',
                '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
        } else {
            $cmd = @('upgrade', $it.Id, '-y', '--no-progress')
        }
        $r = Invoke-Logged $it.Mgr $cmd
        $outcome = Get-Outcome $it.Mgr $r.Code $r.Text

        # MSI error 1618: another installer (often Windows Update or the
        # previous package finishing) holds the lock. Wait and retry once.
        if ($outcome -eq 'failed' -and $r.Text -match 'Another installation is already in progress|exit code: 1618') {
            Write-Host '  Another installer is busy. Retrying in 30 seconds...' -ForegroundColor Yellow
            Start-Sleep -Seconds 30
            $r = Invoke-Logged $it.Mgr $cmd
            $outcome = Get-Outcome $it.Mgr $r.Code $r.Text
        }
        $instLog = ''
        $m = [regex]::Match($r.Text, 'Installer log is available at:\s*(.+)')
        if ($m.Success) { $instLog = $m.Groups[1].Value.Trim() }
        elseif ($outcome -eq 'failed' -and $it.Mgr -eq 'choco') { $instLog = "$env:ProgramData\chocolatey\logs\chocolatey.log" }

        Write-Log ("=== result {0}: {1} (exit code {2}) ===" -f $it.Id, $outcome, $r.Code)
        $hint = ''
        if ($outcome -eq 'failed') { $hint = Get-FailHint $it.Id $r.Text }
        $res += [pscustomobject]@{ Item = $it; Outcome = $outcome; Code = $r.Code; InstLog = $instLog; Hint = $hint }

        switch ($outcome) {
            'ok'      { Write-Host ("  OK          {0}" -f $it.Name) -ForegroundColor Green }
            'current' { Write-Host ("  UP TO DATE  {0}   (already updated)" -f $it.Name) -ForegroundColor Green }
            'reboot'  { Write-Host ("  RESTART     {0}   (restart Windows to finish)" -f $it.Name) -ForegroundColor Yellow }
            'failed'  { Write-Host ("  FAILED      {0}   (exit code {1})" -f $it.Name, $r.Code) -ForegroundColor Red }
        }
    }

    $ok     = @($res | Where-Object { $_.Outcome -eq 'ok' })
    $cur    = @($res | Where-Object { $_.Outcome -eq 'current' })
    $reboot = @($res | Where-Object { $_.Outcome -eq 'reboot' })
    $fail   = @($res | Where-Object { $_.Outcome -eq 'failed' })

    Write-Head 'Finished'
    Write-Host ("  Updated: {0}     Already up to date: {1}     Needs restart: {2}     Failed: {3}" -f $ok.Count, $cur.Count, $reboot.Count, $fail.Count)
    if ($reboot.Count -gt 0) {
        Write-Host ''
        Write-Host '  Restart Windows to finish:' -ForegroundColor Yellow
        foreach ($f in $reboot) { Write-Host ("   - {0}" -f $f.Item.Name) -ForegroundColor Yellow }
    }
    if ($fail.Count -gt 0) {
        Write-Host ''
        Write-Host '  These need a manual look:' -ForegroundColor Yellow
        foreach ($f in $fail) {
            Write-Host ("   - {0}  ({1}, exit code {2})" -f $f.Item.Name, $f.Item.Id, $f.Code) -ForegroundColor Yellow
            if ($f.Hint) { Write-Host ("       {0}" -f $f.Hint) -ForegroundColor Gray }
            if ($f.InstLog) { Write-Host ("       log: {0}" -f $f.InstLog) -ForegroundColor DarkGray }
        }
    }
    $userSkip = @($items | Where-Object { $_.Warn -and -not $_.Selected })
    if ($userSkip.Count -gt 0) {
        Write-Host ''
        Write-Host '  Not updated, per-user apps (Chocolatey would run their installer as admin):' -ForegroundColor Yellow
        foreach ($u in $userSkip) { Write-Host ("   - {0}" -f $u.Name) -ForegroundColor Yellow }
        Write-Host '  These usually update themselves. Select them by number to update anyway.' -ForegroundColor DarkGray
    }
    if ($cut.Count -gt 0) {
        Write-Host ''
        Write-Host '  Skipped, winget cut off the Id (run "winget upgrade" by hand):' -ForegroundColor Yellow
        foreach ($c in $cut) { Write-Host ("   - {0}  ({1})" -f $c.Name, $c.Id) -ForegroundColor Yellow }
    }
    Write-Host ''
    Write-Host ("  Full log: {0}" -f $LogFile) -ForegroundColor DarkGray
}

# ------------------------------------------------------------
#  Main
# ------------------------------------------------------------
Disable-QuickEdit
Remove-OldLogs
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

if (Invoke-SelfUpdate) { exit 42 }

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
Set-UserScopeWarnings $items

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
    elseif ($in -match '^[Ss]$') { foreach ($i in $items) { $i.Selected = (-not $i.Warn) -and ($i.Kind -eq 'minor' -or $i.Kind -eq 'patch') } }
    elseif ($in -match '^[Pp]$') { foreach ($i in $items) { $i.Selected = (-not $i.Warn) -and ($i.Kind -eq 'patch') } }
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
