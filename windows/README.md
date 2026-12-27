# Context Cleaner for Windows

Find the gigabytes that Codex, build tools, WSL, Docker and games pile up on your Windows drive, and clear them in one go. It shows what each folder is and what removing it costs. **It never deletes a thing:** it moves what you choose to the Recycle Bin, after you've reviewed it, puts it back if you change your mind, and the space comes back when you empty the bin.

Nothing to install: it runs on Windows PowerShell, which every Windows 10 and 11 has. It follows Windows' light or dark mode and your accent color, with Mica on Windows 11.

![Free Up Space grouped by kind: 66.1 GB untouched for a day or longer, build output and package downloads ticked, and Move to Recycle Bin beside the total](../docs/images/windows-free-up-space.png)

<table>
  <tr>
    <td width="50%"><img src="../docs/images/windows-folders.png" alt="Folders: answer tiles, every folder biggest first with what's growing, and the WSL disk's card with how to move it to another drive"><br><sub><b>Folders.</b> Every folder, its answer and why, with how to get space back yourself.</sub></td>
    <td width="50%"><img src="../docs/images/windows-history.png" alt="History: space moved to the Recycle Bin each day, and each cleanup with what it moved and left alone"><br><sub><b>History.</b> What you moved to the Recycle Bin, and what each cleanup left alone.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="../docs/images/windows-overview.png" alt="Overview: what you could get back and what waits in the Recycle Bin first, then free space over the last 7 days and one bar for the drive by answer"><br><sub><b>Overview.</b> What you could get back, free space over time, and what fills the drive.</sub></td>
    <td width="50%"><img src="../docs/images/windows-move.png" alt="The Move to Recycle Bin dialog: seven items with their answers and sizes, a warning that the Recycle Bin would overflow, and Move Anyway"><br><sub><b>Move to Recycle Bin.</b> Confirm in the window; each item is checked again first.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="../docs/images/windows-folders-light.png" alt="Folders in light mode"><br><sub><b>Light or dark,</b> following Windows.</sub></td>
    <td width="50%"></td>
  </tr>
</table>

<sub>Screenshots use made-up demo folders (windows/Tools/New-DemoData.ps1).</sub>

## Get it

1. Download `Context-Cleaner-…-windows.zip` from the [Windows release](https://github.com/chrissotraidis/contextcleaner/releases/tag/windows-v0.1.5), or clone this repository.
2. Right-click the zip, choose **Properties**, tick **Unblock** and choose **OK**, then extract it anywhere.
3. Double-click **Context Cleaner.cmd**. In **Settings**, turn on **Start menu shortcut** to open it from Start, with its icon and no console window.
4. Choose **Scan**. It reads folder sizes and dates for about a minute and changes nothing.

## How it works

1. **Scan.** It measures the places these tools pile up data (sizes and dates), and reads git, read-only and offline, for worktrees and build folders. It reads a game file only to compare it with one of the same size in a project's ref folder.
2. **Answer.** Every folder gets one answer, with the reason, what removing it costs, and how to get the space back yourself.
3. **Free Up Space.** Pick how long something must have sat untouched, filter to **Nothing lost** or **Review first**, list **Biggest first**, **By kind** or **By project** (a Codex worktree goes with its repository), and tick what you want gone. Review first items start unticked.
4. **Move to Recycle Bin** (or press Delete). Every item is checked first, then one review shows exactly what will go: name, full path, size, what it is and what removing it costs, with Review first items on top and what stays, and why, at the end. It warns if the Recycle Bin would overflow, and asks you to confirm you've looked at any Review first items. Each is checked once more right before it moves. The Overview's **Review … That Loses Nothing** takes everything that costs you nothing to one review.
5. **You empty the bin.** That's when the space comes back. Until then **Put Back** returns one item or the whole cleanup to where it was, there or later in **History**, and never replaces anything that has taken its place. To run it yourself instead, choose **… › Copy as Command Instead** and paste it in a terminal.

| Answer | What removing it costs |
|---|---|
| Safe to remove | Nothing. A tool recreates it, or a newer copy exists, and it has sat unused. |
| Rebuildable | You wait for the next build or download to recreate it. |
| Review first | It may hold something that exists only there: task outputs, downloads, recent crashes, a worktree with unpushed work, or a folder of 500 MB or more that a project's git ignores (Not in git, only on this PC). |
| Not for the Recycle Bin | WSL and Docker disks, games, app data, chat history and Windows' own files. The card says how to get space back with their own tools. |
| Everything else | Folders with no rule. Each says when it last changed and, when it can tell, what it is: installed apps, Plex's library, a browser's data, a release check, a folder of backups, or what it holds. **Track This Folder** scans one item by item from then on. |

## What it looks at

Turn any group off in **Settings › Where Context Cleaner looks**.

| Group | Places |
|---|---|
| Codex | `.codex` (conversations, generated images, worktrees), `Documents\Codex` task folders, old runtimes in `.cache\codex-runtimes`, the Codex app's data |
| Claude, AI models | Claude and Claude Code data; Hugging Face, Ollama and LM Studio models |
| Project build folders | `build`, `dist`, `out`, `target`, `node_modules`, `.next`, `obj` and more, in every folder that holds git repositories (found on their own, or set in Settings). As on the Mac, `build` is output by name; any other name counts as output only when the project's git ignores it, and is Review first otherwise. A build folder holding several builds is listed build by build, and the newest is Rebuildable. A git worktree is offered only when git has everything in it. |
| Package caches | npm, pnpm, Yarn, Bun, pip, uv, NuGet, Gradle, Cargo, Go (build and module caches), ccache, Playwright, Electron; Android system images and NDKs |
| Temporary files, crash dumps, shader caches | Big items in Temp, and in a Temp folder something still writes to, the files in it that have sat untouched (such as the Remote Desktop client's traces, which pile up by gigabytes a day); crash dumps and error reports; DirectX, NVIDIA and AMD shader caches |
| WSL and Docker | Each Linux distribution's disk, with **Look Inside** listing the biggest folders inside Linux, read-only; Docker Desktop's disks |
| Steam games | Every game in every Steam library, with when Steam says you last played it, and **Uninstall in Steam** on its card |
| Windows | Page and hibernation files, Windows Update downloads, Windows.old, error reports. These are Windows' to clean; their cards open **Settings › Storage**. |
| Downloads | Each big item in Downloads |

## Made for Windows

- **Move instead of delete.** When another drive has room, a game's card says how to move it there with Steam (Settings › Storage › Move, no download), and the WSL card gives the one command that moves Linux: `wsl --manage <distro> --move <folder>`. The Overview lists your drives.
- **WSL and Docker disks never shrink on their own.** Their cards give Microsoft's steps to hand the space back after you delete inside them.
- **Programs running from a folder** are named on its card, and the folder is left out of a command until they quit.
- **The Recycle Bin is part of the picture:** what's waiting in it, its size limit (a command that would overflow it asks first, because Windows would permanently delete the oldest things to make room), and Open Recycle Bin.
- **Growth.** Each scan is compared with the newest one at least 6 hours old. Folders that grew show on the **Watchlist**, with a size-over-time chart on their card. **Scan once a day** (Settings) adds a reading every day through Task Scheduler, in your account, sizes only.

## What a move checks

Move to Recycle Bin and a copied command run the same script, `Move-ToRecycleBin.ps1`, on a list of items Context Cleaner saved. It:

- does nothing if the command is over an hour old;
- checks the Recycle Bin of each item's own drive: an item stays if that bin is set to delete files immediately, or if the item is bigger than the bin can hold, since Windows would delete it for good;
- leaves alone anything that isn't the very item you reviewed, or that another project links into;
- checks every item again: anything gone, a link or junction (anywhere along its path), a program running from it, a worktree git no longer vouches for, or anything changed since the scan is left alone;
- looks through every item, at any depth, for game files (disc images and ROMs such as .iso, .rvz, .wbfs, .z64, .v64, .sfc, .gba, .cue, .chd, .mpq, .wad, 32 KB or more) and folders named ref, refs, reference, original, roms or isos; an item holding any, or too big to look through in time, unless every game file in it can be had again (a project's ref folder holds a byte-for-byte copy, or it sits in build output of a project whose ref folder stays), or with a folder inside that can't be read, is left alone. A ref-style name doesn't count inside folders tools fill (`node_modules`, `obj`, `_deps`, `vendor`, `tests`, `CMakeFiles`, a library's `docs\reference`), and a .cue sheet counts with a track (.bin, .img) beside it. A scan already marks such folders Review first, "Holds game files", and never offers them;
- in a Temp folder something still writes to, moves only the old files it listed, and never the folder itself;
- only moves things inside your home folder, your Temp folder or a project folder, and never your home folder itself, anything directly in it or in AppData except a known cache, a whole project, `Documents\Codex`, `.ssh`, OneDrive, chat history, or Context Cleaner and its data;
- moves through the Windows Recycle Bin.

Add `-WhatIf` to a copied command to run every check and see what it would move, without moving anything. A copied command is for PowerShell and quotes its paths so nothing in a folder name is run. Git is only ever read, with hooks, fsmonitor and any filter a repository names (such as Git LFS) switched off.

## For agents and scripts

An agent can read the list and suggest what to clear. It can't move anything: a suggestion waits in the app, goes through the same checks and the same review, and you decide.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File Agent.ps1 list -Json
powershell -NoProfile -ExecutionPolicy Bypass -File Agent.ps1 propose -From Codex -Note "Finished release builds" PATH...
powershell -NoProfile -ExecutionPolicy Bypass -File Agent.ps1 status
```

`propose` takes only items from `list`; anything else is refused by name. For a note on each item, pipe in `{"from":"...","items":[{"path":"...","note":"..."}]}`.

## Keyboard

| Keys | Does |
|---|---|
| Ctrl+R or F5 | Scan |
| Esc | Stop the scan, or clear the search |
| Ctrl+F | Search |
| Delete | Move what's ticked in Free Up Space, or the selected folders, to the Recycle Bin (shows the review first) |
| Ctrl+Shift+C | Copy as Command Instead (Free Up Space) |
| Ctrl+E | Export the cleanup list |
| Ctrl+1 … Ctrl+7 | Overview, Free Up Space, Folders, Watchlist, Ignored, Couldn't Scan, History |
| Ctrl+, | Settings |
| Alt+Left, Alt+Right, mouse back and forward | Back and forward between pages |

Right-click any folder for Show in Explorer, Copy Path, Scan Again, Watch for Growth, Its Growth Is Normal, Remind Me Tomorrow, Ignore, Track and Stop Scanning. In Folders, Ctrl+click or Shift+click several folders to see their total and move those that can go in one step. Each folder's card has a note field; search finds folders by their notes.

The window opens where you left it, shows scan progress on its taskbar button, collapses its sidebar to icons when narrow, and follows Windows' high-contrast themes.

## Your data

Scans, plans, settings, readings and History are files in `%LOCALAPPDATA%\Context Cleaner`. No accounts or analytics. The only network use is a daily check of GitHub's release list for a newer Windows version (Settings › Keep Context Cleaner up to date turns it off). A newer one is downloaded, must match the SHA-256 its release lists and say it's that version, and replaces the app's files when you close the window or choose Restart Now; the old files go to the Recycle Bin. A scan from the command line: `powershell -File ContextCleaner.ps1 -Scan`, or with a Markdown cleanup list: `-Report C:\path\report.md`.

## Build and test

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File windows\Tests\Run-Tests.ps1    # also runs under pwsh
powershell -NoProfile -ExecutionPolicy Bypass -File windows\Build-Release.ps1 -Out C:\new\folder
```

The tests use a throwaway data folder (`CONTEXT_CLEANER_DATA`) and fixtures in Temp; the mover test sends one fixture folder to the Recycle Bin and removes it from there. GitHub Actions runs them on Windows PowerShell 5.1 and PowerShell 7.

| File | Purpose |
|---|---|
| `Context Cleaner.cmd` | Opens the app |
| `ContextCleaner.ps1`, `ContextCleaner.xaml` | The window (WPF), the daily scan and the report |
| `ContextCleaner.Core.ps1` | Places, measuring, answers, git checks, plans and the update check. It only reads your folders, except to put something back from the Recycle Bin. |
| `Move-ToRecycleBin.ps1` | The check before a review, the move, and the command you can copy. The only file that moves anything to the Recycle Bin. |
| `Agent.ps1` | For agents and scripts: list, suggest, status. Moves nothing. |

Not on Windows yet: tags (notes are there), and the Mac-only places (Xcode, simulators, Parallels).

