# Security

Context Cleaner reads folder sizes and dates, and moves what you approve to the Trash (on Windows, the Recycle Bin). To tell a copy of a game file from the original, it also reads a disc image or ROM that has a file of the same size in a project's ref folder, and compares the two by SHA-256. It never deletes your files and never empties the Trash. It moves only what you approved in a review, and can put it back. Its only network use is checking GitHub once a day for a newer version of itself, which you can turn off in Settings › General › Updates.

## What it's built to withstand

| Risk | What Context Cleaner does |
|---|---|
| A folder you downloaded or copied carries its own git config that names a program to run (fsmonitor, a filter, a signature checker) | Every git read switches those settings off with `-c`, which wins over every config file, and empties each filter the config names. Git runs read-only and offline, with no prompts, no hooks and no optional locks. Without Apple's developer tools, git isn't run at all |
| A file name that is really shell code, such as `$(…)` or a backtick | Every name in a copied command is single-quoted, so the shell reads it as text. This is tested in zsh and bash with quotes, `$(…)`, backticks, backslashes, `!`, newlines and globs |
| Names with control or invisible characters, which could garble the terminal or hide what a command says | Never put in a command |
| A link where a folder was | Never moved, at copy time or when the command runs. Finder would move what it points to |
| A tampered or substituted update | An update is installed only if the DMG matches the release's SHA256SUMS.txt (a release without one is never installed) and the app inside passes a strict code-signature check: a certificate Apple issued, the same team ID as the app running now, and the version its release says, which must be newer. The download is checked in the temporary folder; only an app that passed is kept, and its signature is checked again just before it's installed. An ad-hoc signed copy never updates itself. The swap waits for the app to quit, replaces only the build that was running, keeps the old app until the new one is in place, and moves the old one to the Trash |
| Deleting game files you can't download again | Folders holding disc images or ROMs (.iso, .rvz, .wbfs, .z64, .v64, .sfc, .gba, .nds, .cue, .chd, .mpq, .wad and similar) or a ref-style folder are never offered whole. Before the review, or before a command is copied, every item is walked again at any depth; one holding game files or a ref, refs, reference, original, roms or isos folder is left out, and so is one too big to walk in time or with a folder inside that can't be read. A ref-style name doesn't count inside folders tools fill (node_modules, fetched and vendored dependencies, tests, .NET's obj, CMakeFiles, a library's docs/reference); game files there still do. A .cue sheet counts with a track (.bin, .img) beside it, and the track with it |
| Something else sitting where a reviewed item was | The review remembers the item itself (its volume and file number; on Windows, when it was made), not only its path. Anything else at that path stays |
| An item another project depends on | A project's links are read, and an item one of them leads into stays unless that project goes too |
| An agent or script that asks for too much | It can only suggest, and only items the app's own rules offer. A suggestion moves nothing: it goes through the same checks and the same review, and a person decides |
| Put Back replacing newer work | It never replaces anything: if something sits at the original place, the item stays in the Trash |
| A command pasted much later, from clipboard history | Checks the clock first and moves nothing after an hour |
| A command that reaches too far | Only paths inside your home folder, your temporary folder, or Claude Code's scratchpads in /private/tmp (only when you own that folder, and never the folder itself). Never home itself, its top-level folders, a folder directly in ~/Library, keychains, iCloud Drive, `.ssh`, `.gnupg` or the Trash. Virtual machines, simulators, chat history and app libraries are never offered whole |
| Something changed between the scan and the move | Each item is checked before the review, and again right before it moves (or when you copy a command): anything gone, open in an app, or changed anywhere inside since the scan is left out. Items with no date from the scan count as changed. If open files can't be checked, nothing moves. Clean worktrees, and projects from Everything else, get git's full test again |
| Reading files it shouldn't | Only metadata. The few small files it reads (git pointers, manifests, plists) must be regular files under 1 MiB, never through a link, never a pipe. iCloud placeholders aren't downloaded |
| Telling git a worktree is gone | Only in a real repository inside your home folder, with git's fsmonitor and hooks off |
| Its own data | New files only, written whole to a temporary file and then moved into place without replacing anything, so a full disk or a crash never leaves a half-written file. Created with `O_EXCL` and `O_NOFOLLOW`, readable by you alone, under `~/Library/Application Support/Context Cleaner`. Open files are saved one line per app and item, so each scan stays small |
| Code injected into the app | Built with the hardened runtime |

The app moves items with macOS's own Trash function and puts them back with a rename that fails if anything is in the way. A copied command uses macOS's `trash` tool, or Finder as a fallback.

## Out of scope

Another program running as you can already change your files, so it can also change Context Cleaner's saved data. Context Cleaner doesn't try to defend against software you've already let run.

## Reporting a problem

Please use **Report a vulnerability** on the repository's Security tab, which keeps the report private. For anything else, open an issue.
