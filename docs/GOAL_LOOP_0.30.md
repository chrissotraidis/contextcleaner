# Goal loop 0.30

Feedback from Dec 4: 37 GiB free on a 3.63 TiB disk that fills by several GiB a day. Free Up Space offered 398 GiB, but 318 GiB of it was Review first, much of it "May hold game files", and a copy failed with "Nothing copied. Left out 1: 1 changed since the scan." The owner keeps original game files only in each project's ref folder under ~/GitHub. Everything else that holds a game file is a copy or build output, which can go. Personal media such as ~/Movies stays where it is and is never suggested. Scheduled checks stay as they are.

## Outcome

Context Cleaner finds more that can really go, on the Mac and on Windows alike: build output and copies of game files are offered, original game files and ref folders never are, the 216 Codex worktrees can be judged a project at a time, rebuildable places it never looked at are covered, and a copy that fails says why and can be put right without a full scan.

## Defects to fix

1. **Any game file anywhere holds its folder back.** `holdsGameFiles` and `gameDataInside` (OverviewData.swift) hold back every folder with a ROM, a disc image or a ref-style folder (ref, roms, gamedata…) inside, at any depth. On this Mac that held back `bluewake-0.12.0-release/build/macos` (16.8 GiB, one 1.36 GiB game file), `darkpad-tv-display/work/angle-build` (13 GiB) and every app folder in `ipad-backups-20261119` (150 GiB), where 38 of 41 game files have a file of the same size in a ref folder. Read the ref folders of the projects in ~/GitHub and ~/Developer (`<project>/ref` and the other ref-style names), and let a game file stop holding its folder back when:
   - it has a byte-for-byte copy (same size, then the same SHA-256) in one of those ref folders, outside what is being moved; or
   - it sits in build output (a folder named build, build-…, …-build, generated, out, dist, obj, .cxx, DerivedData…) of a project whose ref folder in ~/GitHub or ~/Developer stays. A Codex worktree's project is read from its `.git` file.

   A project's own ref folder is never moved, and nor is anything holding one, outside build output. A game file with neither a copy nor a build to explain it holds its folder back as before. The look runs in the background after a scan and again, in full, just before a command is copied.
2. **216 worktrees, 545 GiB, judged one item at a time.** KartPad has 46 worktrees, 40 older than two weeks; BlueWake 33, 26 older. Free Up Space gets **By project**: every item grouped under the project it belongs to (a worktree counts for its repository), each group with its own tick box, its total and how many worktrees the project has.
3. **Rebuildable places it never looks at.** `~/Library/Caches` holds 70.6 GiB, of which only pip, Homebrew, Yarn, Playwright, Go and ccache were covered: Counterpart's cache alone is 41.7 GiB of downloaded models, prompt cache and virtual environments. Also missed: Rust toolchains (`~/.rustup/toolchains`, `~/.cargo/registry`), Context Cleaner's own staged builds (2.6 GiB, 155 builds), Codex task folders right in `~/.codex` (release-work, issue-investigations, tribespad-release-evidence) and a Codex task's work in its visualization folder (12.5 GiB under `~/.codex/visualizations/2026/11/29`). App caches are Rebuildable (apps make them again; Apple's own are left alone), toolchains and builds are Rebuildable, Codex task folders are Review first like other Codex scratch. Movies, Music and Pictures are never covered.
4. **A failed copy needs a full scan.** The copy-time check rightly leaves out an item changed since the scan, but the only way on is a full scan, minutes long, and a game-file hold reads the same as a stale one. When items are left out because they changed, the status line offers **Scan N Again and Copy**: it scans only the folders they're in, then copies again for everything that was ticked. A game-file hold says the game files have no copy in a ref folder.

## Windows

The same four, in `windows/ContextCleaner.Core.ps1` and `windows/ContextCleaner.ps1`: the check before moving and the scan's game-file answer use the ref folders under each project root the same way; Free Up Space gets By project; the Codex task folders and Rust caches are covered; a move that leaves items out as changed offers to scan those items again and move them. Windows has no ~/Library/Caches; its app caches stay as they are.

## Checks

1. Fixtures in a temporary folder: a project with `ref/game.z64`; a backup holding an identical copy (released), a different file of the same size (held) and a ref-style folder holding only copies (released); a worktree whose `.git` points at the project, with `build/game.z64` (released) and `ref/` (held); a build folder of a project without a ref folder (held). Copy-time and scan-time looks agree.
2. By project groups worktree items under their repository.
3. ~/Library/Caches children are Rebuildable app caches, com.apple.* is left out; the Rust, staged-build and Codex task places classify as stated.
4. Scan Again and Copy scans only the left-out items' folders and copies again.
5. Mac: `bash test-preserving.sh <new folder>` passes; the build has no warnings. Windows: `Tests\Run-Tests.ps1` in Windows PowerShell 5.1 passes in the Parallels VM.
6. 0.30.0 (build 73) and Windows 0.1.6: CHANGELOG, README and validation record. Built and installed in /Applications for review. Nothing is pushed or released.

