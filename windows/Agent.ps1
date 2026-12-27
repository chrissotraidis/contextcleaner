# Context Cleaner, for agents and scripts. Nothing here moves or deletes anything.
#   Agent.ps1 list [-Hours N] [-Json]     What could go to the Recycle Bin, by the app's own rules and its last scan. N is how
#                                         long each must have sat untouched, 12 or more (default 24).
#   Agent.ps1 propose -From NAME [-Note WHY] PATH...
#                                         Suggest items from the list. The person sees them in the app, checked again, and
#                                         decides. With no PATH, reads {"from":"...","items":[{"path":"...","note":"..."}]}
#                                         from standard input.
#   Agent.ps1 status [-Json]              Free space, when the last scan was, and suggestions still waiting.
param([Parameter(Position = 0)][string]$Command = 'help', [int]$Hours = 24, [switch]$Json, [string]$From, [string]$Note, [Parameter(ValueFromRemainingArguments = $true)][string[]]$Paths)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ContextCleaner.Core.ps1')
function Fail([string]$Text) { [Console]::Error.WriteLine($Text); exit 2 }
if (@('list', 'propose', 'status') -notcontains $Command) {
    Get-Content -LiteralPath $PSCommandPath -Encoding UTF8 | Select-Object -First 8 | ForEach-Object { $_ -replace '^# ?', '' }
    exit 0
}
$scan = Get-CCLastScan
if ($Command -eq 'status') {
    $drive = New-Object IO.DriveInfo $script:CCDrive; $waiting = @(Get-CCProposals).Count
    if ($Json) { [pscustomobject]@{ freeBytes = $drive.AvailableFreeSpace; totalBytes = $drive.TotalSize; lastScan = $(if ($scan) { (ConvertTo-CCUtc $scan.FinishedAt).ToString('o') } else { $null }); waitingSuggestions = $waiting } | ConvertTo-Json; exit 0 }
    [ContextCleaner.Format]::Bytes($drive.AvailableFreeSpace) + ' free of ' + [ContextCleaner.Format]::Bytes($drive.TotalSize) + '. Last scan ' + $(if ($scan) { [ContextCleaner.Format]::Ago((ConvertTo-CCUtc $scan.FinishedAt)).ToLower() } else { 'never' }) + '. ' + $waiting + $(if ($waiting -eq 1) { ' suggestion' } else { ' suggestions' }) + ' waiting.'
    exit 0
}
if (-not $scan) { Fail 'Nothing has been scanned yet. Ask the person to open Context Cleaner and choose Scan.' }
if ($Hours -lt 12) { Fail '-Hours needs a number, 12 or more.' }
if ($Command -eq 'list') {
    $items = @(Get-CCOffered $scan $Hours | Where-Object { Test-Path -LiteralPath $_.Path })
    if ($Json) { ConvertTo-Json -InputObject @($items | ForEach-Object { [pscustomobject]@{ path = $_.Path; name = $_.Name; bytes = $_.Bytes; answer = $_.Answer; losesNothing = $_.Answer -ne 'Review first'; why = $_.Reason; detail = $_.Consequence; untouchedSince = $_.Latest.ToString('o') } }) -Depth 3; exit 0 }
    foreach ($i in $items) { @($i.SizeText, $i.Answer, $i.Reason, $i.Path) -join "`t" }
    $free = @($items | Where-Object { $_.Answer -ne 'Review first' })
    [string]$items.Count + ' items, ' + [ContextCleaner.Format]::Bytes([long]($items | Measure-Object Bytes -Sum).Sum) + '. Nothing lost: ' + $free.Count + ', ' + [ContextCleaner.Format]::Bytes([long]($free | Measure-Object Bytes -Sum).Sum) + '.'
    exit 0
}
$given = @($Paths | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ Path = $_; Note = $Note } })
if (-not $given) {
    $data = $null; try { $data = [Console]::In.ReadToEnd() | ConvertFrom-Json } catch { }
    if ($data -and $data.PSObject.Properties['items']) {
        if (-not $From -and $data.PSObject.Properties['from']) { $From = $data.from }
        $given = @($data.items | Where-Object { $_.path } | ForEach-Object { [pscustomobject]@{ Path = [string]$_.path; Note = $(if ($_.PSObject.Properties['note']) { [string]$_.note } else { $Note }) } })
    }
}
if (-not $From -or -not $given) { Fail 'propose needs -From NAME and at least one path from list, or JSON on standard input.' }
$offered = @{}; foreach ($i in Get-CCOffered $scan 12) { $offered[$i.Path.ToLowerInvariant()] = $i }
$refused = @($given | Where-Object { -not $offered.ContainsKey($_.Path.TrimEnd('\').ToLowerInvariant()) })
if ($refused) { Fail (@('Not suggested. Context Cleaner doesn''t offer these; choose from list -Hours 12:') + @($refused | ForEach-Object { '  ' + $_.Path }) -join [Environment]::NewLine) }
$rows = @($given | ForEach-Object { [pscustomobject]@{ Path = $offered[$_.Path.TrimEnd('\').ToLowerInvariant()].Path; Note = $(if ($_.Note) { $_.Note.Substring(0, [math]::Min(600, $_.Note.Length)) } else { $null }) } })
Save-CCProposal $From.Substring(0, [math]::Min(60, $From.Length)) $rows
$bytes = [long]0; foreach ($r in $rows) { $bytes += $offered[$r.Path.ToLowerInvariant()].Bytes }
'Suggested ' + $rows.Count + $(if ($rows.Count -eq 1) { ' item, ' } else { ' items, ' }) + [ContextCleaner.Format]::Bytes($bytes) + '. The person decides in Context Cleaner; nothing has moved.'
