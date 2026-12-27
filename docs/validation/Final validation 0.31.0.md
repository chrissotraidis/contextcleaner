# Final validation 0.31.0 and Windows 0.2.0

Mac build 75 and Windows 0.2.0, on branch `review-and-move` (from `main` at 0.30.1). Not merged, pushed or published. Chris's ask: clearing space is slow because of the review, agents should be able to help, and the app should show exactly what will go, check it as many times as it can, move it to the Trash itself, and be able to put it back. He empties the Trash. Fixed rules, no model.

## Changed

| Before | Now |
|---|---|
| Tick, copy a command, find a terminal, paste, come back | Tick, review, Move to Trash. Copy as Command is still there |
| What a command would move was a list of paths in a terminal | One sheet: name, full path, size, what it is, what removing it costs, Review first on top, what stays and why at the end |
| Checked at the scan and when copied | Checked at the scan, before the review, and again right before each item moves. New: an item swapped for another since the review stays, and so does one another project links into |
| Put back by hand in Finder or the bin | Put Back for one item or a whole cleanup, after the move or from History. Never replaces anything |
| Agents had to read the app's files | `list`, `propose`, `status`. They can only suggest what the app offers; a person reviews and moves |
| A worktree's ref folder always held it back | It goes if every file in it is the same, byte for byte, in the project's main checkout |
| Windows deleted an item too big for the bin, after its own warning | It stays, with the reason |

## Evidence

| Check | Result |
|---|---|
| Mac test suites | 543 checks pass: Core 31, Detail 46, ScanLimit 33, Planner 21, Discovery 95, Overview 262, Trash 55 (new). The Trash suite uses real git worktrees and the real Trash, and puts everything back: a swapped folder stays, new work after the review keeps a worktree, git still works in a worktree put back, a worktree is forgotten by git only once it's gone for good, and a suggestion the app wouldn't offer is refused |
| Mac window, driven by a script on made-up folders, light and dark | Review, move, result, Put Back, History and a suggestion, each looked at in pictures |
| Mac build | Builds with no warnings, signs, and the DMG verifies |
| Agent commands from the built app, on the real scan (six days old) | `list` gives 276 items, 767.7 GiB; 105 of them, 185.5 GiB, lose nothing. `propose /System/Library` and `list --hours 3` are refused |
| PadMint test builds on Chris's Mac, read only | All 12 found (3 are empty). 8 are only copies; 1 has two changed files in its source and is Review first. Together the 8 are 206 GiB and give back about 89 GiB; a separate small program reading the same disk said about 99, since the app leaves out shared pieces under 1 MiB |
| Full scan with the installed app, and its check on everything that loses nothing | 113 items untouched for a day, giving back about 278 GiB. 7 of them, 6.5 GiB, stay for game or ref files. 31 device install caches couldn't be read from the terminal the check ran in, so that part is unconfirmed; the app itself read them in the scan |
| Windows tests, Windows PowerShell 5.1 in the Parallels VM, STA | 164 checks, 0 failed: putting back whole and never over something new, swapped items, links between projects, bins that don't keep files, and the check before a review |
| Windows window, driven by a script on real folders and the real Recycle Bin | An agent's suggestion of 4 items: reviewed, one changed after the review, 3 moved and the changed one stayed, one put back from the result and the rest from History, all four folders in place at the end. System32 was refused |

## Found while checking

- Windows: the window's tidy-up of missing folders ran during a move, so items put back lost their names and didn't return to the lists. They're now remembered from the review.
- Mac: suggestions were read on a background thread that shared a list with the main one. They're small, so they're read directly.
- A finished test build was first taken for a copy without looking. One of Chris's had two changed files in it, so git is asked about each one.
- Reading git in the test builds changed dates in their `.git` folders, and they looked used today. Those dates no longer count.
- The README named the Mac program wrongly in its agent example, and the scan window still said files are never moved.

## Not checked

- No real folder of Chris's was moved. Every move used folders made for the test, and everything was put back.
- The windows were driven by a script and drawn off screen, not clicked by hand on a desktop. On Windows this ran as the system account, since nobody was signed in to the VM.
- The new rules for PadMint test builds, shared data and git dates are Mac only. Windows wasn't changed or retested for them.
- PowerShell 7 isn't in the VM; GitHub Actions runs the tests on it once this is pushed.
- The pictures in the READMEs still show the previous version.
