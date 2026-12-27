# Changelog

What changed in each release. Each version's [validation record](validation) says what was checked, and on what.

## 0.31.0 and Windows 0.2.0 (built, not published)

One review, then the app moves it to the Trash. You empty the Trash. On the Mac and on Windows.

- **Move to Trash, from the app.** No command to paste. Context Cleaner checks every item, shows exactly what will go (name, full path, size, what it is, what removing it costs), and moves what you approve. Review first items come first and ask you to confirm you've looked. What stays, and why, is at the end. Copy as Command is still there.
- **Checked three times.** At the scan, before the review, and right before each item moves. New reasons to stay: something else has taken the reviewed item's place, or another project links into it.
- **Put Back.** One item or a whole cleanup, right after the move or later from History, until you empty the Trash. It never replaces anything. A git worktree that is put back works as before.
- **The Overview says what you'd get back.** On the Mac, "Get 236 GiB back and lose nothing", with free space now and after, the biggest kinds in order, and a review for each kind or for all of it. A long review is grouped the same way, each group with its own tick box.
- **Old PadMint test builds are found where releases keep them (Mac).** `padmint-player-check.*` folders were only found in the temporary folder. The ones kept in a project's `private` folder held it back instead, because their downloaded `ref` folder looked like your own game files. Each is now scanned on its own and is Rebuildable, unless git shows changes, commits or stashes in its source, or it holds something PadMint doesn't make: then it's Review first and says why. A game file inside with no kept copy still keeps it in place.
- **Space that comes back, not sizes added up (Mac).** Builds made from each other share data on disk: eight test builds of 206 GiB give back about 89. The Overview, Free Up Space and the review now count shared data once, and only when its last copy goes.
- **Running git isn't using a folder (Mac).** Dates in a `.git` folder at any depth no longer count, so a `git status` in a copy inside a folder doesn't make it look used today.
- **Agents can suggest, and only that.** `scan`, `list`, `propose` and `status`, from the app's own program on the Mac (on Windows, `scan` is `ContextCleaner.ps1 -Scan`) and `Agent.ps1` on Windows. Only items the app offers are accepted, and a suggestion goes through the same checks and review. Fixed rules decide everything; no model is used.
- **A worktree's own ref folder no longer holds it back when it's a copy.** If every file in it is byte for byte the same in the project's main checkout, the worktree can go. One different or missing file and it stays.
- **Windows: nothing too big for the Recycle Bin is moved.** Windows deletes such an item for good, so it now stays, with the reason. Each drive's own bin is checked.
- Validation: 543 checks on the Mac and 164 on Windows. See the [validation record](validation/Final%20validation%200.31.0.md).

## 0.30.1

Reconciles 0.28.0–0.30.0 with `main` and brings both sets of fixes together.

- **"Nothing copied" no longer stays in the footer after you scan again.** When every ticked folder was left out of a Trash command, for example because it changed since the scan, the footer said "Nothing copied. Left out 1: 1 changed since the scan. Scan again, then try once more." That line stayed on every page after the new scan finished, until you copied something else or an hour passed, so it looked like the new scan had failed too. A scan you start now clears it. History still lists what was left out and why.
- **Finished PadMint player checks are found even when the temporary folder is too big to scan whole.** Each `padmint-player-check.*` folder is now also scanned on its own and, once untouched for the time you chose, listed whole as Rebuildable, "Finished PadMint player check", without game-file checks holding it back even when scanned on its own. Before, they were found only inside a full scan of the temporary folder. Here 53 checks made it 180 GiB and 3.3 million files: a full scan still read it (108 seconds of its 300, under its 5 million entries), but a few dozen more checks would pass that limit, and the quick priority scan (100,000 entries) never reads it. One an app has open isn't listed, and nothing inside one is offered piece by piece.
- **Development build staging and tests.** `build-version.sh` stages builds inside `.noindex` folders so Spotlight lists only the installed app, and `test-preserving.sh` resolves symlinked output directories (such as `/tmp`) to their real path.
- Validation: 486 Mac checks pass (`./test-preserving.sh`, 0 compiler warnings).

## 0.30.0 and Windows 0.1.6 (built, not published)

Finding what can really go, on a disk with 37 GiB free. On the Mac and on Windows.

- **Copies and build output of game files can go; originals never.** Since 0.28 any folder holding a ROM or disc image was held back, wherever it was. Here that kept BlueWake 0.12's 17 GiB build folder, DarkPad's 13 GiB work folder and every app in a 150 GiB iPad backup out of every command. Context Cleaner now reads the ref folders of your projects in ~/GitHub and ~/Developer, and a game file stops holding its folder back when one of them holds a byte-for-byte copy (the same size, then the same SHA-256), or when it sits in build output (build, generated, out, dist, obj, .cxx, …-build) of a project whose ref folder stays. A Codex worktree's project is read from its .git file. A project's own ref folder is never moved, nor anything holding one outside build output, and a game file with neither a copy nor a build behind it holds its folder back as before. The look runs in the background after a scan, four folders at a time, and again in full before a command is copied. Free Up Space no longer lists an item known to hold a game file with no copy, since a command would leave it out. Here, at 1 week, Nothing lost went from 79.8 GiB to 128.1 GiB; in the iPad backup 30 of 41 game files are copies, and the other 11 (a Melee disc, patched and modded ROMs) hold their folders back. .NET's own ref folders (packs/…/8.0.31/ref) no longer count as a project's.
- **By project.** Free Up Space groups by project: a Codex worktree goes with the repository it came from, and each group says how many worktrees the project has and when the newest was used ("kartpad 43 worktrees, newest used 5 days ago"), with its own tick box.
- **More places.** Apps' caches in ~/Library/Caches (here Counterpart's 42 GiB of models and prompt cache, browsers, MacWhisper; Apple's own are left alone), Rust toolchains and Cargo's registry, Context Cleaner's own builds from source, folders Codex tasks left right in ~/.codex (release-work, issue-investigations, …-evidence) and a task's work in its visualization folder (12.5 GiB here). Movies, Music and Pictures stay out.
- **A copy that leaves out what changed can be put right.** "Left out 1: 1 changed since the scan" now comes with Scan It Again and Copy, which scans only the folders those items are in, then copies the command again for everything ticked. A game file with no copy in a ref folder says so.
- **Windows 0.1.6, the same.** The scan and the mover use the ref folders under each project root the same way; Free Up Space has By project; Codex task folders, a task's visualization work and Rust toolchains are places; a move that leaves items out because they changed offers Scan Again and Move.
- **What a scan reads.** To tell a copy from an original, it reads a disc image or ROM when a project's ref folder has a file of the same size. README, SECURITY.md and the first-launch facts say so.
- Validation: see the [validation record](validation/Final%20validation%200.30.0.md).

## 0.29.0 (built, not published)

Seeing what's left to decide, on a disk with 45 GiB free.

- **The Overview says what a shorter time adds.** Its Free Up Space card counted only what had sat untouched for the chosen time: here 4 GiB at 3 months, while Codex work from the last few weeks filled the disk. It now adds "Untouched for 1 week adds 514 GiB" and "1 day adds…", one click from Free Up Space at that time, as Free Up Space itself already did.
- **Review first says why, in groups.** With Review first chosen in Folders, the panel lists the reasons behind its 1.19 TiB, each with its count and size and every byte counted once, as in the tile: here Holds game files 272 GiB in 34 folders, Whole computer 248 GiB, Not in git 168 GiB. Click one to list only those folders. Search now matches a folder's reason too.
- **An older dated backup points at the newer one.** A backup named for its date (ipad-backups-20261114) with a newer one of the same name beside it (ipad-backups-20261119) reads "Newer one beside it", and its card names the newer one and its date. It's still Review first and still never ticked for you; game files inside still keep it out of any command.
- Validation: 471 checks pass, two of them new for dated backups. The installed build showed the new card links, reasons and backup note on this Mac's own scans.

## 0.28.0 and Windows 0.1.5

Game files stay put, Context Cleaner keeps itself up to date, and every row says what it is. On the Mac and on Windows.

- **Game files are protected wherever they are.** Ref folders were safe since 0.26, but game data sits elsewhere too. Here, Melee disc images were in a worktree's `artifacts` folder, which Free Up Space offered as "Not in git", Zelda ROMs (`.v64`) in a `work` folder, and `.z64` files in a Codex task folder. A folder whose files include disc images or ROMs (`.iso`, `.rvz`, `.wbfs`, `.z64`, `.v64`, `.sfc`, `.gba`, `.nds`, `.cue`, `.chd`, `.mpq`, `.wad` and similar) now says "Holds game files" and is never offered whole. Items inside it are offered one by one, marked "May hold game files" and never ticked for you, and a game file itself is never offered. Just before any command is copied, every ticked item is walked again at any depth, four at a time: one holding game files, or a folder named `ref`, `refs`, `reference`, `original`, `roms` or `isos`, is left out, and so is one too big to walk in time or with a folder inside that can't be read. Inside folders tools fill (`node_modules`, `_deps`, `vendor`, `third_party`, `tests`, .NET's `obj`, `CMakeFiles`, a library's `docs/reference`) a ref-style name says nothing and doesn't count, so a ticked `node_modules` or a build folder isn't held back; game files there still count. A `.cue` sheet counts with a track (`.bin`, `.img`) beside it, and the track with it; test sheets with no disc don't. A finished PadMint player check stays Rebuildable. `roms`, `isos` and `gamedata` folders in a project are now kept like `ref`.
- **Updates on their own.** Once a day Context Cleaner reads GitHub's list of releases and takes the newest Mac one. A newer one is downloaded, checked against the release's SHA256SUMS.txt (a release without one is never installed) and its code signature (an Apple-issued certificate of the same developer as the app you have), and installed when you quit or choose Restart Now; the old version goes to the Trash. Only a download that passed every check is kept, and the swap replaces only the build that was running. Settings › General › Updates shows what was found and turns it off. It's the app's only network use. From this version on, publishing a release on GitHub is how an update reaches you.
- **"47 need Full Disk Access" instead of "47 couldn't be scanned".** Those 47 are iPhone install caches inside Apple's CoreDevice folder, which macOS lets only Full Disk Access read. Everywhere a count shows, folders macOS keeps private are counted apart, in orange ("1 needs", "47 need"), and the Couldn't Scan page says your terminal needs Full Disk Access too to move them.
- **What a shorter time adds.** Free Up Space says what choosing 1 week or 1 day would add, and how much of that loses nothing, with one click to switch. Here 1 month hid most of the rebuildable build output in worktrees you used this month.
- **Every row explains itself.** A chevron on each Free Up Space row opens why it's listed, what removing it costs, and what's inside it: the biggest items with sizes and dates, and the kinds of file that fill it. Game files inside are called out.
- **Windows 0.1.5, the same.** (0.1.4 was published on its own; see below.) A scan counts game files and ref-style folders in every folder it measures, with the same exceptions for folders tools fill and the same `.cue` rule; such a folder is Review first, "Holds game files", and never offered. Just before anything moves, the mover looks through each item again and leaves out one holding game files or a ref, roms or isos folder, or too big to look through in time, and a disc image or ROM is never among a Temp folder's old files. Free Up Space says what 1 week or 1 day would add. Each row's tooltip says what it is, what removing it costs and where it is. Updates: once a day it checks GitHub for a newer Windows release, which must match the SHA-256 its release lists (the Windows app isn't code-signed), and installs it when you close the window or choose Restart Now in the message bar or Settings, putting the old files back if copying fails and the old ones in the Recycle Bin. Check Now asks even while updates are off. A Temp folder something still writes to is offered for its old files only, and is never moved whole, even once those files are gone.

## Windows 0.1.4

Everything else says what each folder is and when it last changed, as on the Mac.

- **Every Everything else row says when it last changed.** "Not a known place, untouched 2 years" instead of only "Not a known place".
- **Big Windows places with no rule say what they are, and how to get space back.** Program Files and your own apps folder are Installed apps (Settings > Apps > Installed apps, sorted by size); Plex Media Server's folder is its library, with Plex's Clean Bundles, Optimize Database and Empty Trash; Chrome, Brave and Firefox folders are browser data (Ctrl+Shift+Delete); ProgramData is app data shared by everyone. Here that named 73 GB that read "Not a known place".
- **Go's module cache and ccache**, the two caches the Mac added in 0.27.0 that Windows didn't have yet.
- Includes Windows 0.1.2 and 0.1.3, which were never released on their own: ref folders are kept, a size filter that hides everything offers Show All Sizes, and folders that tell what they are say so.
- Validation: 116 checks on Windows PowerShell 5.1 and PowerShell 7; a real scan on Windows 11 Pro, and the installed build showed the new rows and cards.

## 0.27.0 and Windows 0.1.3

Finding more to remove, and saying what everything is.

- **Folders Codex made in your home folder are scanned.** Codex tasks leave folders right in your home folder: release checks, device backups, test runs, Wine bottles. They sat in Everything else as names with sizes; here that was 16 folders and 228 GiB, including a 184 GiB folder of backups that never showed up because it was too big to size in time. macOS records which app made each folder, so Context Cleaner learns Codex's mark from folders only Codex makes (worktrees, scratch, tasks; at least three must agree) and finds the rest. They're scanned item by item, like a folder you Track: what inside has sat untouched is listed in Free Up Space as Left by a Codex task, and backups as backups, which Select All never ticks. The folders themselves are never in a command, since a command never moves a folder right in your home folder. Their card says Codex made them and what they are: "A release check of BlueWake 0.12", "7 backups, the newest from Sep 3".
- **Everything else says what each folder is.** Every row says when it last changed and whether Codex made it. A folder no rule covers is described from what's inside it: a release check, a Wine bottle, how many backups and how new, or what fills it ("Mostly checks (60 GiB)"). A folder too big to size this time keeps its last known size, marked ≈, and its place in the list, instead of sinking to the bottom with no size.
- **What fills each simulator.** A simulator's card lists its apps, biggest first, with the installed build and the app's data apart, read from Xcode's own metadata. Here one iPhone simulator held an 11 GiB TribesPad build and 12 GiB of GalaxyPad and KartPad data. Right-click an app to copy `xcrun simctl uninstall` for it, or copy `xcrun simctl erase` to empty the device and keep it. The Devices card adds each app up across every simulator, and two installs of one game under different identifiers are told apart: here NightPad was on one iPad twice, an old and a new identifier with 3.9 GiB of data each.
- **Couldn't Scan explains folders macOS keeps private.** 46 identical red rows were iPhone install caches inside Apple CoreDevice's folder, which macOS lets only Full Disk Access read. The page now says so once, with what they held when last read (49 GiB here, Safe to remove once readable), Allow Access… and Stop Checking These. A blocked folder's card shows its last known size.
- **More caches.** pnpm's package store, Bun, NuGet, Go's module and build caches, and ccache, each with its own clean command. Here that's about 13 GiB.
- **A size filter that hides everything says so.** "Nothing 10 GiB or bigger" now adds what the smaller items come to, with Show All Sizes, on the Mac and on Windows.
- **Context Cleaner no longer counts itself as an app using a folder.** A scan that started while Everything else was being sized saw Context Cleaner's own reads, called that folder "Open in ContextCleaner at last scan" and kept what's inside out of Free Up Space.
- **Windows:** Everything else folders say what they are when their name or contents tell (a release check, how many backups and how new, the folders inside), instead of only "Not a known place".

## 0.26.0 and Windows 0.1.2

Ref folders are kept, and ticked simulators go in the command.

- **A project's ref folder is Not for the Trash.** Projects keep files you supplied to build them in `ref` (or `refs`, `reference`, `references`, `original`, `originals`): original game data, disc files. Git doesn't keep them and nothing downloads them again, yet they were Review first, "Not in git", and Free Up Space listed them once untouched; Oldest first started with them. Now they, and anything inside them, are Not for the Trash with "Needed to build" and the project's name. Select All, Free Up Space and every copied command leave them out, and a command also leaves out a project folder with one inside ("Holds files a project needs to build"). To remove one, open it in Finder, look, and delete it yourself. On Windows the same folders are Not for the Recycle Bin and a move leaves them out.
- **Tick several simulators and copy one command.** A test device Xcode lists used to be left out of a multi-folder command as a place "you remove in its own app". The command now removes each one with Xcode's own `xcrun simctl delete`, after the folders, and says what it did for each. Xcode refuses a device that's running.
- **Sorting says what it does.** Clicking a column header names the order in the Sort menu (Oldest use first, Smallest first, Safest first…) instead of Custom, and Size sorted smallest first no longer reads Biggest first. Rows that tie, such as many "3 months ago", go biggest first.

## 0.25.1 and Windows 0.1.1

Free Up Space, on the Mac and on Windows.

- **Untouched for means untouched for.** On the Mac, two kinds of item ignored it: a finished PadMint player check was listed an hour after it ran whatever you chose (here a 19 GiB one, untouched 11 hours, under 1 week), and Safe to remove folders went by their own rule. Both now follow the time you choose, Safe folders by their last use.
- **Oldest first.** Beside Biggest first and By kind: what has sat untouched longest goes on top, biggest first among equals.
- **At least 1 or 10 GB.** A size filter leaves out the small items, so a long list comes down to what's worth your time. The counts, Select All and the headline follow it; Overview still counts every size.
- **1 month and 3 months** join Untouched for (Windows had 30 days; it's now 1 month, with 3 months added).
- **Ages read the same on both.** Windows wrote every age in days (untouched 889 days); like the Mac it now says weeks, months, and years past two years.


## Windows 0.1.0

Context Cleaner on Windows 10 and 11, with the Mac app's answers, safety rules and pages, and what Windows needs on top.

- **Move to Recycle Bin, in the window.** No command to copy or terminal to open: tick what you want gone and choose Move to Recycle Bin (or press Delete). A dialog lists the items, flags Review first ones, and says Move Anyway when the Recycle Bin would overflow and Windows would permanently delete older things. Each item is checked again and moved with progress, then the dialog shows what moved, what stayed and why. It runs the same checked script a copied command runs; Copy as Command Instead is still in the … menu.
- **Nothing to install.** It runs on Windows PowerShell 5.1, which every Windows has, and on PowerShell 7. Double-click `Context Cleaner.cmd`, or add a Start menu shortcut in Settings.
- **Every Mac page.** Overview with free space over time and one bar for the drive; Free Up Space with Untouched for, Nothing lost and Review first, Biggest first or By kind, and one move; Folders with answer tiles, search, sorting, several folders at once and a card with size over time and your note; Watchlist, Ignored, Couldn't Scan with Scan These Again, History and Settings. Right-click any folder to scan it again, watch it, call its growth normal, be reminded tomorrow, ignore, track or stop scanning it.
- **Feels like a Windows app.** Opens where you left it, back and forward with Alt+arrows and the mouse's side buttons, scan progress on the taskbar button, a sidebar that collapses to icons, high-contrast themes, and names for screen readers.
- **Looks like Windows 11.** Mica, a dark or light title bar, your accent color and light or dark mode, following Windows as it changes.
- **Windows places.** WSL distributions (with Look Inside) and Docker Desktop disks, every Steam library, DirectX, NVIDIA and AMD shader caches, crash dumps and error reports, Windows Update downloads, Windows.old, Codex runtimes, and package caches from npm to Cargo.
- **Old files in a busy folder.** As on the Mac, a Temp folder something still writes to offers the files in it that have sat untouched, and only those move. Here that was the Remote Desktop client's trace files, which grew by about 5 GB a day.
- **Games say when you last played them**, from Steam's own records ("never played", "last played Mar 2024"), and each card has Uninstall in Steam, which asks in Steam before it removes anything.
- **Quick to scan.** About 700,000 files in 23 s here: every core measures from one shared list of folders, and Temp's thousands of small items are sized in one pass.
- **Move instead of delete.** With room on another drive, a game's card says how Steam moves it there and the WSL card gives `wsl --manage <distro> --move`. Their disks' cards give Microsoft's steps to hand space back after deleting inside them.
- **The Recycle Bin.** A move puts items there, refuses a bin set to delete at once, and asks before a selection bigger than the bin would make Windows permanently delete older things. Overview and Free Up Space show what's waiting in it now, asked of Windows each time, so emptying the bin shows as soon as you come back.
- **Checked moves.** Each item is checked again when you choose Move and when it moves: gone, a link or junction anywhere on its path, a program running from it, a worktree git no longer vouches for, or changed since the scan. Hardlinked files count once, so a size is what removing it frees.
- **Git decides what's output, as on the Mac.** `build` is output by name; `out`, `dist`, `target` and other build-like folders count only when the project's git ignores them, and are Review first in a folder without git, without Git installed, or in a repository git can't read. A big folder a project's git ignores that isn't build output is listed as Not in git, only on this PC.
- **Daily scan** through Task Scheduler (optional, sizes only), and tests that run on both PowerShell versions in GitHub Actions.

## 0.25.0

- **Look Inside Windows.** A running Windows machine in Parallels was a 240 GiB box Context Cleaner couldn't open. Its card now lists the biggest folders on Windows' drives and in each user folder, biggest first, with when each was made, plus Windows Update's downloads, and says how much of it is outside Windows, its apps and their data. It asks through Parallels Tools, reads sizes only, works in any Windows language, and saves nothing. On this Mac it found about 210 GiB of old build and test folders inside Windows.
- **BitLocker-aware advice.** Windows 11 encrypts its drive with BitLocker, so nothing on the Mac, Parallels' Reclaim Disk Space estimate included, can see what's free inside. Context Cleaner now recognizes a BitLocker drive and stops quoting that estimate. It says what works instead: delete files inside Windows, then run Optimize Drives there, and Parallels gives the space back to the Mac right away (checked here: a 2 GiB file written, deleted and trimmed left the image smaller than before).
- **Answers settle sooner after launch.** Git was asked about each project one after another; now several at a time. Here the projects' part fell from 74 s to 4 s for 80 projects, and the whole read from 84 s to 33 s after launch.
- **Overview says when its totals are still settling.** For the first minute or two after launch, while git is asked about every project, nothing in a project counts as safe yet; here the totals then rose from 127 GiB to 236 GiB with no note. Overview now says it's still asking git, as Free Up Space already did.
- **A Parallels drive is never moved.** A machine can keep a drive in another folder; here a Codex worktree held a 36 GiB second drive for Windows 11. With the machine suspended, nothing had it open, so ticking that worktree and copying a command would have broken the machine. Any folder holding a drive a Parallels machine uses, including machines Parallels keeps outside ~/Parallels, is now Not for the Trash ("Drive of Windows 11") and refused when a command is copied.
- **The machine's card lists drives kept elsewhere** and, for a drive that isn't encrypted, Parallels' own estimate of what Reclaim Disk Space frees while the machine is stopped or suspended.
- **"Not running now"**, on the row and the card, for a machine that was running at the last scan but isn't any more.

## 0.24.0

Finding more to delete, and more over time.

- **Track a folder from Everything else.** Each folder there has a Track button. It adds the folder to Your folders and scans it at once, and from then on what sits untouched inside it shows in Free Up Space, item by item, as Review first. The folder itself is never offered whole, and in a folder of backups every item is marked a backup and never auto-ticked.
- **Codex work folders.** ~BT~~/.codex/work~BT~ and every ~BT~work-…~BT~ folder beside it are scanned like Codex scratch, a new one included.
- **Android SDK, item by item.** Each emulator system image and NDK version is its own row. A system image no emulator uses is Safe to remove. One an emulator uses names that emulator and is never suggested: delete the emulator in Android Studio first. On the Mac this was built on, that's 13 GiB Safe to remove.
- **Free Up Space says when it's still reading git.** For the first minutes after launch, folders only on this Mac (Not in git) aren't listed yet; it now says so.

## 0.23.3

A cleaner look, from going over every page.

- **One status line.** After a scan, Overview and Free Up Space showed the scan's result and the status line under it, with counts that didn't quite match. They show one line now: "Scanned 26 minutes ago · 705 folders · 51 not scanned yet · 22 growing". Other pages still show the result, and a stopped scan or folders that couldn't be read show everywhere.
- **Two totals that say what they count.** Overview's map says how much is safe, old or rebuildable; the card below says how much has sat untouched for your chosen time. The line under the map's total isn't cut off any more.
- **Quieter rows.** Rows say when a size was measured only when it's over a day old ("measured 3 days ago"), instead of "size from in the last hour" under nearly every row.
- **A running virtual machine says so.** "Running at last scan" instead of "Open in Parallels Desktop at last scan". A Parallels machine with no window open can still be running and holding memory.
- **Small fixes.** "Downloads", not "Downloads · Downloads". History says "Moved all 9" only when nothing was left out.

## 0.23.2

- **By kind keeps older PadMint versions together.** The label held the newer version's name, so each older version was its own group. They're one group now, with one tick box.
- **Plainer about ticking.** Review first items in Free Up Space start unticked; Select All includes them, and copying any of them asks first.

## 0.23.1

- **Git repositories copy again after a scan.** 0.23.0 stopped counting a folder's `.git` when deciding when it was last used, but the recheck before copying still counted it. After a new scan, a folder that is itself a repository, such as an older PadMint version or a cloned Codex scratch folder, would be left out as "changed since the scan" whenever any tool had run git in it. The recheck now uses the same rule.

## 0.23.0

On a disk 98% full, Free Up Space offered almost nothing while Review first held 1.37 TiB. Most of it was folders Context Cleaner already knew git ignores and nothing had touched for weeks, but it never offered them.

- **Not in git folders are offered.** A folder git ignores that isn't build output, such as a downloaded `ref/`, `artifacts/` or `external/`, is listed in Free Up Space once nothing has touched it for your Untouched for time, labeled "Not in git, only on this Mac". While one is still in use, the untouched items inside it are listed instead. They stay Review first: they start unticked, and copying any of them asks first. On the Mac this was built on, the 3-day list went to 521 GiB (479 GiB of it Review first), the 1-week list from nothing to 251 GiB, and the two places below add 166 GiB more after a scan.
- **Two more places are scanned.** `~/.codex/private`, where Codex tasks keep release candidates and validation runs out of git (81 GiB here), is treated like Codex scratch. `~/.padmint/games` holds one folder per game version PadMint built (97 GiB here): each version, its build folders, and the folders git ignores inside it.
- **Older PadMint versions say so.** A game version with a newer one beside it (kartpad-v0.7.8 next to kartpad-v0.8.3) is Review first, labeled "Older PadMint version", and listed once untouched. PadMint builds the latest release and downloads an older one again only if you build it. Game files you gave PadMint may be inside, so it stays Review first.
- **Ticking several folders no longer loses them.** In Folders, ticks could vanish two ways. The list itself kept its own, older idea of what was selected and reported it when the window became active or the list reloaded, wiping the ticks. And the selection bar appeared when a second folder was ticked, pushing the list down a row, so a quick third click landed beside a box and replaced every tick with that one row. Now only a click or key press can take ticks away, the bar is always there, and with two or more ticked, a plain click on a row ticks it too. Untick with the box or Command-click; Clear starts over.
- **Running git isn't using a project.** A `.git` folder changes whenever any tool runs git, which made a project folder look used today. Its date no longer counts; commits still do, from git. A `.git` folder is never listed as an item to remove.
- **Next.js and .NET build folders.** `.next` and `obj` inside a project are build output, so Rebuildable.
- **One Review first total.** Filtered to one answer, the panel on the right shows the same total as its tile.
- **No item twice.** A folder measured on its own is never listed again as an item inside the folder holding it.

## 0.22.3

- **Finished PadMint player checks are offered.** PadMint's `scripts/player-check.sh` leaves a folder of about 20 GiB in your temporary folder for every run and asks you to delete it. Temporary items used to wait 3 days before counting as old, so a check that finished yesterday never showed up. Once nothing has touched one for an hour and no app has it open, it's listed in Free Up Space as Rebuildable, whatever the Untouched for setting: running the check again makes it again. On the Mac this was built on, that was 62.8 GiB.
- **Scan These Again.** Under Couldn't Scan, one button reads every folder that failed again, instead of Try Again on each row.

## 0.22.2

- **"Part of it couldn't be read" on hundreds of folders is fixed.** Each time Context Cleaner asked git about a project, it left the connection to git open for a while. A Mac with hundreds of projects and Codex worktrees ran out of open files mid-scan, and every folder after that failed with "Too many open files": 255 of 258 in one scan. Connections now close as soon as git answers, and the app allows itself more open files.
- **Everything else saves again.** The same shortage made "The look inside Everything else couldn't be saved" appear. It also no longer looks inside Everything else while a scan is running.
- **Terminal prompts.** Settings › General says how to stop macOS asking every time whether your terminal may access data from other apps: turn on Full Disk Access for it.

## 0.22.1

From people trying it on their own Macs.

- **Claude Code's scratchpads are scanned.** Claude Code has its agents write temporary files under `/private/tmp/claude-…`, one folder per project, and they stay until the Mac restarts. A Rust build left there (7.2 GB) never showed up. Each project's scratchpads are now listed under AI tools: Safe to remove once nothing has used them for 3 days, Review first before that.
- **`~/Developer` is a projects folder.** It's scanned like `~/GitHub`: build folders, big folders git ignores, and each project sized on its own in Everything else. Xcode's `~/Library/Developer` isn't mistaken for it.
- **Change Places… goes where you'd expect.** In the scan window, it now opens Settings › Coverage with Your folders open, where you add a folder.

## 0.22.0

On a nearly full disk, Context Cleaner could miss the folder filling it and show sizes bigger than the disk. This release finds those folders and counts space the way the disk does.

- **Big folders git ignores are found.** Inside each project in `~/GitHub` and each Codex worktree, any folder of 500 MB or more that git ignores is now measured on its own: an agent's `docs/artifacts`, a downloaded `ref/`, a `build-macos`. Build folders by name (build-*, out, dist, target, node_modules, .build, DerivedData) are Rebuildable. Anything else is Review first, "Not in git": no commit has a copy.
- **Clones count once.** APFS clones share their space, and each reports all of it, so a folder of clones could look several times bigger than the space removing it frees. Sizes now count shared space once. No folder or total is shown bigger than the space the disk has in use.
- **Blocked git says so.** When Xcode's license isn't accepted, git refuses to run and every project check quietly came back unknown. Context Cleaner now uses the Command Line Tools' git if that works, and otherwise says project checks are off, with the command that turns them back on.
- **Everything else names what's in it.** When Everything else is a quarter of the used space or grows 2 GiB a day, Context Cleaner looks inside it on its own, at most every six hours, now listing each project in `~/GitHub` separately. The overview names the biggest place and the one that grew most, with a link to look inside. These sizes are kept only to show growth.

## 0.21.8

A full audit of the fallbacks in every file that decides: each place a failed read or missing answer turns into a default was checked for whether that default could make something look removable. Three could.

- **The check before copying** counted only a folder's own date when it couldn't open the folder, or one inside it. Either now counts as changed. Parts kept only in iCloud, or removed a moment ago, still pass.
- **A worktree whose repository git can't name** was treated as keeping everything. It's now Review first, "Repository unknown".
- **A worktree's link to its repository** that couldn't be checked counted as gone. Only a link that's really missing does now.

## 0.21.7

A check of every place Context Cleaner reads folders or asks git, for the same kind of mistake as 0.21.6: an error read as "nothing there".

- **Git not answering means unknown.** If git timed out listing a repository's stashes or worktrees, they counted as none, so a stash could go unnoticed or a repository other worktrees use could look removable. Either now makes it "Backup unknown".
- **Unreadable means changed.** The check before a Trash command treated a folder it couldn't read inside as unchanged. It now leaves that folder out. A part kept only in iCloud can't change on this Mac and still passes.
- **Copies must match completely.** The test that a worktree's ignored inputs are copies of the main repository's counted a folder it couldn't read as matching, and ignored empty folders. Both now mean not the same.
- **Folders removed mid-scan.** A folder a task deletes while it's read is skipped, and if the whole folder goes, it's gone, not unreadable.

## 0.21.6

- **iCloud folders no longer look blocked.** With iCloud Drive's Desktop & Documents on, macOS keeps old items only in iCloud. Context Cleaner never downloads them, and a folder holding one showed under Couldn't Scan as "macOS blocked access", where Full Disk Access can't help. Those folders are now measured, and the iCloud-only part is noted in Details. It takes no space on this Mac.
- **Never "Empty" by mistake.** A folder whose contents are only in iCloud lists no files. It's now "In iCloud only" and Not for the Trash, because moving it would remove it from iCloud too.
- **The right fix for each problem.** Only a folder macOS actually protects shows "macOS blocked access" and the Full Disk Access steps. Other read errors say part of the folder couldn't be read and offer Try Again. A folder a task removes mid-scan is skipped.

## 0.21.5

- **Tick boxes keep up in Free Up Space.** Ticking a group, Select All or Clear changed the selection, but the boxes on the rows below could stay as they were until you scrolled. Each row now redraws whenever the selection changes, however it changed.
- A new 42-second video shows the current app on made-up demo folders.

## 0.21.4

A tidy-up of the code, with no change to what the app decides.

- **Less code.** Nine unused pieces and an old developer tool that was never built are gone. Six copies of the same parallel loop are one function, which also returns at once for an empty list instead of relying on an unguaranteed pointer. Copying, Show in Finder, Open Trash and the Full Disk Access link each have one function, used by every button.
- **Easier to read.** The longest lines are split, a five-way nested choice is a plain function, and the two charts share one axis.
- **Right words when a list is empty.** The Watchlist named a menu item that doesn't exist ("Add to Watchlist"; it's Watch for Growth), and Ignored suggested a filter it doesn't have.

## 0.21.3

A last pass on first use, full disks and odd names.

- **Saves land whole or not at all.** On a full disk, a save could leave a half-written file, and the app then warned about an unreadable scan at every launch. Each save now goes to a temporary file first and is moved into place only when complete, still never replacing anything.
- **"No scan yet" after a scan.** A Mac with fewer than 20 scanned folders never counted a scan as full. A full scan is now known by what it covered.
- **Names show in full.** A folder name with a newline or an invisible character showed cut off; such characters now show as "?". These names are still never put in a command.
- **Plainer reasons** for items left out: "not allowed in a command" and "not checked for open files".
- The scan sheet no longer draws a size bar before anything is measured. No compiler warnings.

## 0.21.2

A second security and reliability pass.

- **Changes deep inside count.** Copying checked only a folder's own date and the items directly inside it, so a task still writing three levels down went unnoticed. The check now reads the whole folder, within limits, the way a scan does.
- **Projects from Everything else are checked again.** Copying a backed-up project now asks git again and compares its date, as Clean worktrees already did.
- **No open-file check, no command.** If Context Cleaner can't see which files apps have open, it copies nothing and says why. An item with no date from the scan counts as changed.
- **Telling git a worktree is gone** happens only in a real repository in your home folder, with fsmonitor and hooks off.
- **Scans are about a tenth the size.** Every open file inside every folder was saved with each scan, about 10 MB a time. Now it's one line per app and item. Older scans are read the same compact way, so the app loads faster and uses less memory; their files aren't rewritten.

## 0.21.1

A security and reliability pass. See [SECURITY.md](../SECURITY.md).

- **Git can't be made to run a program.** A folder carrying its own git config could name an fsmonitor or filter program, and reading git status ran it. Every git read now switches those settings off, along with signature checks, hooks and pagers. Without Apple's developer tools, git and simctl aren't run, so macOS's install dialog never appears.
- **Every copied command quotes every name.** The Ollama and "remove worktree" commands could run a name containing `$(…)` or a quote; now they can't. Simulator commands are offered only for real device IDs.
- **Commands expire after an hour.** One pasted later from clipboard history moves nothing.
- **Links are never moved**, at copy time or when the command runs, so what they point to is never touched.
- **Protected places.** A command never holds your home folder, its top-level folders, ~/Library's own folders, keychains, iCloud Drive, SSH or GPG keys, or names with control or invisible characters.
- **fish and other shells** get the command wrapped for zsh.
- **The exported cleanup list no longer holds Trash commands**, which skipped the recheck; copy them in Free Up Space.
- A worktree's `.git` file is read only when it's a small regular file. A stuck git is stopped at its time limit, then forced.
- Built with the hardened runtime.

## 0.21.0

From the [0.20.0 review](IMPROVEMENTS.md#improvements-from-the-0200-review-2026-10-05-evening).

- **Opens on the Overview** again, with Free Up Space second in the sidebar.
- **Nothing lost.** Free Up Space filters by **Nothing lost** (Safe to remove and Rebuildable together) or **Review first**; each row still says which. Empty filters are hidden, so it never shows "0 B".
- **By kind.** Group the list by what each item is (build output, Codex scratch, install caches…), each group with a tick box and its total.
- **One Copy button, which asks when it should.** Folders has a single Copy button for everything selected. A command with Review first items, 20 or more items, or 100 GiB or more asks in place before copying, with the count and size. No pop-ups.
- **Open your terminal.** After copying, a button beside Copy opens Terminal, Ghostty, iTerm, Warp, kitty, Alacritty or WezTerm; pick it in Settings › General. You still paste and run the command yourself.
- **No banner to close.** The button says what it copied; one line in the footer follows the items to the Trash. History records every command.
- **Tick boxes in Folders**, on every row.
- **Where the space went** draws growth to the right and space freed to the left of a center line, under **Grew** and **Freed**.
- **What a scan does.** The first launch opens the scan sheet, which lists what a scan reads, the read-only tools it runs, what it saves and where, and what it never does.

## 0.20.0

Built around the one thing the app is for: getting space back. From the [2026-10-05 review](IMPROVEMENTS.md).

- **Free Up Space has its own page, and the app opens on it.** The list fills the window; the Trash's size sits beside the controls. ⇧⌘C copies the command. The Overview shows one line of what's waiting there.
- **Folders makes commands too.** **Select All** above any list, then one Move-to-Trash command for the Safe to remove and Rebuildable folders, plus a second button that includes the **Review first** ones you've looked at.
- **Plainer answers.** *Might hold work* is now **Review first**; *Leave it* is now **Not for the Trash** and isn't a tile (nothing in it frees space). The tile says **Safe to remove**.
- **Folders that take no space are said to.** A folder whose files are kept only in iCloud is Not for the Trash ("In iCloud only"), since removing it frees nothing here and removes it from iCloud. An empty folder is Safe to remove.
- **Ignored explains "scanning off".** Its size is the last one seen, with when, and **Turn Scanning Back On** scans it again.
- **What's inside Parallels and Ollama.** A virtual machine's card shows its disk image, snapshots, suspended memory and logs; Ollama's shows each model with its size and the `ollama rm` command for it.
- **"Running right now" was wrong.** A virtual machine open at the last scan now says when that was.
- **Old items** on the Overview open Free Up Space at a week, listing each old item; Xcode build folders named after a feature ("DerivedData-…-save") are no longer taken for backups.
- **Everything else sizes itself** when you open it.
- **History** shows what you've moved to the Trash each day for 30 days, totals, and the Trash.
- **Scheduled checks**: Settings shows the last and next check and has **Check Now**. A quick check that can't finish a big folder no longer replaces the size a full scan found, so it doesn't land in Couldn't Scan.
- **Settings** has a gear in the toolbar, a Permission section that says whether Full Disk Access is on, and a tidier layout. **About** says what the app is and links to the project. "Never deletes" appears once.
- **Export Cleanup List** starts with what Free Up Space lists now, and one command for its Safe to remove and Rebuildable items.
- **Faster lists**: the Folders table draws less per row.

## 0.19.1

Tightens the last-second check on whole worktrees, found while checking 0.19.0 end to end:

- **The same git test, again, when you copy.** Copying a Clean worktree now repeats the full test that made it clean: nothing uncommitted or untracked, and nothing ignored that isn't build output, a cache or an exact copy of the main checkout's. 0.19.0 only repeated the first half, so a new file inside an ignored folder such as `ref/` could slip through.
- **The row updates at once.** If that check finds something, the worktree leaves the list right away and its build folder takes its place, instead of keeping its old answer until the next scan.
- "Everything else" no longer says only worktree build folders are scanned.

## 0.19.0

Finds much more to remove, especially what Codex leaves behind:

- **Whole Codex worktrees.** Each worktree is measured whole, and git is asked what's in it. A worktree with every change committed, its commits kept in the main repository, and nothing ignored except build output and caches is listed as **Clean worktree**: Rebuildable, or Safe after a week untouched. The command moves it and then tells git it's gone (`git worktree prune`), so its branch is free again. A worktree with uncommitted work, or files git doesn't keep (such as `ref/` or `private/` that differ from the main checkout's), is never listed whole; its build folders are listed on their own.
- **Nested worktrees.** Codex can wrap a worktree in a folder of its own (`name/repo/.git`). Their build and work folders were never scanned; now they are. On the Mac this was built on, one such `build` folder held 94 GiB.
- **Codex task work folders.** Old experiment runs inside `~/.codex/tasks/*/work` are listed like scratch.
- **Your temporary folder.** Apps and command-line tools leave build trees, Instruments traces and unpacked downloads there, in a folder Finder doesn't show. Items nothing has used for 3 days are listed as Safe, the same rule macOS uses; newer ones as Might hold work.
- **No more stale rows.** Anything that leaves its place, however it went, leaves Free up space within seconds, so a copy never offers items that are already gone. If every item you ticked was already gone, it says so.
- **Where the space went counts what you removed.** A folder you removed counts as space freed in its own place ("GitHub projects −234 GiB · 26 removed"), instead of disappearing into "Everything else".
- **Scans don't stall on iCloud.** Context Cleaner no longer asks iCloud (or any cloud folder) to download anything while reading sizes, and skips macOS's private items in the temporary folder. A Documents folder synced with iCloud had stalled every full scan for minutes.
- **~/Documents/Codex is measured folder by folder**, so one slow folder can't hide the rest, and each folder keeps its 512 biggest items rather than the first 512 by name.
- **Each byte counts once, for the innermost folder that holds it.** A worktree that holds uncommitted work no longer hides its rebuildable build folder in "You can get back".

## 0.18.3

A public-release pass: a shorter README with screenshots made from demo data, this changelog, and release builds signed under the developer's name.

## 0.18.2

Makes selecting more, and running the command, smoother:

- **Long commands stay short.** A command for many items reads its list from a file Context Cleaner saves, so it's one short line to paste whether you picked 5 items or 400. Short ones still spell out every path.
- **Select from Folders too.** Select several folders (⌘A works), and Copy Move-to-Trash Command sits at the top of the summary. It covers the Safe and Rebuildable ones and says what it left out and why.
- **Never a whole Downloads or ~/GitHub.** A Trash command never moves a place Context Cleaner looks in (Downloads, ~/GitHub, Codex scratch) unless that place is a cache, and never model libraries, virtual machines, simulators or chat history.
- **Shift-click** ticks a range in Free up space, **ticks survive** a change of the untouched time, and items down to 100 MiB are listed.
- **Open Terminal** sits next to the copied result.

## 0.18.1

Fixes two things found while recording the demo. Items you moved from inside a folder now leave Free up space at once, instead of waiting for the next scan. Items the recheck leaves out stay ticked, so the Copy button keeps saying what it copied ("Copied 20 of 21").

## 0.18

Is built around Free up space, and makes the Trash command dependable for any number of folders:

- **Free up space comes first.** The Overview opens with free space and "You can get back", then the list. Select All and Copy sit above the list, so they're in reach however long it is, and the list scrolls inside its panel.
- **Select All, by answer.** Filter the list to Safe, Rebuildable or Might hold work, each with its count and size, and tick everything shown in one click. Select All never ticks backups, saves, recovery copies or private copies; tick those yourself.
- **Backups are never called rebuildable.** A folder named like a backup, save, recovery copy or private copy is "Might hold work", even inside a `build` or `generated` folder. On the Mac this was built on, that caught dated iPad backups that 0.17 listed as an old build.
- **Checked again before copying.** When you click Copy, each item is rechecked: still there, no app has a file open in it, and nothing in it changed since the scan. Anything that fails is left out, and you're told why. The button shows what happened: Checking, Copied 82 of 84, or Nothing copied.
- **A Trash command that works for 1 item or 400.** It moves each item with macOS's own `trash` tool, which is instant and never shows a dialog, and falls back to Finder for a read-only folder, saying first that macOS may ask for your password. It prints a line per item (Moved, Already gone, or NOT moved with the reason) and counts them at the end. An item only counts as moved once it's gone. An Android emulator goes with its `.ini` file.
- **History shows your cleanups.** Scan History is now **History**, with **Cleanups** first: every command you copied, what was moved, what's still in place, and what was left out and why.
- **Clearer answers.** "Your call" is now **Might hold work**. Every list and tile says what the answers mean: Safe is not needed again, Rebuildable is recreated by the next build, Might hold work may be the only copy, so look first.

## 0.17

Tells you what to remove right now:

- **Free up space**, right under the chart: one list, biggest first, of everything safe plus everything nothing has touched or opened for the time you pick (12 hours, 1 day, 3 days or a week). That covers idle build output, Codex scratch, scratch work folders, recovery copies, Android emulators, and old runs inside folders you're still using. Each row says what removing it costs and how long it has sat untouched.
- **Tick rows and copy one command** for all of them, with a running total.
- **The Trash command reports back.** It moves each item on its own, skips any that are already gone, and prints "Moved 3 of 3 items to the Trash". Context Cleaner watches those folders and confirms when each one has left, then reminds you to empty the Trash.
- **Hours, not "today".** A folder untouched for 20 hours says so, instead of looking busy.
- **Scratch folders say what they are**, and rescanning a folder you removed says it's gone.

## 0.16

Finds the space that was hiding in "Everything else":

- **Codex scratch is scanned.** On the Mac this was built on, `~/.codex/scratch` held 274 GiB that no view showed: fresh-clone test homes, device backups and build outputs from finished tasks. Each task folder now gets its own row, size, last use and answer.
- **Ollama models, DiffusionBee and Android emulators are scanned too**, each with how to remove them properly (`ollama list` and `ollama rm`, DiffusionBee's settings, Android Studio's Device Manager).
- **Is this project backed up?** Open any folder in Everything else. Git projects and Codex worktrees say whether every commit is pushed, nothing is uncommitted or stashed, and which ignored files, such as `ref/` or `.env`, git would not keep. Projects that are fully backed up and unused for a month are added up, with a Move-to-Trash command to copy. A repository that other worktrees use is never offered.
- **Known folders are explained**, such as Ollama, Gemini and Antigravity, the Android SDK, Rust toolchains, conda and backups.
- **Charts read one way.** Everything is space used: the line climbs toward a dashed Full line, and bars go up on days that used space and down on days that freed it. The headline, axis, hover and caption agree, and days before tracking began aren't drawn.

## 0.15

Makes it easier to know where you are and what everything means:

- **Back and Forward** (⌘[ and ⌘]) in the toolbar. Open a folder from the Overview, dig into it, and go back to exactly where you were.
- **Every folder card shows its full path** and an **Up to** link to the folder it sits in. Subfolders are named for themselves, such as "project_dex_archive in Android build intermediates".
- **Copy Move-to-Trash Command on every card.** It asks Finder to move the folder, so **Put Back** works and same-named folders don't collide. You run it; Context Cleaner never does.
- **Biggest first** is the default order in Folders.
- **One vocabulary.** **Ignore** is your choice, so the folder is never suggested. **Leave it** is the app's answer for app libraries you manage inside their own apps.
- **How fast it's growing.** Where the space went shows each place's change and its rate per day.
- **A shorter Overview**, and a chart you can click and drag.
- **Everything else, explained.** Click it to see what it is, and **Look Inside** sizes the rest of your home folder, Library and Applications. It's read-only and saves nothing.

## 0.14

Is a speed release. Nothing it shows changed, only how fast it gets there:

- **Scans use about 40% less CPU** and finish about 25–35% sooner on big build folders. Each directory is read in batches with one system call instead of one call per file, with identical results.
- **Launch reads your saved history in parallel**: about 0.2 s instead of 0.5 s for 21 scans.
- **The interface does half the work per scan update**, and the Folders table no longer re-sorts on every click.

See the [0.14 validation record](validation/Final%20validation%200.14.0.md) for before and after measurements.

## 0.13

made the Overview calmer and clearer:

- **One color system.** Green is safe or freed, soft green is old items, cyan is rebuildable, orange is your call, gray is keep, purple is ignored, blue is used space and growth, and red means a scan couldn't read something. Each color means the same thing everywhere.
- **Where the space went is clickable** and follows the chart: pick 24 hours, 7 days or 30 days, click a day, or drag across a span.
- **Scan History you can read**: each scan's net change, what grew and shrank most, and anything it couldn't read.
- **A calmer Overview**: one Scan button in the toolbar, a shorter Start here list, and Kept renamed **Ignored**.
- **Shorter answers**, and old scans no longer hold their folder listings in memory.

Earlier releases: [0.12](validation/Final%20validation%200.12.0.md) added "You can get back", old experiments inside build folders and the four answers. [0.11](validation/Final%20validation%200.11.0.md) stopped calling recently used caches safe. See [all releases](https://github.com/chrissotraidis/contextcleaner/releases).
