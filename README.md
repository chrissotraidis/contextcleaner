<p align="center">
  <img src="docs/images/icon.png" alt="Context Cleaner app icon, a blue C" width="112" height="112">
</p>

<h1 align="center">Context Cleaner</h1>

<p align="center">
  <strong>Find the gigabytes that Codex, Xcode and your build tools pile up on your Mac, and clear them in one go.</strong><br>
  A native macOS app, and now a Windows app too. It shows what each folder is and what removing it costs. It never deletes a thing: it moves what you approve to the Trash, and you empty it.
</p>

<p align="center">
  <a href="https://github.com/chrissotraidis/contextcleaner/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/chrissotraidis/contextcleaner?label=release&color=5E5CE6"></a>
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-0A84FF?logo=apple">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-arm64-0A84FF?logo=apple">
  <a href="windows/README.md"><img alt="Windows 10 and 11" src="https://img.shields.io/badge/Windows-10%20%26%2011-0078D4?logo=windows"></a>
  <img alt="Native SwiftUI" src="https://img.shields.io/badge/SwiftUI-native-FF9F0A?logo=swift&logoColor=white">
  <img alt="No dependencies" src="https://img.shields.io/badge/dependencies-none-8E8E93">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-8E8E93"></a>
  <img alt="Knows Codex worktrees and scratch" src="https://img.shields.io/badge/Codex-worktrees%20%26%20scratch-5E5CE6">
  <img alt="Never deletes files" src="https://img.shields.io/badge/deletes%20files-never-30D158">
  <img alt="Network: update checks only" src="https://img.shields.io/badge/network-update%20checks%20only-30D158">
  <img alt="Not notarized yet" src="https://img.shields.io/badge/notarized-not%20yet-FFD60A">
  <a href="https://discord.gg/xwHfUD2bxW"><img alt="Discord" src="https://img.shields.io/badge/Discord-join-5865F2?logo=discord&logoColor=white"></a>
</p>

<p align="center">
  <a href="https://github.com/chrissotraidis/contextcleaner/releases/latest"><b>Download</b></a> ·
  <a href="https://github.com/chrissotraidis/contextcleaner/releases/latest/download/Context-Cleaner-demo.mp4">Watch the 42-second video</a> ·
  <a href="docs/CHANGELOG.md">What's new</a> ·
  <a href="#faq">FAQ</a>
</p>

![Free Up Space grouped by kind: 103.6 GiB untouched for a day or longer, the build output, download cache and old build groups ticked, one command copied for all 7, and Open Terminal beside it](docs/images/free-up-space.png)

<sub>Screenshots use made-up demo folders.</sub>

## Why

Coding agents, Xcode, simulators and package managers write a lot to disk and never clean up. On the Mac this was built on, free space fell by 180 GiB in three days. Finder can show what's big, but not what wrote it, whether you still use it, or whether it comes back. Context Cleaner answers those three questions.

## How it works

1. **Scan.** It measures the places where these tools pile up data (sizes and dates), and reads git, read-only, for project folders. It reads a game file only to compare it with one of the same size in a project's ref folder.
2. **Answer.** Every folder gets one answer, with the reason and evidence on its card.
3. **Free Up Space.** Pick how long something must have sat untouched, filter to **Nothing lost** or group **By kind** or **By project** (a Codex worktree goes with its repository, with how many worktrees each project has), and tick what you want gone. Review first folders with a plain reason they may go are listed too, such as a folder git ignores that nothing has touched (Not in git) or a game version PadMint has replaced. They start unticked. The Overview has a shortcut: **Review … That Loses Nothing** takes everything that costs you nothing to one review.
4. **Review, then Move to Trash.** Every item is checked again, and one sheet shows exactly what will go: name, full path, size, what it is and what removing it costs, with Review first items on top and what stays, and why, at the end. If any are Review first, you confirm you've looked at them. Each item is then checked once more right before it moves.
5. **You empty the Trash.** Nothing is gone, and no space comes back, until you do. Until then **Put Back** returns one item or the whole cleanup to where it was, there or later in **History**. It never replaces anything that has taken an item's place.

It's all fixed rules: sizes, dates, git, open files. No AI model decides anything.

| Answer | What removing it costs |
|---|---|
| 🟢 **Safe to remove** | Nothing. You won't need it again. |
| 🔵 **Rebuildable** | You wait for the next build or download to recreate it. |
| 🟠 **Review first** | It may hold something that exists only there, such as files made by hand, a backup, or a folder git ignores (Not in git). Look inside first. |
| ⚪ **Not for the Trash** | App libraries and chat history (manage them in their apps), and folders that take no space on this Mac, such as files kept only in iCloud. |

Before the review and again at the move, every item is checked: anything gone, open in an app, changed since the scan, swapped for something else since you reviewed it, or linked to by another project is left out. So is anything holding a project's ref folder, or game files (disc images, ROMs) that can't be had again, at any depth. A game file can be had again when a project's ref folder in `~/GitHub` or `~/Developer` holds a byte-for-byte copy of it, or when it sits in build output of a project whose ref folder stays: building makes it again. A folder's name alone doesn't count inside folders tools fill, such as `node_modules` or fetched dependencies, so build folders still go. A whole Codex worktree is offered only when git has everything in it, and that's checked again too. Backups are never ticked for you, and Context Cleaner never moves a whole Downloads, `~/GitHub`, `~/Developer`, virtual machine or chat history.

<table>
  <tr>
    <td width="50%"><img src="docs/images/folders.png" alt="Folders: every folder biggest first, with its answer, and a card explaining a build folder and its old items"><br><sub><b>Folders.</b> Every folder, its answer and why.</sub></td>
    <td width="50%"><img src="docs/images/history.png" alt="History: space moved to the Trash each day for 30 days, totals, and each cleanup"><br><sub><b>History.</b> What you moved to the Trash, day by day, what each cleanup left out, and Put Back.</sub></td>
  </tr>
</table>

## Get it

1. Download the DMG from the [latest release](https://github.com/chrissotraidis/contextcleaner/releases/latest) and drag **Context Cleaner** to Applications.
2. It's signed but not notarized. The first time, open it, choose **Done**, then **System Settings › Privacy & Security › Open Anyway**.
3. The first launch shows what a scan reads and never does. Choose **Start Full Scan**; it takes a few minutes. macOS may ask about other apps' data; either answer is fine, it only reads sizes.
4. Open **Free Up Space**, second in the sidebar.

Needs an Apple silicon Mac with macOS 14 or later.

**On Windows 10 or 11:** download `Context-Cleaner-…-windows.zip` from the [Windows release](https://github.com/chrissotraidis/contextcleaner/releases/tag/windows-v0.1.5), unblock and extract it, and double-click **Context Cleaner.cmd**. Nothing to install; it runs on the Windows PowerShell every Windows has. It knows Windows' own places too (WSL and Docker disks, Steam libraries, shader caches, crash dumps, Windows Update downloads), moves what you tick to the Recycle Bin, and suggests moving games and Linux to a roomier drive instead of deleting them. See [Context Cleaner for Windows](windows/README.md).

<details>
<summary><b>What it looks at</b></summary>

| Group | Places |
|---|---|
| AI tools | Codex worktrees, scratch, private work, work folders, backups, tasks and conversations, and folders Codex made right in your home folder (release checks, device backups, test runs), task folders Codex tasks left in `~/.codex` and a task's work in its visualization folder; Claude Code's scratchpads in `/private/tmp`; Claude; Hugging Face; LM Studio; Ollama; DiffusionBee |
| Developer tools | Build folders in `~/GitHub` and `~/Developer`, and any folder of 500 MB or more that git ignores there; Xcode DerivedData and device support; simulators; Android emulator system images and NDKs; iPhone install caches; npm, pip, uv, Yarn, pnpm, Bun, NuGet, Go, ccache, Gradle, Homebrew and Playwright caches; Rust toolchains and Cargo's registry; apps' caches in `~/Library/Caches` (Apple's own are left alone); your temporary folder |
| Virtual machines | Parallels, Docker Desktop, UTM, Android emulators |
| Games | Steam, CrossOver, OpenEmu, PadMint game versions |
| Downloads | Your Downloads folder |

Turn any place off in **Settings › Coverage**, or add your own under **Your folders** there (the scan window's **Change Places…** opens it) or with **File › Add Folder to Scan**. Everything outside these places shows as "Everything else"; open it and it sizes the rest of your home folder, Library, Applications and each project in `~/GitHub` and `~/Developer`. Each row says when it last changed, and a folder no rule covers is described from what's inside it (a release check, a folder of backups and how new they are, or what fills it). Choose **Track** on any folder there to scan it item by item from then on: what sits untouched inside shows up in Free Up Space. Folders Codex made right in your home folder are tracked for you: macOS records which app made each folder, and Context Cleaner learns Codex's mark from the folders only Codex makes. When Everything else is large or growing fast, it looks on its own, and the overview names the biggest place and the one that grew most. A simulator's card lists its apps, biggest first, each with its installed build and its data, and copies Xcode's command to uninstall one or erase the device; the Devices card adds each app up across every simulator. For Parallels machines and Ollama models, the folder's card shows what's inside: the disk image, snapshots, suspended memory, drives kept in other folders and how to get space back, or each model with the command that removes it. For a running Windows machine, **Look Inside Windows** lists the biggest folders on its drives through Parallels Tools, reading sizes only.

</details>

## For agents and scripts

An agent can read the list and suggest what to clear. It can't move anything: a suggestion waits in the app, goes through the same checks and the same review, and you decide.

```sh
cc="/Applications/Context Cleaner.app/Contents/MacOS/ContextCleaner"
"$cc" scan                           # a fresh full scan, sizes and dates only
"$cc" list --json                    # what could go, by the app's rules and its last scan
"$cc" propose --from Codex --note "Finished release builds" PATH…
"$cc" status                         # free space, last scan, suggestions waiting
```

`propose` takes only items from `list`; anything else is refused by name. For a note on each item, pipe in `{"from":"…","items":[{"path":"…","note":"…"}]}`. On Windows, use [`Agent.ps1`](windows/README.md#for-agents-and-scripts).

<h2 id="faq">FAQ</h2>

<details>
<summary><b>Does it delete anything?</b></summary>

No. It moves what you approved to the Trash and never empties it. Nothing is gone until you do that yourself, and Put Back returns it until then.
</details>

<details>
<summary><b>Can I run it in a terminal instead?</b></summary>

Yes: **Copy as Command** copies one command that does the move. For each item it prints `Moved`, `Already gone` or `NOT moved` with the reason, then a count. It only counts an item as moved once it's gone. Long selections read their list from a file the app saves, so the command stays one short line.
</details>

<details>
<summary><b>What's the difference between Safe to remove, Rebuildable and Review first?</b></summary>

Safe to remove and Rebuildable lose nothing. Safe to remove means its project is finished or it's sat unused for weeks. Rebuildable means you still use it, so you'll wait for it to be rebuilt. Review first means it may hold something that exists nowhere else, so open it before removing it.
</details>

<details>
<summary><b>How does it know a project is backed up?</b></summary>

It asks git, read-only and offline: a remote, every commit pushed as of your last fetch, nothing uncommitted or stashed. Files git ignores, like `.env`, are named, because git never backs them up. If git can't run, for example because Xcode's license hasn't been accepted, the overview says project checks are off and gives the command that turns them on.
</details>

<details>
<summary><b>Why does removing a folder free less than its size?</b></summary>

APFS shares storage between copies of files (clones), and space only comes back when you empty the Trash. Context Cleaner counts the space clones share once, so a folder of clones shows what removing it frees, not the total of every copy.
</details>

<details>
<summary><b>Does it send my data anywhere?</b></summary>

No. No accounts or analytics, and nothing about your folders leaves your Mac. Scans, settings and History are files under `~/Library/Application Support/Context Cleaner`, never rewritten. The one network request is a daily check of GitHub's public release list for a newer Context Cleaner (Settings › General › Updates turns it off). A new version is kept and installed only if it matches the release's checksum and is signed by the same developer, and it replaces the app when you quit or choose Restart Now; the old one goes to the Trash.
</details>

<details>
<summary><b>Is it safe to paste its commands?</b></summary>

Every item is checked again when you copy it, and the command, quotes every name so the shell reads it as text, never moves a link, and stops working after an hour. Git is only ever read, with every setting that could run a program switched off. [SECURITY.md](SECURITY.md) has the details.
</details>

<details>
<summary><b>Can I stop it suggesting a folder?</b></summary>

Right-click it and choose **Ignore This Folder** (still scanned, never suggested) or **Stop Scanning This Folder** (not read at all; its size is the last one seen). Both show under **Ignored**, where **Turn Scanning Back On** undoes the second.
</details>

## Build from source

No dependencies; needs Xcode on Apple silicon.

```sh
git clone https://github.com/chrissotraidis/contextcleaner.git && cd contextcleaner
bash build-version.sh /absolute/path/to/new-output      # app, DMG and SHA-256
bash test-preserving.sh /absolute/path/to/new-tests     # fixtures only
```

More: [changelog](docs/CHANGELOG.md) · [design notes](docs/DESIGN.md) · [validation records](docs/validation)

## Help and license

Questions or bugs: [Discord](https://discord.gg/xwHfUD2bxW) or [open an issue](https://github.com/chrissotraidis/contextcleaner/issues/new/choose). Check screenshots for private paths before posting.

Context Cleaner is free and open source under the [MIT license](LICENSE). It's independent and not affiliated with OpenAI, Apple or any tool it looks at.
