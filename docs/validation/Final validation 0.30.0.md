# Final validation 0.30.0 and Windows 0.1.6

Mac build 73 and Windows 0.1.6, on branch `0.30` (from `0.28`, which holds 0.28.0 and 0.29.0); not merged to main, nothing pushed or published. Chris's review with 37 GiB free: game files are only original in each project's ref folder under ~/GitHub, build output can always go, 216 worktrees use 545 GiB, a copy failed with "Nothing copied. Left out 1: 1 changed since the scan", and his movies stay. Scheduled checks stay as they are. See [goal loop 0.30](../GOAL_LOOP_0.30.md).

## Found

| Problem | Fix |
|---|---|
| Any game file anywhere held its folder back: BlueWake 0.12's build folder (16.8 GiB, one 1.36 GiB disc image), DarkPad's `work/angle-build` (13 GiB), every app in `ipad-backups-20261119` (150 GiB), where most game files are copies of ones in ref folders | The ref folders of projects in ~/GitHub and ~/Developer are read (names and sizes; a file is read only when a size matches). A game file with a byte-for-byte copy there (SHA-256), outside what's being moved, or in build output of a project whose ref folder stays, no longer counts. A Codex worktree's project comes from its `.git` file. A project's own ref folder, and anything holding one outside build output, still counts; so does any other game file. The same look runs in the background after a scan and in full before a command is copied |
| A ref-style folder in a backup (an app's `GameData`) held its whole item back, whatever was in it | Outside projects, such a folder is judged by its game files once ref folders are known; inside a project it still counts, except in build output |
| .NET's own ref folders (`packs/Microsoft.NETCore.App.Ref/8.0.31/ref`, `sdk/8.0.425/ref`) inside a PadMint player check counted as a project's ref folder | A ref-style folder in a folder named for a version number says nothing, on both platforms |
| Free Up Space listed items it would then leave out of every command | Once a folder has been looked through, an item known to hold a game file with no copy isn't listed |
| 216 worktrees, judged one item at a time | By project in Free Up Space: a worktree goes with its repository; each group has its tick box, total, and how many worktrees the project has and when the newest was used |
| ~/Library/Caches (70.6 GiB, six caches covered), Rust toolchains, Context Cleaner's own builds (2.6 GiB), Codex task folders right in ~/.codex, a task's work in its visualization folder (12.5 GiB) | All scanned. App caches are Rebuildable; com.apple.… caches are left out; Codex task folders are Review first like scratch |
| A copy left out for a change since the scan offered only a full scan | Scan It Again and Copy: scans only the folders those items are in, then copies again for everything ticked. A game-file hold says the game files have no copy in a ref folder |
| The scan reads a game file's contents now, while README, SECURITY.md and the first-launch facts said it reads only sizes and dates | All three say when a file is read and why |
| The background look walked held folders one at a time: several minutes here | Four at a time, as a scan reads folders |

## Evidence

| Check | Result |
|---|---|
| Mac test suites | 483 checks pass (471 before), 12 new: a backup's copy released and a same-size different file held, a backup's GameData judged by its files, build output in a project and its worktree released, a project's and worktree's ref folder held, build output without a ref folder held, Free Up Space before and after a look, a released build folder's answer and card, By project for a worktree, Codex task folders found and Codex's own left out, app caches, Rust and Context Cleaner builds classified with Apple's caches and media left out, discovery of all three on a fixture home, and .NET's version-folder refs. No compiler warnings |
| Real folders on this Mac, through the same functions | Of 92 scanned folders holding game files, 29 (147 GiB) hold none that can't be had again; 837 game files are byte-for-byte copies of files in ref folders and 3,220 sit in build output. 92 s for all, four at a time, after 31 s reading the ref folders. In `ipad-backups-20261119`, 30 of 41 game files are copies; the other 11 (a Melee disc, `baserom.us.rev0.z64`, GoldenEye ROMs, a Wind Waker mod disc) hold their folders back. Whole worktrees with a ref folder (`kartpad-weekend-0811`) stay held |
| Installed build 73, with the scan from Nov 28 | After the background look: `bluewake-0.12.0-release · build` Safe to remove (17.06 GiB), `darkpad-tv-display · work` Review first as a scratch work folder (13.15 GiB), `kartpad-tv-display · build` Safe to remove (9.05 GiB), the iPad backup's app folders "Looks like a backup", ticked by you. At 1 week, Nothing lost 79.78 GiB in 68 items before and 128.08 GiB in 92 after; Select All 275 rows before and 315 after. The Overview read 137.27 GiB safe, old or rebuildable before and 290.17 GiB after; git's answers, which arrived in the same minutes, account for part of both changes. By project showed "kartpad 43 worktrees, newest used 5 days ago" |
| Windows tests, Windows PowerShell 5.1 in the Parallels VM, STA | 145 checks, 0 failed (134 before), 11 new: the copy and build-output rules, a project's and worktree's ref folder, build output without one, the look without ref folders as before, the scan's answer for a folder whose game files can all be had again, By project for a worktree and a project root, Codex task folders, Rust toolchains, and .NET's version-folder refs. The window's XAML loads and has every control the script uses, By project included |

## Not checked

- Scan It Again and Copy wasn't clicked in the running app, since copying saves a cleanup to History and replaces the clipboard; it was read in code and its parts (a scan of chosen folders, then the copy) are the existing ones. The copy-time walk ran on this Mac's real folders through the same functions, outside the window.
- The Windows window wasn't opened on a desktop, so By project, Scan Again and Move and the scan's new step were read in code and covered by tests, not clicked. PowerShell 7 isn't in the VM.
- No new full scan was run: the installed build worked from the Nov 28 scan, so the new places (app caches, Rust, Codex task folders) show after the next full scan.
- Scheduled checks were left off, as asked.

