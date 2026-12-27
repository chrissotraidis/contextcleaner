# Context Cleaner for Windows: tests that need no window and never touch your own data.
# Run with Windows PowerShell (every Windows has it) and, if installed, PowerShell 7:
#   powershell -NoProfile -ExecutionPolicy Bypass -File windows\Tests\Run-Tests.ps1
#   pwsh -NoProfile -File windows\Tests\Run-Tests.ps1
# The mover test moves a folder it made into the Recycle Bin, then removes that folder from the bin.
$ErrorActionPreference = 'Stop'
$app = Split-Path $PSScriptRoot -Parent
$work = Join-Path ([IO.Path]::GetTempPath()) ('cc-tests-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $work | Out-Null
$env:CONTEXT_CLEANER_DATA = Join-Path $work 'data'
. (Join-Path $app 'ContextCleaner.Core.ps1')
$script:Failures = 0; $script:Checks = 0
function Check([string]$Name, [bool]$Condition, [string]$Detail = '') {
    $script:Checks++
    if ($Condition) { Write-Host ('ok    ' + $Name) } else { $script:Failures++; Write-Host ('FAIL  ' + $Name + $(if ($Detail) { ' (' + $Detail + ')' } else { '' })) -ForegroundColor Red }
}
Write-Host ('PowerShell ' + $PSVersionTable.PSVersion + ' · data in ' + $env:CONTEXT_CLEANER_DATA)

# Files: every script parses and is saved as UTF-8 with a byte-order mark, which Windows PowerShell 5.1 needs.
foreach ($f in Get-ChildItem $app -Recurse -Filter *.ps1) {
    $errors = $null; [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errors)
    Check ('parses: ' + $f.Name) (-not $errors) (($errors | Select-Object -First 1) -as [string])
    $b = [IO.File]::ReadAllBytes($f.FullName)
    Check ('UTF-8 with BOM: ' + $f.Name) ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
}
if ([Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA') {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $xaml = [IO.File]::ReadAllText((Join-Path $app 'ContextCleaner.xaml'))
    $loaded = $null; try { $loaded = [Windows.Markup.XamlReader]::Parse($xaml) } catch { $loaded = $_.Exception.Message }
    Check 'window XAML loads' ($loaded -is [Windows.Window]) ([string]$loaded)
    $names = [regex]::Matches((Get-Content (Join-Path $app 'ContextCleaner.ps1') -Raw), '\$ui\.(\w+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    $missing = @($names | Where-Object { $xaml -notmatch ('x:Name="' + $_ + '"') })
    Check 'every control the script uses exists in the XAML' (-not $missing) ($missing -join ', ')
}

# Sizes as Explorer shows them.
Check 'format 0' ([ContextCleaner.Format]::Bytes(0) -eq '0 B')
Check 'format 1.5 GB' ([ContextCleaner.Format]::Bytes(1610612736) -eq '1.5 GB')
Check 'format signed' ([ContextCleaner.Format]::Signed(-1048576) -eq ([string][char]0x2212 + '1.0 MB'))

# Measuring: sizes, hardlinks counted once, links never followed.
$m = Join-Path $work 'measure'
New-Item -ItemType Directory -Path "$m\a\b", "$m\target" -Force | Out-Null
[IO.File]::WriteAllBytes("$m\a\one.bin", (New-Object byte[] 1000))
[IO.File]::WriteAllBytes("$m\a\b\two.bin", (New-Object byte[] 2000))
[IO.File]::WriteAllBytes("$m\target\outside.bin", (New-Object byte[] 5000))
$big = "$m\a\big.bin"; $fs = [IO.File]::Create($big); $fs.SetLength(9MB); $fs.Close()
New-Item -ItemType HardLink -Path "$m\big-link.bin" -Target $big | Out-Null
New-Item -ItemType Junction -Path "$m\a\junction" -Target "$m\target" | Out-Null
$r = [ContextCleaner.Disk]::Measure("$m\a", $null)
Check 'measures files under a folder' ($r.Bytes -eq 3000 -and $r.Files -eq 3) ('bytes ' + $r.Bytes + ', files ' + $r.Files)
Check 'counts a hardlinked big file as shared' ($r.SharedBytes -eq 9MB) ('shared ' + $r.SharedBytes)
Check 'never follows a junction' ($r.Bytes -lt 5000)
Check 'reports the newest change' ($r.Latest -and ([datetime]::UtcNow - $r.Latest).TotalMinutes -lt 5)
$skipped = [ContextCleaner.Disk]::MeasureAll([string[]]@("$m\a"), [string[]]@("$m\a\b"))[0]
Check 'leaves out folders measured on their own' ($skipped.Bytes -eq 1000)
Check 'a junction itself is a link' ([ContextCleaner.Disk]::Measure("$m\a\junction", $null).Link)
New-Item -ItemType Directory -Path "$m\empty" | Out-Null
Check 'an empty folder still has a date' ([bool][ContextCleaner.Disk]::Measure("$m\empty", $null).Latest)
Check 'a saved empty object reads as no date' ($null -eq (ConvertTo-CCUtc ([pscustomobject]@{})))
Check 'an ISO date reads back in UTC' ((ConvertTo-CCUtc '2026-11-08T12:00:00.0000000Z').Hour -eq 12)

# Paths: what a command may ever move.
$settings = [pscustomobject]@{ projectRoots = @("$work\projects"); tracked = @(); ignored = @(); scanningOff = @(); watched = @(); coverageOff = @() }
New-Item -ItemType Directory -Path "$work\projects\app\build\old", "$work\br[a]ck\x", "$work\real" -Force | Out-Null
New-Item -ItemType Junction -Path "$work\to-home" -Target $script:CCHome | Out-Null
$h = $script:CCHome
$cases = [ordered]@{
    $h = $false; "$h\Documents" = $false; "$h\.ssh" = $false; "$h\.codex" = $false; "$h\.codex\sessions\x" = $false; $script:CCLocal = $false
    "$h\AppData\Local\SomeApp" = $false; "$h\AppData\Local\npm-cache" = $true; "$h\AppData\Local\D3DSCache" = $true; 'C:\Windows' = $false
    'C:\Program Files' = $false; "$work\projects" = $false; "$work\projects\app" = $false; "$work\projects\app\build\old" = $true
    "$work\real" = $true; "$work\br[a]ck\x" = $true; "$work\to-home\Documents" = $false; "$work\to-home" = $false; $script:CCTemp = $false
    "$work\projects\app\build\..\..\app" = $false; $app = $false; $script:CCData = $false
}
foreach ($k in $cases.Keys) { Check ('allowed ' + $cases[$k] + ': ' + $k) ((Test-CCAllowed $k $settings) -eq $cases[$k]) }
Check 'inside is plain text, not a wildcard' ((Test-CCInside 'C:\a[1]\b' 'C:\a[1]') -and -not (Test-CCInside 'C:\ab' 'C:\a'))
$s2 = [pscustomobject]@{ projectRoots = @(); tracked = @('C:\Program Files (x86)'); ignored = @(); scanningOff = @(); watched = @(); coverageOff = @() }
Check 'tracking never opens Program Files to a command' (-not (Test-CCAllowed 'C:\Program Files (x86)\Steam' $s2))

# Answers.
function New-TestItem([string]$Rule, [double]$IdleDays, [string]$Path = "$work\real") {
    $i = New-Object ContextCleaner.Item; $i.Path = $Path; $i.Name = 'x'; $i.Rule = $Rule; $i.Latest = [datetime]::UtcNow.AddDays(-$IdleDays); $i
}
$place = { param($rule) [pscustomobject]@{ Rule = $rule; Repo = $null; LookInside = 'Ubuntu'; Siblings = $null } }
$expect = @(@('cache', 10, 'Safe to remove'), @('cache', 2, 'Rebuildable'), @('temp', 5, 'Safe to remove'), @('temp', 1, 'Review first'),
    @('shader', 9, 'Safe to remove'), @('crash', 20, 'Safe to remove'), @('crash', 3, 'Review first'), @('runtime-old', 10, 'Safe to remove'),
    @('runtime-current', 10, 'Not for the Recycle Bin'), @('history', 99, 'Not for the Recycle Bin'), @('vm-wsl', 1, 'Not for the Recycle Bin'),
    @('game', 900, 'Not for the Recycle Bin'), @('codex-task', 60, 'Review first'), @('other', 1, 'Everything else'))
foreach ($e in $expect) { $i = New-TestItem $e[0] $e[1]; Resolve-CCAnswer $i (& $place $e[0]) $null $null; Check ('answer ' + $e[0] + ' after ' + $e[1] + ' days: ' + $e[2]) ($i.Answer -eq $e[2]) $i.Answer }
# Everything else says what a folder is when its name or contents tell: a release check, backups, or what it holds.
New-Item -ItemType Directory -Path "$work\about\BlueWake-0.12-check\checks", "$work\about\KartPad Device Backups\one", "$work\about\KartPad Device Backups\two", "$work\about\misc\a", "$work\about\misc\b", "$work\about\misc\c", "$work\about\misc\d" -Force | Out-Null
$check = New-TestItem 'other' 20 "$work\about\BlueWake-0.12-check"; Resolve-CCAnswer $check (& $place 'other') $null $null
Check 'a release check is named in Everything else' ($check.Answer -eq 'Everything else' -and $check.Reason -eq 'Release check, untouched 2 weeks' -and $check.Explanation -like 'A release check of BlueWake 0.12:*') ($check.Reason + ' / ' + $check.Explanation)
$backupsAbout = Get-CCAbout "$work\about\KartPad Device Backups"
Check 'a folder of backups says how many and how new' ($backupsAbout[0] -eq 'Backups' -and $backupsAbout[1] -like '2 backups, the newest from *') ($backupsAbout -join ' / ')
$miscAbout = Get-CCAbout "$work\about\misc"
Check 'any other folder names what it holds' ($miscAbout[0] -eq '' -and $miscAbout[1] -eq 'Holds a, b, c and 1 more folder.') ($miscAbout -join ' / ')
Check 'an empty folder gets no made-up text' ($null -eq (Get-CCAbout "$work\about\misc\a"))
# Big Windows places with no rule say what they are and how to get space back; any other row still says when it changed.
$plex = Get-CCAbout (Join-Path $script:CCLocal 'Plex Media Server\')
Check 'Plex''s data folder is named, with Plex''s own cleanup' ($plex[0] -eq 'Plex library' -and $plex[1] -like '*Clean Bundles*') ($plex -join ' / ')
Check 'Program Files points to Installed apps' ((Get-CCAbout $env:ProgramFiles)[1] -like '*Settings > Apps > Installed apps*')
$plain = New-TestItem 'other' 20 "$work\about\misc\a"; Resolve-CCAnswer $plain (& $place 'other') $null $null
Check 'a folder with nothing to tell still says when it changed' ($plain.Reason -eq 'Not a known place, untouched 2 weeks') $plain.Reason
foreach ($c in (Join-Path $script:CCHome 'go\pkg\mod'), (Join-Path $script:CCLocal 'ccache')) {
    $entry = $script:CacheEntries | Where-Object { $_.Path -ieq $c }
    Check ('a package cache, and a move may reach it: ' + $c) ($entry -and (Test-CCAllowed $c $s2))
}
# Build folders: "build" is output by name; any other build-like name is output only when the project's git ignores it.
$builds = [pscustomobject]@{ Rule = 'build'; Repo = $null; LookInside = $null; Siblings = "$work\projects\app\build" }
$old = New-TestItem 'build' 10 "$work\projects\app\build\old"; Resolve-CCAnswer $old $builds $null $null
Check 'an old build in a build folder is Safe to remove' ($old.Answer -eq 'Safe to remove') $old.Answer
$newest = New-TestItem 'build' 30 "$work\projects\app\build\old"; Resolve-CCAnswer $newest $builds $newest.Path $null
Check 'the newest build in a folder is Rebuildable' ($newest.Answer -eq 'Rebuildable')
$dist = New-TestItem 'build' 30 "$work\projects\app\dist"; Resolve-CCAnswer $dist (& $place 'build') $null $null
Check 'a dist folder no git vouches for is Review first' ($dist.Answer -eq 'Review first' -and $dist.Reason -eq 'Not in a git repository') $dist.Reason
if (Get-Command git -ErrorAction SilentlyContinue) {
    $gp = Join-Path $work 'gitproj'; New-Item -ItemType Directory -Path "$gp\dist", "$gp\out" -Force | Out-Null
    $ErrorActionPreference = 'Continue'; & git -C $gp init -q 2>$null; $ErrorActionPreference = 'Stop'
    Set-Content -LiteralPath "$gp\.gitignore" 'dist'
    $inRepo = [pscustomobject]@{ Rule = 'build'; Repo = $gp; LookInside = $null; Siblings = $null }
    $ignoredDist = New-TestItem 'build' 30 "$gp\dist"; Resolve-CCAnswer $ignoredDist $inRepo $null $null
    Check 'a dist folder git ignores is Safe to remove' ($ignoredDist.Answer -eq 'Safe to remove') ($ignoredDist.Answer + ': ' + $ignoredDist.Reason)
    $plainOut = New-TestItem 'build' 30 "$gp\out"; Resolve-CCAnswer $plainOut $inRepo $null $null
    Check 'an out folder git does not ignore is Review first' ($plainOut.Answer -eq 'Review first' -and $plainOut.Reason -eq 'Tracked in git') $plainOut.Reason
    # Not in git: a folder a project's git ignores, other than build output, is found and is Review first.
    $dr = "$work\projects\data-repo"; New-Item -ItemType Directory -Path "$dr\datasets\raw", "$dr\node_modules\x" -Force | Out-Null
    Set-Content -LiteralPath "$dr\datasets\raw\a.bin" 'data'; Set-Content -LiteralPath "$dr\node_modules\x\i.js" 'x'
    $ErrorActionPreference = 'Continue'; & git -C $dr init -q 2>$null; $ErrorActionPreference = 'Stop'
    Set-Content -LiteralPath "$dr\.gitignore" "datasets/$([Environment]::NewLine)node_modules/"
    $found = @(Get-CCPlaces $settings | Where-Object { $_.Rule -eq 'notingit' })
    Check 'finds a folder git ignores, and leaves build output to its own rule' (@($found | Where-Object { $_.Path -eq "$dr\datasets" }).Count -eq 1 -and -not ($found | Where-Object { $_.Path -like '*node_modules*' })) (($found | ForEach-Object { $_.Path }) -join ', ')
    $ng = New-TestItem 'notingit' 90 "$dr\datasets"; Resolve-CCAnswer $ng ([pscustomobject]@{ Rule = 'notingit'; Repo = $dr; LookInside = $null; Siblings = $null }) $null $null
    Check 'a folder only on this PC is Review first however old' ($ng.Answer -eq 'Review first' -and $ng.Reason -eq 'Not in git, only on this PC') $ng.Reason
}
# A project's ref folder holds files you supplied to build it: never offered, and never moved, nor the project holding it.
$rp = "$work\projects\ref-game"; New-Item -ItemType Directory -Path "$rp\ref\Game", "$rp\datasets" -Force | Out-Null
$refItem = New-TestItem 'notingit' 90 "$rp\ref"; Resolve-CCAnswer $refItem ([pscustomobject]@{ Rule = 'notingit'; Repo = $rp; LookInside = $null; Siblings = $null }) $null $null
Check 'a ref folder is Not for the Recycle Bin however old' ($refItem.Answer -eq $script:Answers['Keep']) $refItem.Answer
Check 'a ref folder, what is inside it and the project holding it are recognized' ((Test-CCOriginals "$rp\ref" $settings) -and (Test-CCOriginals "$rp\ref\Game" $settings) -and (Test-CCOriginals $rp $settings) -and -not (Test-CCOriginals "$rp\datasets" $settings) -and -not (Test-CCOriginals "$work\projects" $settings))
Check 'a move leaves out a ref folder' ((Test-CCStillOffered ([pscustomobject]@{ Path = "$rp\ref"; Latest = [datetime]::UtcNow; Rule = 'notingit' }) $settings @()) -eq 'Holds files a project needs to build')
$wsl = New-TestItem 'vm-wsl' 1 'C:\wsl\ext4.vhdx'; Resolve-CCAnswer $wsl (& $place 'vm-wsl') $null ([pscustomobject]@{ Name = 'D:'; Free = 500GB })
Check 'WSL advice names the roomy drive and wsl --manage --move' ($wsl.HowTo -match 'wsl --manage Ubuntu --move D:')
$g = New-TestItem 'game' 900 'C:\Program Files (x86)\Steam\steamapps\common\X'; Resolve-CCAnswer $g (& $place 'game') $null ([pscustomobject]@{ Name = 'D:'; Free = 500GB })
Check 'game advice says Steam can move it' ($g.HowTo -match 'Steam > Settings > Storage')

# Settings: empty lists stay empty lists.
# Git: a repository git refuses to read (it writes to stderr) answers "unknown", even when errors stop the script.
$repo = Join-Path $work 'not-a-repo'; New-Item -ItemType Directory -Path $repo | Out-Null
$gitResult = 'threw'; try { $gitResult = Invoke-CCGit $repo @('status', '--porcelain') } catch { }
if (Get-Command git -ErrorAction SilentlyContinue) { Check 'git errors never stop a scan' ($null -eq $gitResult) ([string]$gitResult) }
Save-CCSettings ([pscustomobject]@{ projectRoots = @('C:\keep'); projectRootsFound = $false; tracked = @(); ignored = @(); scanningOff = @(); watched = @(); coverageOff = @(); appearance = 'Dark'; terminal = 'wt'; untouchedDays = 3; byKind = $true })
$back = Get-CCSettings
Check 'settings round-trip' ($back.appearance -eq 'Dark' -and $back.untouchedDays -eq 3 -and $back.byKind -and @($back.tracked).Count -eq 0 -and @($back.projectRoots) -contains 'C:\keep')
Check 'settings from before Oldest first and the size filter start at Biggest first and any size' (-not $back.oldestFirst -and $back.atLeastGB -eq 0)
Save-CCSettings ([pscustomobject]@{ projectRoots = @('C:\keep'); projectRootsFound = $false; tracked = @(); ignored = @(); scanningOff = @(); watched = @(); coverageOff = @(); appearance = 'Dark'; terminal = 'wt'; untouchedDays = 90; byKind = $false; oldestFirst = $true; atLeastGB = 10 })
$back = Get-CCSettings
Check 'Oldest first, 3 months and 10 GB or more are remembered' ($back.oldestFirst -and $back.untouchedDays -eq 90 -and $back.atLeastGB -eq 10)
$ages = foreach ($d in 5, 20, 400, 900) { (New-TestItem 'other' $d).UntouchedText }
Check 'untouched ages read as days, weeks, months and years, as on the Mac' (($ages -join '|') -eq 'untouched 5 days|untouched 2 weeks|untouched 13 months|untouched 2 years') ($ages -join '|')
Save-CCSettings ([pscustomobject]@{ projectRoots = @(); projectRootsFound = $true; tracked = @(); ignored = @(); scanningOff = @(); watched = @(); coverageOff = @(); appearance = 'System'; terminal = 'wt'; untouchedDays = 1; byKind = $false })
$raw = Get-Content (Join-Path $script:CCData 'settings.json') -Raw
Check 'found project folders are not frozen into settings' ($raw -match '"projectRoots":\s*\[\s*\]') $raw.Substring(0, [math]::Min(80, $raw.Length))
# Reminders, notes, normal growth and window placement round-trip; a reminder that has passed is dropped.
$s = Get-CCSettings
$s.remind['C:\later'] = [datetime]::UtcNow.AddDays(1).ToString('o'); $s.remind['C:\past'] = [datetime]::UtcNow.AddDays(-1).ToString('o')
$s.notes['C:\noted'] = 'keep for the demo'; $s.expected = @('C:\grows'); $s.window = [pscustomobject]@{ Left = 10; Top = 20; Width = 1200; Height = 800; Max = $false }
Save-CCSettings $s
$back = Get-CCSettings
Check 'reminders round-trip, and passed ones drop' ($back.remind.ContainsKey('C:\later') -and -not $back.remind.ContainsKey('C:\past'))
Check 'notes, normal growth and window placement round-trip' ($back.notes['C:\noted'] -eq 'keep for the demo' -and @($back.expected) -contains 'C:\grows' -and $back.window.Width -eq 1200)
$it = New-Object ContextCleaner.Item; $it.Path = 'C:\later'; $it.Bytes = 10GB; $it.Growth = 5GB
Check 'a big change is growing' $it.Growing
Set-CCItemSettings $it $back
Check 'Remind Me Tomorrow snoozes the item' $it.IsSnoozed
$it.Path = 'C:\grows'; Set-CCItemSettings $it $back
Check 'growth you call normal is not growing' (-not $it.Growing)
$it.Path = 'C:\noted'; Set-CCItemSettings $it $back
Check 'a note is attached to its folder' ($it.Note -eq 'keep for the demo')
# Project folders found by a scan are remembered, and read back whole on both PowerShell versions.
$script:CCFoundRoots = $null
Save-CCSettings ([pscustomobject]@{ projectRoots = @(); projectRootsFound = $true; tracked = @(); ignored = @(); scanningOff = @(); watched = @(); coverageOff = @(); appearance = 'System'; terminal = 'wt'; untouchedDays = 1; byKind = $false })
[IO.File]::WriteAllText((Join-Path $script:CCData 'project-folders.json'), '["C:\\one","C:\\two"]')
$cached = @((Get-CCSettings).projectRoots)
Check 'remembered project folders read back whole' ($cached.Count -eq 2 -and $cached[0] -eq 'C:\one' -and $cached[1] -eq 'C:\two') (($cached | ForEach-Object { '<' + $_ + '>' }) -join ' ')
$script:CCFoundRoots = $null; Remove-Item -LiteralPath (Join-Path $script:CCData 'project-folders.json')

# The move command: rechecks each item, moves only to the Recycle Bin, and expires.
$mv = Join-Path $script:CCTemp ('cc-test-move-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
New-Item -ItemType Directory -Path "$mv\movable\inner", "$mv\changed", "$mv\target" -Force | Out-Null
Set-Content "$mv\movable\inner\a.txt" 'fixture'; Set-Content "$mv\changed\b.txt" 'fixture'
New-Item -ItemType Junction -Path "$mv\link" -Target "$mv\target" | Out-Null
function Entry($p) { $x = [ContextCleaner.Disk]::Measure($p, $null); [pscustomobject]@{ Path = $p; Name = (Split-Path $p -Leaf); Answer = 'Safe to remove'; Bytes = $x.Bytes; SharedBytes = 0; Latest = $(if ($x.Latest) { $x.Latest.ToString('o') } else { $null }) } }
$entries = @((Entry "$mv\movable"), (Entry "$mv\changed"), (Entry "$mv\link"), (Entry "$mv\missing"), (Entry "$h\Documents"))
Start-Sleep -Seconds 3
Set-Content "$mv\changed\c.txt" 'changed after the scan'
$planFile = Join-Path $work 'plan.json'
[IO.File]::WriteAllText($planFile, (ConvertTo-Json -Depth 4 -InputObject ([pscustomobject]@{ Id = 'test'; Expires = [datetime]::UtcNow.AddHours(1).ToString('o'); Items = $entries })))
$mover = Join-Path $app 'Move-ToRecycleBin.ps1'
$ps = Get-CCPowerShell
$preview = & $ps -NoProfile -ExecutionPolicy Bypass -File $mover -Plan $planFile -WhatIf | Out-String
Check '-WhatIf moves nothing' ((Test-Path "$mv\movable") -and $preview -match 'Would move: .*movable') $preview
$binBefore = [ContextCleaner.RecycleBin]::Bytes([IO.Path]::GetPathRoot($mv))
$output = & $ps -NoProfile -ExecutionPolicy Bypass -File $mover -Plan $planFile | Out-String
Check 'moves an unchanged item' (-not (Test-Path "$mv\movable") -and $output -match 'Moved: .*movable') $output
$binAfter = [ContextCleaner.RecycleBin]::Bytes([IO.Path]::GetPathRoot($mv))
Check 'reads the Recycle Bin size live' ($binBefore -ge 0 -and $binAfter -gt $binBefore) ([string]$binBefore + ' then ' + $binAfter)
Check 'leaves an item changed since the scan' ((Test-Path "$mv\changed") -and $output -match 'changed since the scan')
Check 'leaves a link alone' ((Test-Path "$mv\link") -and (Test-Path "$mv\target") -and $output -match 'a link; left alone')
Check 'says what is already gone' ($output -match 'Already gone: .*missing')
# An account with no Documents folder (SYSTEM, which some test machines run as) has nothing to protect here.
if (Test-Path "$h\Documents") { Check 'never moves Documents' ($output -match 'Documents \(not one Context Cleaner moves') }
$history = @(Get-Content (Join-Path $script:CCData 'history.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })
Check 'records the cleanup in History' ($history.Count -eq 1 -and @($history[0].Moved).Count -eq 1)
[IO.File]::WriteAllText($planFile, (ConvertTo-Json -Depth 4 -InputObject ([pscustomobject]@{ Id = 'old'; Expires = [datetime]::UtcNow.AddHours(-1).ToString('o'); Items = @((Entry "$mv\changed")) })))
$old = & $ps -NoProfile -ExecutionPolicy Bypass -File $mover -Plan $planFile | Out-String
# Put back: exactly what a cleanup moved, found by the bin's own records, and never over something new.
$inBin = @(Get-CCInBin $history[0])
Check 'finds what the cleanup moved in the Recycle Bin' ($inBin.Count -eq 1 -and $inBin[0].Path -eq "$mv\movable" -and $inBin[0].Entries.Count -eq 1) ([string]$inBin.Count)
New-Item -ItemType Directory -Path "$mv\movable" | Out-Null; Set-Content "$mv\movable\new.txt" 'something new'
$blocked = @(Restore-CCItems $inBin)
Check 'putting back never replaces what is there now' ($blocked[0].Why -like 'Something else*' -and (Get-Content "$mv\movable\new.txt") -eq 'something new' -and @(Get-CCInBin $history[0]).Count -eq 1) ([string]$blocked[0].Why)
Rename-Item "$mv\movable" 'movable-new'
$back = @(Restore-CCItems $inBin)
Check 'puts a folder back whole' (-not $back[0].Why -and (Get-Content "$mv\movable\inner\a.txt") -eq 'fixture') ([string]$back[0].Why)
Check 'the bin no longer lists what was put back' (@(Get-CCInBin $history[0]).Count -eq 0 -and -not (Test-Path -LiteralPath $inBin[0].Entries[0].Record))
$early = $history[0].PSObject.Copy(); $early.Started = [datetime]::UtcNow.AddDays(-3).ToString('o'); $early.At = [datetime]::UtcNow.AddDays(-2).ToString('o')
Check 'something moved another day is never taken for it' (@(Get-CCInBin $early).Count -eq 0)
Check 'a cleanup from an older version offers nothing to put back' (@(Get-CCInBin ([pscustomobject]@{ At = [datetime]::UtcNow.ToString('o'); Moved = @("$mv\movable") })).Count -eq 0)
# The review's check: the same script, every check, nothing moved, results as JSON.
$rows = (New-CCPlan @([pscustomobject]@{ Path = "$mv\movable"; Name = 'movable'; Answer = 'Safe to remove'; Rule = 'temp'; Bytes = 9; SharedBytes = 0; Latest = [datetime]::UtcNow.AddMinutes(5) }, [pscustomobject]@{ Path = "$mv\changed"; Name = 'changed'; Answer = 'Safe to remove'; Rule = 'temp'; Bytes = 9; SharedBytes = 0; Latest = [datetime]::UtcNow.AddDays(-5) }) $mover -Unchecked).Rows
$checkPlan = Save-CCPlan $rows
& $ps -NoProfile -ExecutionPolicy Bypass -File $mover -Plan $checkPlan -WhatIf -Log ($checkPlan + '.log') | Out-Null
$checked = Get-Content -LiteralPath ($checkPlan + '.log.json') -Raw -Encoding UTF8 | ConvertFrom-Json
Check 'the check before a review moves nothing, and says what may go and what stays' ((Test-Path "$mv\movable") -and @($checked.Moved).Count -eq 1 -and $checked.Moved[0] -eq "$mv\movable" -and $checked.NotMoved[0].Path -eq "$mv\changed" -and $checked.NotMoved[0].Why -like 'changed since the scan*') ($checked | ConvertTo-Json -Depth 4 -Compress)
Check 'a check isn''t a cleanup in History' (@(Get-CCHistory).Count -eq 1)
# Between the review and the move, another folder takes its place.
Rename-Item "$mv\movable" 'movable-away'; New-Item -ItemType Directory -Path "$mv\movable" | Out-Null; Set-Content "$mv\movable\mine.txt" 'not reviewed'
$swapPlan = Save-CCPlan @($rows | Where-Object { $_.Path -eq "$mv\movable" })
$swapped = & $ps -NoProfile -ExecutionPolicy Bypass -File $mover -Plan $swapPlan -Yes | Out-String
Check 'a folder that took a reviewed one''s place is never moved' ((Test-Path "$mv\movable\mine.txt") -and $swapped -match 'replaced since you chose it') $swapped
# Another project links into it.
$lk = Join-Path $work 'links'; New-Item -ItemType Directory -Path "$lk\one\packages", "$lk\one\build", "$lk\two" -Force | Out-Null
New-Item -ItemType Junction -Path "$lk\two\packages" -Target "$lk\one\packages" | Out-Null; New-Item -ItemType Junction -Path "$lk\one\latest" -Target "$lk\one\build" | Out-Null
$linkList = @(Get-CCProjectLinks ([pscustomobject]@{ projectRoots = @($lk) }) | Where-Object { Test-CCInside $_.Link $lk })
Check 'links between projects are found' ($linkList.Count -eq 2) (($linkList | ForEach-Object { $_.Link + ' > ' + $_.Target }) -join ', ')
Check 'an item another project links into stays, unless that project goes too; its own links don''t count' ((Test-CCLinkedInto "$lk\one\packages" $linkList @("$lk\one\packages")) -and -not (Test-CCLinkedInto "$lk\one\packages" $linkList @("$lk\one\packages", "$lk\two")) -and -not (Test-CCLinkedInto "$lk\one\build" $linkList @("$lk\one\build")))
foreach ($j in "$lk\two\packages", "$lk\one\latest") { [IO.Directory]::Delete($j) }
# A drive that keeps nothing.
Check 'this drive''s bin keeps files, and a network path has none' ((Get-CCBin $mv).Keeps -and -not (Get-CCBin '\\server\share\x').Keeps)
# Agents: list, propose and status move nothing, and only what the app offers can be suggested.
$agent = Join-Path $app 'Agent.ps1'
$agentScan = [pscustomobject]@{ Version = 1; FinishedAt = [datetime]::UtcNow.ToString('o'); FreeBytes = 1; TotalBytes = 2; Items = @(
    [pscustomobject]@{ Path = "$mv\movable-away"; Name = 'movable-away'; Answer = 'Safe to remove'; Reason = 'Temporary'; Consequence = 'Nothing.'; Rule = 'temp'; Bytes = 5000; SharedBytes = 0; Files = 1; Removable = $true; Latest = [datetime]::UtcNow.AddDays(-9).ToString('o') },
    [pscustomobject]@{ Path = "$mv\changed"; Name = 'changed'; Answer = 'Not for the Recycle Bin'; Reason = 'x'; Consequence = 'x'; Rule = 'temp'; Bytes = 5000; SharedBytes = 0; Files = 1; Removable = $false; Latest = [datetime]::UtcNow.AddDays(-9).ToString('o') }) }
New-Item -ItemType Directory -Force -Path (Join-Path $script:CCData 'scans') | Out-Null
$agentFile = Join-Path $script:CCData 'scans\scan-20200101-000000.json'
[IO.File]::WriteAllText($agentFile, (ConvertTo-Json -InputObject $agentScan -Depth 5))
$listed = & $ps -NoProfile -ExecutionPolicy Bypass -File $agent list -Json | Out-String | ConvertFrom-Json
Check 'agents get what the app offers, and nothing else' (@($listed).Count -eq 1 -and @($listed)[0].path -eq "$mv\movable-away" -and @($listed)[0].losesNothing) ($listed | ConvertTo-Json -Compress)
$ErrorActionPreference = 'Continue'
$no = & $ps -NoProfile -ExecutionPolicy Bypass -File $agent propose -From Codex "$mv\changed" 2>&1 | Out-String; $noCode = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
Check 'a suggestion the app wouldn''t offer is refused' ($noCode -eq 2 -and $no -match 'Not suggested' -and -not @(Get-CCProposals)) $no
$yes = & $ps -NoProfile -ExecutionPolicy Bypass -File $agent propose -From Codex -Note 'Merged last week' "$mv\movable-away" | Out-String
$proposals = @(Get-CCProposals)
Check 'a suggestion waits for you, with its reason, and moves nothing' ($yes -match 'Suggested 1 item' -and $proposals.Count -eq 1 -and $proposals[0].From -eq 'Codex' -and $proposals[0].Items[0].Note -eq 'Merged last week' -and (Test-Path "$mv\movable-away")) $yes
$json = '{"from":"Claude","items":[{"path":' + (ConvertTo-Json "$mv\movable-away") + ',"note":"why"}]}' | & $ps -NoProfile -ExecutionPolicy Bypass -File $agent propose | Out-String
Check 'or as JSON on standard input' ($json -match 'Suggested 1 item' -and @(Get-CCProposals).Count -eq 2) $json
Close-CCProposal $proposals[0].Id
Check 'a closed suggestion is gone from the list' (@(Get-CCProposals).Count -eq 1)
Remove-Item -LiteralPath $agentFile
Check 'an hour-old command moves nothing' ((Test-Path "$mv\changed") -and $old -match 'over an hour old')
# The window's Move to Recycle Bin runs the same script with -Yes and -Log, and reads its progress from the log.
New-Item -ItemType Directory -Path "$mv\logged" -Force | Out-Null; Set-Content "$mv\logged\c.txt" 'fixture'
[IO.File]::WriteAllText($planFile, (ConvertTo-Json -Depth 4 -InputObject ([pscustomobject]@{ Id = 'logged'; Expires = [datetime]::UtcNow.AddHours(1).ToString('o'); Items = @((Entry "$mv\logged")) })))
$log = Join-Path $work 'move.log'
& $ps -NoProfile -ExecutionPolicy Bypass -File $mover -Plan $planFile -Yes -Log $log | Out-Null
$logged = Get-Content -LiteralPath $log -Raw
Check 'the window''s move logs each item and the total' (-not (Test-Path "$mv\logged") -and $logged -match 'Moved: .*logged' -and $logged -match 'Moved 1 of 1') $logged
$missingOut = & $ps -NoProfile -ExecutionPolicy Bypass -File $mover -Plan (Join-Path $work 'no-such-plan.json') 2>&1 | Out-String
Check 'a missing list says so plainly, with no PowerShell error' ($missingOut -match 'could not read the list' -and $missingOut -notmatch 'Get-Content') $missingOut
# Old files inside a busy folder: only those untouched since the cutoff are found and moved; the folder and new files stay.
$busy = "$mv\busy"; New-Item -ItemType Directory -Path "$busy\deep" -Force | Out-Null
Set-Content "$busy\deep\old.etl" 'old trace'; Set-Content "$busy\new.etl" 'new trace'
$past = [datetime]::UtcNow.AddDays(-10)
$oldFile = Get-Item "$busy\deep\old.etl"; $oldFile.CreationTimeUtc = $past; $oldFile.LastWriteTimeUtc = $past
$found = [ContextCleaner.Disk]::FindOld($busy, [datetime]::UtcNow.AddDays(-3), 100)
Check 'finds only the old files inside a folder' ($found.Paths.Count -eq 1 -and $found.Paths[0] -eq "$busy\deep\old.etl" -and -not $found.More) (($found.Paths) -join ', ')
$bundle = [pscustomobject]@{ Path = $busy; Name = 'busy'; Answer = 'Safe to remove'; Bytes = $found.Bytes; SharedBytes = 0; Latest = $found.Latest.ToString('o'); Paths = [string[]]@("$busy\deep\old.etl", "$busy\new.etl") }
[IO.File]::WriteAllText($planFile, (ConvertTo-Json -Depth 4 -InputObject ([pscustomobject]@{ Id = 'bundle'; Expires = [datetime]::UtcNow.AddHours(1).ToString('o'); Items = @($bundle) })))
$bundleOut = & $ps -NoProfile -ExecutionPolicy Bypass -File $mover -Plan $planFile -Yes | Out-String
Check 'moves only the old files, and keeps the folder and newer files' (-not (Test-Path "$busy\deep\old.etl") -and (Test-Path "$busy\new.etl") -and $bundleOut -match 'Moved: .*busy \(1 old file') $bundleOut
$to = New-TestItem 'temp-old' 1 "$work\real"; $to.Files = 1200; Resolve-CCAnswer $to ([pscustomobject]@{ Rule = 'temp-old'; Repo = $null; LookInside = $null; Siblings = $null }) $null $null
Check 'old files in a busy temporary folder are Safe to remove' ($to.Answer -eq 'Safe to remove' -and $to.Reason -like '1,200 old files inside*') $to.Reason
$gm = New-TestItem 'game' 900 'C:\Program Files (x86)\Steam\steamapps\common\X'
Resolve-CCAnswer $gm ([pscustomobject]@{ Rule = 'game'; Repo = $null; LookInside = $null; Siblings = $null; AppId = '620'; LastPlayed = [long]1712200000 }) $null $null
Check 'a Steam game says when it was last played and offers Uninstall in Steam' ($gm.Reason -like 'Last played *' -and $gm.Action -eq 'steam-uninstall:620') ($gm.Reason + ' / ' + $gm.Action)
Check 'a copied command quotes paths so PowerShell expands nothing' ((ConvertTo-CCQuoted 'C:\a$b\it''s') -eq '''C:\a$b\it''''s''')

# 0.1.5: game files are protected wherever they are, as on the Mac.
Check 'game files are known by type and size' ([ContextCleaner.Disk]::IsGameFile('Melee.ISO', 2GB) -and -not [ContextCleaner.Disk]::IsGameFile('a.cue', 900) -and -not [ContextCleaner.Disk]::IsGameFile('cache.gbc', 15000) -and -not [ContextCleaner.Disk]::IsGameFile('a.bin', 2GB))
$g = Join-Path $work 'games'
foreach ($d in 'rom\deep\inside', 'refnest\a\b\ref', 'pkg\node_modules\lib\references', 'plain\.git\refs\heads', 'unity\Library') { New-Item -ItemType Directory -Force -Path (Join-Path $g $d) | Out-Null }
[IO.File]::WriteAllBytes("$g\rom\deep\inside\Zelda.V64", (New-Object byte[] (200KB)))
[IO.File]::WriteAllBytes("$g\plain\a.bin", (New-Object byte[] (200KB)))
[IO.File]::WriteAllBytes("$g\unity\Library\a.gbc", (New-Object byte[] 15000))
[IO.File]::WriteAllBytes("$g\pkg\node_modules\lib\references\r.js", (New-Object byte[] 10))
Check 'the look before moving finds ROMs and ref folders at any depth' ([ContextCleaner.Disk]::FindGameData("$g\rom", 1000000, 20000) -eq '1 game file (.v64)' -and [ContextCleaner.Disk]::FindGameData("$g\refnest", 1000000, 20000) -eq 'a ref folder') ([ContextCleaner.Disk]::FindGameData("$g\rom", 1000000, 20000))
Check 'package folders, git refs, ambiguous and tiny files are not game data' ($null -eq [ContextCleaner.Disk]::FindGameData("$g\pkg", 1000000, 20000) -and $null -eq [ContextCleaner.Disk]::FindGameData("$g\plain", 1000000, 20000) -and $null -eq [ContextCleaner.Disk]::FindGameData("$g\unity", 1000000, 20000))
Check 'a folder too big to look through in time is unchecked' ([ContextCleaner.Disk]::FindGameData("$g\plain", 1, 20000) -eq 'unchecked')
$gm = [ContextCleaner.Disk]::Measure("$g\rom", $null); $gp = [ContextCleaner.Disk]::Measure("$g\plain", $null)
$ga = [ContextCleaner.Disk]::MeasureAll([string[]]@("$g\rom", "$g\refnest", "$g\plain"), [string[]]@())
Check 'a scan counts game files and ref folders, but not git''s refs' ($gm.GameFiles -eq 1 -and $gm.GameKind -eq '.v64' -and $gp.GameFiles -eq 0 -and $gp.RefFolders -eq 0 -and $ga[0].GameFiles -eq 1 -and $ga[1].RefFolders -eq 1 -and $ga[2].RefFolders -eq 0) ('measure ' + $gm.GameFiles + '/' + $gp.RefFolders + ', all ' + $ga[0].GameFiles + '/' + $ga[1].RefFolders + '/' + $ga[2].RefFolders)
$gi = New-TestItem 'codex-task' 60 "$g\rom"; Resolve-CCAnswer $gi (& $place 'codex-task') $null $null; $gi.GameFiles = 1; $gi.GameKind = '.v64'; Set-CCGameAnswer $gi
$gc = New-TestItem 'cache' 60 "$g\rom"; Resolve-CCAnswer $gc (& $place 'cache') $null $null; $gc.GameFiles = 1; Set-CCGameAnswer $gc
Check 'a folder holding game files is Review first and never offered; a cache isn''t judged by them' ($gi.Answer -eq 'Review first' -and $gi.Reason -eq 'Holds game files' -and (Test-CCHoldsGameData $gi) -and $gc.Answer -eq 'Safe to remove' -and -not (Test-CCHoldsGameData $gc)) ($gi.Reason + ' / ' + $gc.Answer)
$gs = [pscustomobject]@{ projectRoots = @(); tracked = @(); ignored = @(); scanningOff = @(); watched = @(); coverageOff = @() }
$moveItem = [pscustomobject]@{ Path = "$g\rom"; Latest = [datetime]::UtcNow.AddDays(1); Rule = $null }
Check 'the mover leaves out an item holding game files; the window''s quick plan leaves the look to it' ((Test-CCStillOffered $moveItem $gs @()) -eq 'Holds 1 game file (.v64)' -and (Test-CCStillOffered $moveItem $gs @() -Quick) -ne 'Holds 1 game file (.v64)') ([string](Test-CCStillOffered $moveItem $gs @()))
Check 'roms, isos and gamedata folders are kept like ref' ((@('roms', 'isos', 'gamedata') | Where-Object { $script:OriginalsNames -contains $_ }).Count -eq 3)
# 0.1.6: game files that can be had again hold nothing back: copies of ones in a project's ref folder, and build output of a
# project whose ref folder stays. A project's own ref folder, and any other game file, still do. As on the Mac.
$k = Join-Path $work 'kept'
function Put([string]$Relative, [byte]$Byte) { $p = Join-Path $k $Relative; New-Item -ItemType Directory -Force -Path (Split-Path $p) | Out-Null; [IO.File]::WriteAllBytes($p, [byte[]](,$Byte * 65536)) }
Put 'GitHub\proj\ref\Game.z64' 7; Put 'GitHub\proj\build\macos\Game.z64' 9
Put 'Backups\app1\GameData\Game.z64' 7; Put 'Backups\app2\Other.z64' 8
Put 'wt\proj-x\build\Game.z64' 9; Put 'wt\proj-x\ref\Game.z64' 7; Put 'GitHub\loose\build\Game.z64' 9
[IO.File]::WriteAllText("$k\wt\proj-x\.git", ('gitdir: ' + ("$k\GitHub\proj" -replace '\\', '/') + '/.git/worktrees/proj-x'))
$kept = [ContextCleaner.KeptGames]::new([string[]]@("$k\GitHub"), "$k\wt")
function KeptLook([string]$Inside) { [ContextCleaner.Disk]::FindGameData("$k\$Inside", 1000000, 20000, $kept) }
Check 'a game file identical to one in a project''s ref folder holds nothing back' ($null -eq (KeptLook 'Backups\app1')) ([string](KeptLook 'Backups\app1'))
Check 'a different game file of the same size still does' ((KeptLook 'Backups') -eq '1 game file (.z64)') ([string](KeptLook 'Backups'))
Check 'build output of a project whose ref folder stays can go, in the project and in its worktrees' ($null -eq (KeptLook 'GitHub\proj\build') -and $null -eq (KeptLook 'wt\proj-x\build')) ([string](KeptLook 'wt\proj-x\build'))
Check 'a project''s own ref folder, and a project or worktree holding one, still count' ((KeptLook 'wt\proj-x') -eq 'a ref folder' -and (KeptLook 'GitHub\proj') -eq 'a ref folder' -and (KeptLook 'GitHub\proj\ref\Game.z64') -eq 'a game file (.z64)') ((KeptLook 'wt\proj-x') + ' / ' + (KeptLook 'GitHub\proj'))
Check 'build output of a project with no ref folder still counts' ((KeptLook 'GitHub\loose\build') -eq '1 game file (.z64)') ([string](KeptLook 'GitHub\loose\build'))
Check 'without ref folders known, the look is as before' (([ContextCleaner.Disk]::FindGameData("$k\Backups\app1", 1000000, 20000)) -eq 'a GameData folder')
$keptItem = New-TestItem 'codex-task' 60 "$k\GitHub\proj\build"; Resolve-CCAnswer $keptItem (& $place 'codex-task') $null $null; $keptItem.GameFiles = 1; $keptItem.GamesKept = $true; Set-CCGameAnswer $keptItem
Check 'a folder whose game files can all be had again isn''t held back, and says why' (-not (Test-CCHoldsGameData $keptItem) -and $keptItem.Reason -ne 'Holds game files' -and $keptItem.Evidence -like '*copies of ones kept in a ref folder*') ($keptItem.Reason)
$projects = [pscustomobject]@{ projectRoots = @("$k\GitHub") }
Check 'By project puts a Codex worktree with the repository it came from' ([ContextCleaner.KeptGames]::CheckoutOf("$k\wt\proj-x") -eq "$k\GitHub\proj" -and (Get-CCProjectName "$k\GitHub\loose\build" $projects) -eq 'loose' -and $null -eq (Get-CCProjectName "$k\Backups\app1" $projects))
Check 'Codex task folders are told from Codex''s own' ((Test-CCCodexTaskArea 'release-work') -and (Test-CCCodexTaskArea 'issue-investigations') -and -not (Test-CCCodexTaskArea 'memories') -and -not (Test-CCCodexTaskArea 'sessions'))
Check 'Rust toolchains are a package cache' ([bool]($script:CacheEntries | Where-Object { $_.Path -like '*\.rustup\toolchains' }))

# A second look: a game file on its own counts, small ROMs count, and the mover skips caches a tool owns.
[IO.File]::WriteAllBytes("$g\Melee.iso", (New-Object byte[] (64KB)))
$single = [ContextCleaner.Disk]::Measure("$g\Melee.iso", $null)
Check 'a disc image on its own is counted as a game file' ($single.GameFiles -eq 1 -and $single.GameKind -eq '.iso')
Check 'a 32 KB ROM counts' ([ContextCleaner.Disk]::IsGameFile('tetris.gb', 32KB) -and -not [ContextCleaner.Disk]::IsGameFile('tetris.gb', 20000))
$cacheMove = [pscustomobject]@{ Path = "$g\rom"; Latest = [datetime]::UtcNow.AddDays(1); Rule = 'cache' }
Check 'the mover doesn''t look through a cache a tool owns' ((Test-CCStillOffered $cacheMove $gs @()) -notlike 'Holds*' -and (Test-CCStillOffered $cacheMove $gs @()) -ne 'Too big to check for game files')

# A fourth look. Folders tools fill use ref-style names for their own things; game files in them still count.
foreach ($d in 'proj\node_modules\pkg\references', 'cxx\arm64\_deps\freetype-src\docs\reference', 'dotnet\obj\Release\net8.0\ref', 'bundled\libs\freetype\docs\reference', 'skill\.claude\skills\pdf\references',
    'emu\tests\roms', 'emu3\docs\artifacts\ref', 'flac\test\cuesheets', 'ps1\disc', 'fw') { New-Item -ItemType Directory -Force -Path (Join-Path $g $d) | Out-Null }
[IO.File]::WriteAllBytes("$g\emu\tests\roms\Zelda.z64", (New-Object byte[] (200KB)))
foreach ($f in 'flac\test\cuesheets\a.cue', 'flac\test\cuesheets\b.cue', 'ps1\disc\Game.cue') { [IO.File]::WriteAllBytes("$g\$f", (New-Object byte[] 300)) }
foreach ($f in 'flac\CMakeDetermineCompilerABI_C.bin', 'ps1\disc\Game (Track 1).bin', 'fw\firmware.bin') { [IO.File]::WriteAllBytes("$g\$f", (New-Object byte[] (200KB))) }
function Look([string]$Inside) { [ContextCleaner.Disk]::FindGameData("$g\$Inside", 1000000, 20000) }
$flagged = @('proj\node_modules', 'proj\node_modules\pkg', 'cxx', 'dotnet', 'dotnet\obj', 'bundled', 'skill' | Where-Object { Look $_ })
Check 'a ticked node_modules, fetched dependencies, .NET''s obj\ref, a library''s docs\reference and a skill''s references aren''t a project''s ref folder' (-not $flagged) ($flagged -join ', ')
New-Item -ItemType Directory -Force -Path (Join-Path $g 'dotnet8\packs\Microsoft.NETCore.App.Ref\8.0.31\ref'), (Join-Path $g 'dotnet8\sdk\8.0.425\ref') | Out-Null
Check '.NET''s ref folders, each in a folder named for a version number, aren''t a project''s ref folder' ($null -eq (Look 'dotnet8') -and ([ContextCleaner.Disk]::Measure("$g\dotnet8", $null)).RefFolders -eq 0) ([string](Look 'dotnet8'))
Check 'a ROM inside a tests folder still counts, and so does a ref folder under docs that isn''t the reference manual' ((Look 'emu') -eq '1 game file (.z64)' -and (Look 'emu3') -eq 'a ref folder') ((Look 'emu') + ' / ' + (Look 'emu3'))
$noise = [ContextCleaner.Disk]::MeasureAll([string[]]@("$g\dotnet", "$g\cxx", "$g\emu3", "$g\flac", "$g\ps1"), [string[]]@())
Check 'a scan doesn''t count those as ref folders either' ($noise[0].RefFolders -eq 0 -and $noise[1].RefFolders -eq 0 -and $noise[2].RefFolders -eq 1 -and ([ContextCleaner.Disk]::Measure("$g\dotnet", $null)).RefFolders -eq 0) ('' + $noise[0].RefFolders + '/' + $noise[1].RefFolders + '/' + $noise[2].RefFolders)
Check 'a .cue sheet counts with a track beside it, the track counts too, and sheets with no disc don''t' ($null -eq (Look 'flac') -and (Look 'ps1') -eq '1 game file (.cue)' -and (Look 'ps1\disc\Game (Track 1).bin') -eq 'a game file (.cue)' -and (Look 'ps1\disc\Game.cue') -eq 'a game file (.cue)' -and $null -eq (Look 'fw\firmware.bin') -and $null -eq (Look 'flac\test\cuesheets\a.cue')) ((Look 'flac') + ' / ' + (Look 'ps1'))
Check 'a scan counts a disc by its sheet and track, in a folder or as a file on its own' ($noise[3].GameFiles -eq 0 -and $noise[4].GameFiles -eq 1 -and $noise[4].GameKind -eq '.cue' -and ([ContextCleaner.Disk]::Measure("$g\ps1", $null)).GameFiles -eq 1 -and ([ContextCleaner.Disk]::Measure("$g\ps1\disc\Game (Track 1).bin", $null)).GameFiles -eq 1 -and ([ContextCleaner.Disk]::Measure("$g\fw\firmware.bin", $null)).GameFiles -eq 0) ('' + $noise[3].GameFiles + '/' + $noise[4].GameFiles)
# A busy temporary folder whose old files are gone, such as after they were moved, is never moved whole.
$emptied = New-Object ContextCleaner.Item
$emptied.Path = $busy; $emptied.Name = 'busy'; $emptied.Rule = 'temp-old'; $emptied.Answer = 'Safe to remove'; $emptied.Bytes = 200MB; $emptied.Latest = [datetime]::UtcNow.AddDays(-5)
$emptyPlan = New-CCPlan @($emptied) $mover
Check 'a busy folder with no old files left gets no command' (-not $emptyPlan.Command -and @($emptyPlan.LeftOut).Count -eq 1 -and $emptyPlan.LeftOut[0].Why -eq 'No old files left to move') ([string]$emptyPlan.Command)
$hand = [pscustomobject]@{ Path = $busy; Name = 'busy'; Answer = 'Safe to remove'; Rule = 'temp-old'; Bytes = 0; SharedBytes = 0; Latest = $null; Paths = [string[]]@() }
[IO.File]::WriteAllText($planFile, (ConvertTo-Json -Depth 4 -InputObject ([pscustomobject]@{ Id = 'emptied'; Expires = [datetime]::UtcNow.AddHours(1).ToString('o'); Items = @($hand) })))
$emptiedOut = & $ps -NoProfile -ExecutionPolicy Bypass -File $mover -Plan $planFile -Yes | Out-String
Check 'the mover never moves a busy folder whole, even from a plan that lists no files' ((Test-Path "$busy\new.etl") -and $emptiedOut -match 'NOT moved: .*busy \(no old files left to move\)') $emptiedOut

# Updates.
Check 'versions read and compare' (((ConvertTo-CCVersion 'v0.1.4') -join '.') -eq '0.1.4' -and (Test-CCNewer (ConvertTo-CCVersion '0.1.4') (ConvertTo-CCVersion '0.1.3')) -and -not (Test-CCNewer (ConvertTo-CCVersion '0.1.3') (ConvertTo-CCVersion '0.1.3')) -and $null -eq (ConvertTo-CCVersion 'v1.x'))
function New-TestRelease([string]$Tag, [string[]]$Assets, [switch]$Draft) { [pscustomobject]@{ tag_name = $Tag; draft = [bool]$Draft; prerelease = $false; html_url = 'https://example.invalid/' + $Tag; assets = @($Assets | ForEach-Object { [pscustomobject]@{ name = $_; browser_download_url = 'https://example.invalid/' + $_ } }) } }
$releases = @((New-TestRelease 'v0.28.0' @('Context-Cleaner-0.28.0.dmg', 'SHA256SUMS.txt')), (New-TestRelease 'windows-v0.2.0' @('Context-Cleaner-0.2.0-windows.zip', 'SHA256SUMS.txt') -Draft),
    (New-TestRelease 'windows-v0.1.9' @('Context-Cleaner-0.1.9-windows.zip')), (New-TestRelease 'windows-v0.1.5' @('Context-Cleaner-0.1.5-windows.zip', 'Context-Cleaner-0.1.5-windows.zip.sha256')),
    (New-TestRelease 'windows-v0.1.2' @('Context-Cleaner-0.1.2-windows.zip', 'SHA256SUMS.txt')))
$picked = Select-CCWindowsRelease $releases '0.1.3'
Check 'the newest Windows release with its zip and checksum is picked; drafts, Mac releases and ones without a checksum are not' ($picked.Version -eq '0.1.5' -and $picked.ZipName -eq 'Context-Cleaner-0.1.5-windows.zip') ([string]$picked.Version)
Check 'nothing newer means no update' ($null -eq (Select-CCWindowsRelease $releases '0.1.5'))
$sha = 'a' * 64
Check 'a checksum is read only for the file named' ((Get-CCSha256For ($sha + '  x.zip') 'x.zip') -eq $sha -and (Get-CCSha256For ($sha + ' *x.zip') 'x.zip') -eq $sha -and $null -eq (Get-CCSha256For ('abc  x.zip') 'x.zip') -and $null -eq (Get-CCSha256For ($sha + '  y.zip') 'x.zip'))
# A whole update from a local release: download, checksum, unpack, then the swap once a process has ended.
$u = Join-Path $work 'update'; $old = Join-Path $u 'installed'; $newApp = Join-Path $u 'build\Context Cleaner 9.9.9'
New-Item -ItemType Directory -Force -Path $old, $newApp | Out-Null
Set-Content -LiteralPath (Join-Path $old 'a.txt') -Value 'old'; Set-Content -LiteralPath (Join-Path $old 'ContextCleaner.Core.ps1') -Value "`$script:CCVersion = '0.1.3'"
Set-Content -LiteralPath (Join-Path $newApp 'a.txt') -Value 'new'; Set-Content -LiteralPath (Join-Path $newApp 'ContextCleaner.ps1') -Value '#'
Set-Content -LiteralPath (Join-Path $newApp 'ContextCleaner.Core.ps1') -Value "`$script:CCVersion = '9.9.9'"
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zipPath = Join-Path $u 'Context-Cleaner-9.9.9-windows.zip'
[IO.Compression.ZipFile]::CreateFromDirectory($newApp, $zipPath, [IO.Compression.CompressionLevel]::Optimal, $true)
Set-Content -LiteralPath (Join-Path $u 'SHA256SUMS.txt') -Value ((Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLower() + '  Context-Cleaner-9.9.9-windows.zip')
Set-Content -LiteralPath (Join-Path $u 'bad.txt') -Value ($sha + '  Context-Cleaner-9.9.9-windows.zip')
$fileUrl = { param($p) ([Uri]$p).AbsoluteUri }
$feed = @([pscustomobject]@{ tag_name = 'windows-v9.9.9'; draft = $false; prerelease = $false; html_url = 'https://example.invalid'; assets = @([pscustomobject]@{ name = 'Context-Cleaner-9.9.9-windows.zip'; browser_download_url = (& $fileUrl $zipPath) }, [pscustomobject]@{ name = 'SHA256SUMS.txt'; browser_download_url = (& $fileUrl (Join-Path $u 'SHA256SUMS.txt')) }) })
[IO.File]::WriteAllText((Join-Path $u 'feed.json'), (ConvertTo-Json -InputObject $feed -Depth 4))
$env:CC_UPDATE_FEED = & $fileUrl (Join-Path $u 'feed.json')
$found = Find-CCUpdate
$bad = [pscustomobject]@{ Version = '9.9.9'; ZipName = 'Context-Cleaner-9.9.9-windows.zip'; Zip = (& $fileUrl $zipPath); Sums = (& $fileUrl (Join-Path $u 'bad.txt')) }
$refused = $null; try { Save-CCUpdate $bad | Out-Null } catch { $refused = $_.Exception.Message }
Check 'a download that doesn''t match its checksum is refused' ($refused -like '*checksum*') ([string]$refused)
$staged = Save-CCUpdate $found
$ended = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c exit' -PassThru -WindowStyle Hidden; $ended.WaitForExit()
$run = Start-Process -FilePath (Get-CCPowerShell) -ArgumentList (Get-CCInstallArguments $ended.Id $staged $old -KeepBackup) -PassThru -Wait -WindowStyle Hidden
Check 'an update is found, checked, unpacked and swapped in once the app has closed' ($found.Version -eq '9.9.9' -and $run.ExitCode -eq 0 -and (Get-Content -LiteralPath (Join-Path $old 'a.txt')) -eq 'new' -and ((Get-Content -LiteralPath (Join-Path $old 'ContextCleaner.Core.ps1')) -match '9\.9\.9')) ('exit ' + $run.ExitCode + ', a.txt ' + (Get-Content -LiteralPath (Join-Path $old 'a.txt')))
$env:CC_UPDATE_FEED = $null

# Clean up: the fixture that went to the Recycle Bin, then everything else this run made.
$shell = New-Object -ComObject Shell.Application
foreach ($item in @($shell.Namespace(10).Items() | Where-Object { $from = [string]$_.ExtendedProperty('System.Recycle.DeletedFrom'); $from -eq $mv -or $from.StartsWith($mv + '\') })) {
    $p = $item.Path; Remove-Item -LiteralPath $p -Recurse -Force
    Remove-Item -LiteralPath (Join-Path (Split-Path $p -Parent) ('$I' + (Split-Path $p -Leaf).Substring(2))) -Force -ErrorAction SilentlyContinue
}
foreach ($j in "$mv\link", "$m\a\junction", "$work\to-home") { if (Test-Path -LiteralPath $j) { [IO.Directory]::Delete($j) } }
Remove-Item -LiteralPath $mv, $work -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
Write-Host ([string]$script:Checks + ' checks, ' + $script:Failures + ' failed')
exit $(if ($script:Failures) { 1 } else { 0 })

