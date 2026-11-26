# Final validation 0.28.0

Mac build 70, on branch `0.28`; not merged to main. Chris's review with 118 GiB free: ROMs and disc images have been lost from project folders more than once, "47 couldn't be scanned" didn't say why, "Safe to remove" didn't say what comes back, and he wanted the app to update itself and find more space.

## Found

| Problem | Fix |
|---|---|
| Game data sits outside ref folders. The last scan's file types showed disc images and ROMs in 51 folders: worktree `generated` folders (annepad, dinopad, snappad), `work` (harkinianpad, bearbirdpad, kartpad), `sources`, `artifacts` (Melee `.iso` files in a meleepad worktree that Free Up Space offered as "Not in git"; drive16), a Codex task folder (`.z64`), backups and builds. `generated` and `work` count as build output, so some were Rebuildable and Select All would tick them | Disc images and ROMs are recognized by file type, 100 KiB or more each (.cue always). A folder holding them is "Holds game files", never offered whole; items inside are flagged and never ticked; a game file itself is never offered. Before copying, every item is walked at any depth for game files and ref-style folders (`ref`, `refs`, `reference(s)`, `original(s)`, `roms`, `isos`, `gamedata`, `game-data`) and left out if it holds any or is too big to walk in time |
| First version of the rule counted a Unity `Library` of 15 KB `.gbc` files and small `.gen` files as ROMs | The 100 KiB minimum per file |
| "47 couldn't be scanned" in red | All 47 are iPhone install caches inside Apple's CoreDevice folder, readable only with Full Disk Access. Counted apart everywhere as "47 need Full Disk Access", in orange; the Couldn't Scan banner adds that the terminal needs Full Disk Access too |
| 1 month, the chosen time, hid most rebuildable output: worktree builds used this month | A line under the filters: "Untouched for 1 week adds 273.78 GiB, 145.06 GiB of it nothing lost · Untouched for 1 day adds 775.41 GiB, 248.33 GiB of it nothing lost", each a link |
| A row said "Safe to remove · Unused for 2 months" and nothing more | A chevron opens the reason, what removing it costs, the biggest items inside with sizes and dates, the kinds of file, and game files called out |
| No way to update but downloading a DMG | Daily check of GitHub's latest release; download, SHA-256 against SHA256SUMS.txt, strict signature check with the same team ID, newer version only; installed at quit or with Restart Now, old version to the Trash. Settings › General › Updates. README, SECURITY.md and the first-launch facts no longer say "no network" |

## Evidence

| Check | Result |
|---|---|
| Mac test suites | 457 checks pass, 16 new: game-file phrasing, folders holding game files and the tiny-file and `.cue` rules, Free Up Space offering only flagged items inside such folders and never a game file, the walk before copying (ROMs, disc images and ref folders at any depth and in any case; package folders, .git refs, ambiguous and tiny files don't block; too big is unchecked), "need Full Disk Access" in scan results, version parsing and comparison, release parsing (drafts, Windows releases and missing DMGs refused), checksum parsing, and the swap script's syntax and quoting |
| Compiler | No warnings, no errors |
| Updater, end to end on this Mac | A copy of build 70 relabelled 0.27.5 and re-signed with the Developer ID, pointed at a local release file and the real 0.28.0 DMG: it downloaded, matched the checksum and signature, showed "Version 0.28.0 is ready" in the sidebar; Restart Now replaced it with 0.28.0 (signature valid), relaunched it, and left nothing behind beside it. The 0.27.5 test copy went to the Trash. GitHub itself wasn't used: 0.26 to 0.28 aren't published |
| Installed, full scan | 928 folders in 3m 20s. Status line: "47 need Full Disk Access". The Melee `artifacts` row is gone from Free Up Space; BlueWake backups read "May hold game files". Opening one showed "Holds 2 disc images (.iso), 2.37 GiB". Ticking it with the Bun cache and copying: "Copied 1 of 2 … Left out 1: 1 holds game files or a ref folder"; the command was not run. `annepad-tv-display · generated` reads Holds game files |
| Not checked | Windows wasn't changed. The Settings › Updates section was checked through the sidebar notice and state, not opened. An update from GitHub itself needs a published release |
