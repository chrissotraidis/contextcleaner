# Moves the items in a Context Cleaner plan to the Recycle Bin, checking each one again first.
# Prints Moved, Already gone or NOT moved for every item. Nothing is deleted: Restore works until you empty the bin.
# -WhatIf runs every check and says what would happen, without moving anything.
# Context Cleaner's Move to Recycle Bin button runs this same script with -Yes (it asked already, in its window) and -Log,
# a file it reads to show progress, with the results beside it as JSON. Before that, the window runs it with -WhatIf, so what
# you review has passed every check.
param([Parameter(Mandatory = $true)][string]$Plan, [switch]$WhatIf, [switch]$Yes, [string]$Log)

. (Join-Path $PSScriptRoot 'ContextCleaner.Core.ps1')
function Say([string]$Text) {
    Write-Host $Text
    if ($Log) { try { [IO.File]::AppendAllText($Log, $Text + [Environment]::NewLine, (New-Object Text.UTF8Encoding $false)) } catch { } }
}

$planData = $null
try { $planData = Get-Content -LiteralPath $Plan -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { }
if (-not $planData -or -not $planData.Expires) {
    Say ('Context Cleaner could not read the list of items for this command (' + $Plan + '), so nothing was moved. Use Move to Recycle Bin in Context Cleaner, or copy a fresh command.')
    exit 1
}
$items = @($planData.Items)
if ([datetime]::UtcNow -gt (ConvertTo-CCUtc $planData.Expires)) {
    Say 'This command is over an hour old, so nothing was moved. Copy a fresh one in Context Cleaner.'
    exit 1
}

# The Recycle Bin for this drive: refuse if it deletes immediately, and warn before it overflows. Other drives' bins are
# looked at item by item below.
$bin = Get-CCBin $script:CCDrive
if (-not $bin.Keeps) {
    Say 'The Recycle Bin on this drive is set to delete files immediately, so nothing was moved.'
    Say 'Turn that off in Recycle Bin > Properties, then run the command again.'
    exit 1
}
# The bin counts hardlinked files in full, even though removing them frees nothing.
$total = [long]0; foreach ($i in $items) { $total += [long]$i.Bytes + [long]$i.SharedBytes }
if ($bin.Capacity) {
    $capacity = $bin.Capacity
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $inBin = [ContextCleaner.Disk]::Measure((Join-Path $script:CCDrive ('$Recycle.Bin\' + $sid)), $null)
    $already = $inBin.Bytes + $inBin.SharedBytes
    if ($total + $already -gt $capacity) {
        Say ('These items total ' + [ContextCleaner.Format]::Bytes($total) + '. The Recycle Bin on ' + $script:CCDrive + ' holds at most ' + [ContextCleaner.Format]::Bytes($capacity) + ' and already has ' + [ContextCleaner.Format]::Bytes($already) + '.')
        Say 'To make room, Windows will permanently delete the oldest items in the bin, so Restore will not work for them.'
        Say 'To avoid that, empty the bin first, or copy fewer items at a time, or raise its size in Recycle Bin > Properties.'
        if (-not $WhatIf -and -not $Yes -and (Read-Host 'Type YES to continue anyway') -cne 'YES') { Say 'Nothing was moved.'; exit 1 }
    }
}

$settings = Get-CCSettings
$running = Get-CCRunning
$started = [datetime]::UtcNow
$moving = [string[]]@($items | ForEach-Object { [string]$_.Path })
# Only projects and worktrees are linked to from other projects.
$projectFolders = @($settings.projectRoots | Where-Object { $_ }) + @(Join-CC $script:CCHome '.codex\worktrees')
$links = if ($moving | Where-Object { $p = $_; $projectFolders | Where-Object { Test-CCInside $p $_ } }) { @(Get-CCProjectLinks $settings) } else { @() }
$moved = @(); $notMoved = @(); $gone = @(); $movedBytes = [long]0
foreach ($entry in $items) {
    $path = [string]$entry.Path
    $item = [pscustomobject]@{ Path = $path; Latest = (ConvertTo-CCUtc $entry.Latest); Rule = $(if ($entry.PSObject.Properties['Rule']) { [string]$entry.Rule } else { $null }) }
    if (-not (Test-Path -LiteralPath $path)) { $gone += $path; Say ('Already gone: ' + $path); continue }
    # Where Windows would delete it at once, it stays.
    $itsBin = Get-CCBin $path
    if (-not $itsBin.Keeps) { $notMoved += [pscustomobject]@{ Path = $path; Why = 'its drive has no Recycle Bin that keeps files' }; Say ('NOT moved: ' + $path + ' (its drive has no Recycle Bin that keeps files)'); continue }
    if ($entry.PSObject.Properties['Paths'] -or $item.Rule -eq 'temp-old') {
        # Old files inside a busy folder. The folder must still be allowed; each file must still be inside it, reached
        # through no link, and untouched since Context Cleaner listed it. Only those files move; the folder stays, even
        # when the list of files is empty: a busy folder is never moved whole.
        $why = if (Test-CCLink $path) { 'a link; left alone' } elseif (-not (Test-CCAllowed $path $settings)) { 'not one Context Cleaner moves' } else { $null }
        if ($why) { $notMoved += [pscustomobject]@{ Path = $path; Why = $why }; Say ('NOT moved: ' + $path + ' (' + $why + ')'); continue }
        $listed = @(if ($entry.PSObject.Properties['Paths']) { $entry.Paths | Where-Object { $_ } | ForEach-Object { [string]$_ } })
        if (-not $listed -or -not (ConvertTo-CCUtc $entry.Latest)) { $notMoved += [pscustomobject]@{ Path = $path; Why = 'no old files left to move' }; Say ('NOT moved: ' + $path + ' (no old files left to move)'); continue }
        $limit = (ConvertTo-CCUtc $entry.Latest).AddSeconds(2)
        $sizes = @{}
        foreach ($f in $listed) {
            if (-not (Test-CCInside $f $path) -or [ContextCleaner.Disk]::ThroughLink($f)) { continue }
            $info = Get-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
            if (-not $info -or $info.PSIsContainer -or ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
            if ($info.LastWriteTimeUtc -gt $limit -or $info.CreationTimeUtc -gt $limit) { continue }
            $sizes[$f] = [long]$info.Length
        }
        $files = [string[]]@($sizes.Keys)
        $total = [long]0; foreach ($v in $sizes.Values) { $total += $v }
        if (-not $files) { $notMoved += [pscustomobject]@{ Path = $path; Why = 'no old files left to move' }; Say ('NOT moved: ' + $path + ' (no old files left to move)'); continue }
        $label = $(if ($files.Count -eq 1) { '1 old file' } else { $files.Count.ToString('N0') + ' old files' })
        if ($WhatIf) { Say ('Would move: ' + $path + ' (' + $label + ', ' + [ContextCleaner.Format]::Bytes($total) + ')'); $moved += $path; $movedBytes += $total; continue }
        for ($i = 0; $i -lt $files.Count; $i += 200) {
            $chunk = [string[]]$files[$i..([math]::Min($i + 199, $files.Count - 1))]
            if ([ContextCleaner.RecycleBin]::SendMany($chunk) -ne 0) {
                foreach ($f in $chunk) { if (Test-Path -LiteralPath $f) { [ContextCleaner.RecycleBin]::SendMany([string[]]@($f)) | Out-Null } }
            }
        }
        $done = [long]0; $count = 0
        foreach ($f in $files) { if (-not (Test-Path -LiteralPath $f)) { $done += $sizes[$f]; $count++ } }
        if ($count) {
            $moved += $path; $movedBytes += $done
            Say ('Moved: ' + $path + ' (' + $(if ($count -eq 1) { '1 old file' } else { $count.ToString('N0') + ' old files' }) + ', ' + [ContextCleaner.Format]::Bytes($done) + $(if ($count -lt $files.Count) { '; ' + ($files.Count - $count) + ' in use stayed' } else { '' }) + ')')
        } else { $notMoved += [pscustomobject]@{ Path = $path; Why = 'its old files are in use' }; Say ('NOT moved: ' + $path + ' (its old files are in use)') }
        continue
    }
    $why = $null
    $made = if ($entry.PSObject.Properties['Made']) { ConvertTo-CCUtc $entry.Made }
    if (Test-CCLink $path) { $why = 'a link; left alone' }
    elseif ($made -and (Get-Item -LiteralPath $path -Force).CreationTimeUtc -ne $made) { $why = 'replaced since you chose it' }
    elseif (Test-CCLinkedInto $path $links $moving) { $why = 'another project links to it' }
    else {
        $reason = Test-CCStillOffered $item $settings $running
        if ($reason) { $why = $reason.Substring(0, 1).ToLower() + $reason.Substring(1) + $(if ($reason -eq 'Changed since the scan') { '; scan again' } else { '' }) }
    }
    if (-not $why) {
        $measured = [ContextCleaner.Disk]::Measure($path, $null); $size = $measured.Bytes
        # Windows deletes what doesn't fit in the bin, so it stays.
        if ($itsBin.Capacity -and ($size + $measured.SharedBytes) -gt $itsBin.Capacity) { $why = 'bigger than the Recycle Bin holds, ' + [ContextCleaner.Format]::Bytes($itsBin.Capacity) }
    }
    if (-not $why) {
        if ($WhatIf) { Say ('Would move: ' + $path + ' (' + [ContextCleaner.Format]::Bytes($size) + ')'); $moved += $path; $movedBytes += $size; continue }
        $code = [ContextCleaner.RecycleBin]::Send($path)
        if (-not (Test-Path -LiteralPath $path)) { $moved += $path; $movedBytes += $size; Say ('Moved: ' + $path); continue }
        $why = if ($code -eq -1) { 'cancelled' } else { 'in use or blocked, code ' + $code }
    }
    $notMoved += [pscustomobject]@{ Path = $path; Why = $why }
    Say ('NOT moved: ' + $path + ' (' + $why + ')')
}

Say ''
$record = [pscustomobject]@{ Plan = $planData.Id; Started = $started.ToString('o'); At = [datetime]::UtcNow.ToString('o'); Bytes = $movedBytes; Count = $items.Count; Moved = $moved; NotMoved = $notMoved; Gone = $gone }
if ($Log) { try { [IO.File]::WriteAllText($Log + '.json', (ConvertTo-Json -InputObject $record -Depth 4), (New-Object Text.UTF8Encoding $false)) } catch { } }
if ($WhatIf) {
    Say ('Would move ' + $moved.Count + ' of ' + $items.Count + ', freeing ' + [ContextCleaner.Format]::Bytes($movedBytes) + ' once the Recycle Bin is emptied. Nothing was moved.')
    exit 0
}
Say ('Moved ' + $moved.Count + ' of ' + $items.Count + ' (' + [ContextCleaner.Format]::Bytes($movedBytes) + ') to the Recycle Bin.' + $(if ($gone) { ' ' + $gone.Count + ' already gone.' }) + $(if ($notMoved) { ' ' + $notMoved.Count + ' not moved.' }))
if ($moved) { Say 'The space comes back when you empty the Recycle Bin. Until then, Put Back in Context Cleaner''s History, or Restore in the bin, puts anything back.' }

New-Item -ItemType Directory -Force -Path $script:CCData | Out-Null
Add-Content -LiteralPath (Join-Path $script:CCData 'history.jsonl') -Value (ConvertTo-Json -InputObject $record -Depth 4 -Compress) -Encoding UTF8


