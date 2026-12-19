# opentool: `open`, the command line client of Launch Services

The Mac's `/usr/bin/open` for pearOS (installed by `iso/build.sh` as `/usr/bin/open`).  Plain C with its own declarations (no Apple header), built with clang + ld64.lld (`sh build-bsd.sh OUT`, `DARWINATOR=` points at the repository that holds `tests/macho-toolchain`).

It goes through Launch Services like a click in the Dock: `LSOpenCFURLRef` (paths, URLs), `LSOpenFromURLSpec` (`-a`, `-b`, `-e`, `-t`, with files), `LSOpenApplication` (`--args`), `LSCopyApplicationURLsForBundleIdentifier` (`-b`).

| call | result on pearOS (ISO 43, 2026-12-19) |
|---|---|
| `open -b com.apple.calculator` | the bundle id is found in the lsd database; the application starts |
| `open -a NAME`, `open PATH.app` | the application starts (also Pafari, TextEdit, KeyboardSetupAssistant) |
| `open FILE`, `open URL` | the default application of the type or scheme starts (2026-12-19, own VM): lsd now writes Claim records (lsd/claims.m), so `.txt` goes to TextEdit, `.png` / `.pdf` to the application whose claim wins, https to the browser; exit 0 |
| `open -a APP FILE`, `-b ID FILE` | the application starts and the file arrives as the 'odoc' Apple event: Apple's AE.framework in this tool announces the launched process to appleeventsd (command 700), looks it up (300, answered when the process has checked in) and sends the event to its port; Preview shows the PNG, TextEdit receives the open request |
| any launch | exit 0 (was: `LSOpenURLsWithRole() failed with error -600`, exit 1): launchservicesd's answer to 600 (`_CASNotifyServerSideAboutLaunchedApplication`) carried -600 because the pid is a uint64 in the Mac's message and was read as an int64; now the record of the launched process is made from the client's info |
| `-a NAME` | a bundle in /System/Applications that holds only the Mac's resources (no program) is passed over for one that has a program (Preview: /Applications) |

Not done: `-W`, `-f`, `-i`, `-o`, `-s`; `-R` opens the folder that holds the item in the Finder (does not select it).
