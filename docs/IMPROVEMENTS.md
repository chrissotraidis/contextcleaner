# Improvements from 2026-10-05 review

Feedback from using 0.19.1 to clear a nearly full disk. Free up space is the part of the app in daily use; everything below is judged by how much it helps there. All 22 were addressed in 0.20.0; see the [changelog](CHANGELOG.md) and [validation record](validation/Final%20validation%200.20.0.md). What changed for each:

## Words that confuse

1. **"Might hold work"** reads as a verdict on a terabyte of folders, most of which hold nothing worth keeping. Needs a clearer name for "look before you remove it". **Done:** now **Review first**.
2. **"Safe"** on the Folders tile should say **Safe to remove**, as everywhere else. **Done.**
3. **"Leave it"** sounds like "Ignored", but it's a different list, and it's empty (0 B). Either explain it or drop it. **Done:** now **Not for the Trash**, under More lists instead of a tile.
4. **Ignored › "Not scanned"** shows a size, so how can it be "not scanned"? It's the size from before scanning was turned off, and half a terabyte sits there with no way to tell whether any of it could go. **Done:** **Scanning off**, with the date of the size and **Turn Scanning Back On**.
5. **0-byte folders** (Codex task outputs synced to iCloud) are listed as "Might hold work". They take no space on this Mac; they shouldn't sit in a removal list as if they did. **Done:** iCloud-only folders are Not for the Trash ("In iCloud only"); empty folders are Safe to remove.
6. **"Old items"** opens a list of the *folders* that hold old items, each marked as used recently. The old items themselves should be what you see. **Done:** Old items opens Free Up Space at a week, listing each item.
7. **"Parallels is running right now"** when it isn't: the open-files check comes from the last scan, not now. **Done:** says it was running at the last scan, and when.
8. **"Never deletes"** appears twice (sidebar and header). **Done:** once, in the sidebar.

## Getting things removed

9. **Free up space deserves its own place in the sidebar**, and should be where the app opens. It's the only part used every day. **Done:** first in the sidebar, and where the app opens.
10. **Folders can't do what Free up space does.** Selecting folders should give the same Copy Move-to-Trash Command, including for "Might hold work" folders you've looked at, without going back to Overview. **Done:** Select All, then one command; a second button includes Review first.
11. **The copy command is the main action.** Make it faster: fewer clicks, a keyboard shortcut, clear feedback. **Done:** ⇧⌘C; the copied result sits under the controls.
12. **The Trash note sits at the bottom** of Free up space, which is odd. Move it up with the other controls. **Done:** beside the filters.
13. **Say what's inside big opaque folders**: Parallels virtual machines (snapshots, disk images) and Ollama models (which model, how big, the command to remove it). **Done:** Inside it, on their cards.
14. **"Everything else" is 1.6 TiB** and stays unknown until Look Inside is pressed. It should look on its own. **Done:** sizes itself when opened.
15. **Export Cleanup List** only lists Safe folders; Rebuildable belongs in it too. **Done:** starts with Free Up Space's list and its command.

## Speed

16. **Folders › All folders** takes a while to switch to, and sorting by Last used is slow. **Done:** the model side was measured at under 20 ms for 632 rows; table cells now draw less.

## History

17. **A graph of what's been removed**, by day, plus totals: space moved to the Trash, cleanups, scans. **Done.**

## Settings, About, README

18. **No settings button** in the window. A gear next to search, as on most Mac apps. **Done.**
19. **Settings** could be easier to navigate and better looking. **Done:** Permission section with live status, Check Now, tidier Coverage.
20. **Scheduled checks** must be checked end to end, and **Full Disk Access** should be detected and stated. **Done:** last and next check, Check Now; a quick check no longer overwrites a full scan's size. Full Disk Access is detected.
21. **About** should say what the app is, its version, and link to the project. **Done.**
22. **README**: first-class, with badges like the other repositories. **Done:** more badges, new demo-data screenshots.


# Improvements from the 0.20.0 review (2026-10-05, evening)

Feedback from a full scan with 0.20.0. All addressed in 0.21.0; see the [changelog](CHANGELOG.md).

23. **Open on the Overview.** It's what you expect to see first; Free Up Space sits right under it. **Done:** the app opens on the Overview, and Free Up Space is second in the sidebar.
24. **Where the space went** reads as two lists going the same way, with plus and minus signs. **Done:** bars grow right from a center line for space used and left for space freed, under **Grew** and **Freed**, without signs.
25. **Free Up Space said "Safe to remove 0 B" at every untouched time**, though Rebuildable items lose nothing either. **Done:** one **Nothing lost** filter for Safe to remove and Rebuildable together, each row still saying which; empty filters are hidden.
26. **A long list is hard to act on**, and big worktree builds get lost among small items. **Done:** **By kind** groups the list (build output, Codex scratch, install caches…), each group with its own tick box and total.
27. **Two copy buttons in Folders**, one greyed out. **Done:** one button for everything selected that may go in a command.
28. **Selecting a lot, or Review first items, should ask first**, without a pop-up. **Done:** the button asks in place ("51 items, 198 GiB in one command… Copy Anyway?") when a command has Review first items, 20 or more items, or 100 GiB or more.
29. **Open the command in my terminal** (Ghostty), and choose it in Settings. **Done:** after copying, **Open Ghostty** (or Terminal, iTerm, Warp, kitty, Alacritty, WezTerm) sits beside the button; Settings › General › Terminal picks it.
30. **The banner at the bottom** after every copy, which always needs closing. **Done:** gone; the button says what it copied, and one quiet line in the footer follows the items to the Trash. History records every command.
31. **Tick boxes in Folders.** Shift- and Command-click aren't obvious. **Done:** a tick box on every row.
32. **Be open about what a scan does.** Developers will want to know. **Done:** the first launch opens the scan sheet with **What a scan does**: what it reads, the read-only tools it runs (git, lsof, simctl), what it saves and where, what it never does (open, change or delete files, use the network), and when macOS asks.


# Improvements from the 2026-11-28 review

A review of 0.28.0 on a 3.63 TiB disk with 45 GiB free, filling by about 25 GiB a day, mostly with Codex worktrees and private work. The question was how to find more to remove and decide faster on what Context Cleaner can't call safe. 33–35 were addressed in 0.29.0, 37 and 38 in 0.30.0; 36, 39 and 40 are open.

33. **The Overview hides most of it behind the untouched time.** At 3 months its card said 4 GiB; a week adds 514 GiB. **Done:** the card says what 1 week and 1 day add, one click from Free Up Space.
34. **Review first is 1.19 TiB in 545 folders, with no sense of why.** **Done:** with Review first chosen, the Folders panel groups it by reason with counts and sizes; a click lists only that reason.
35. **Older dated backups read as the only copy.** ipad-backups-20261114 and -20261115 sit beside ipad-backups-20261119. **Done:** "Newer one beside it", with the newer one named on the card.
36. **Copies look like originals.** The same iPad app backups sit in three places (Documents/Codex/2026-10-18 and two ipad-backups folders), and about 220 GiB of files 64 MiB or bigger in Codex and project folders are identical copies of files elsewhere. A check by size, then content, could say "also in …" for a Review first folder.
37. **A little game data holds back a lot.** About 333 GiB in 31 folders is held back by about 30 GiB of game files: ipad-backups-20261114 is 54.6 GiB held by 114 MiB of ROMs. In ipad-backups-20261119, 55 of 80 game files are identical to one in a project's ref folder. A game file with an identical copy in a ref folder could stop holding its folder back. **Done in 0.30.0:** a game file with a byte-for-byte copy in a project's ref folder in ~/GitHub or ~/Developer, or in build output of a project whose ref folder stays, no longer holds its folder back.
38. **One project, dozens of worktrees.** KartPad has 44 worktrees, one used today. A view by project ("keep the one in use") would turn 44 decisions into one. **Done in 0.30.0:** By project in Free Up Space, each project with how many worktrees it has and when the newest was used.
39. **Ignored never comes back.** Ignored by you is 721 GiB; OpenEmu (331 GiB) and CrossOver (221 GiB) haven't changed in two months, and their sizes are two months old.
40. **Everything else is 1.18 TiB.** Its biggest parts here are ~/Movies (134 GiB), apps in /Applications (118 GiB), /Library/Blizzard (63 GiB), Counterpart's cache (42 GiB) and Signal (24 GiB). In 0.30.0 apps' caches in ~/Library/Caches are scanned, Counterpart's included; ~/Movies stays out, since what's there is kept on purpose.


# Improvements from the 2026-12-04 review

A review of 0.29.0 on the same disk with 37 GiB free. Free Up Space offered 398 GiB at 1 week, 318 GiB of it Review first, much of that "May hold game files". The owner keeps original game files only in each project's ref folder under ~/GitHub; everything else that holds one is a copy or build output. All four were addressed in 0.30.0 and Windows 0.1.6; see [goal loop 0.30](GOAL_LOOP_0.30.md).

41. **The game-file hold is broader than the rule it serves.** A build folder (BlueWake 0.12, 17 GiB, one 1.36 GiB disc image) and a 150 GiB iPad backup were held back by copies of what ref folders already keep. **Done:** see 37.
42. **216 worktrees, 545 GiB, one item at a time.** **Done:** see 38.
43. **Rebuildable places never looked at.** ~/Library/Caches (70.6 GiB, only six caches covered), Rust toolchains, Context Cleaner's own builds, Codex task folders right in ~/.codex and a task's work in its visualization folder (12.5 GiB). **Done:** all scanned; Apple's caches and Movies, Music and Pictures stay out.
44. **A failed copy needs a full scan.** "Left out 1: 1 changed since the scan" offered only a full scan, minutes long. **Done:** Scan It Again and Copy scans only the folders those items are in, then copies again for everything ticked.
