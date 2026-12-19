# opentool: `open`, the command line client of Launch Services

The Mac's `/usr/bin/open` for pearOS (installed by `iso/build.sh` as `/usr/bin/open`).  Plain C with its own declarations (no Apple header), built with clang + ld64.lld (`sh build-bsd.sh OUT`, `DARWINATOR=` points at the repository that holds `tests/macho-toolchain`).

It goes through Launch Services like a click in the Dock: `LSOpenCFURLRef` (paths, URLs), `LSOpenFromURLSpec` (`-a`, `-b`, `-e`, `-t`, with files), `LSOpenApplication` (`--args`), `LSCopyApplicationURLsForBundleIdentifier` (`-b`).

| call | result on pearOS (ISO 43, 2026-12-19) |
|---|---|
| `open -b com.apple.calculator` | the bundle id is found in the lsd database; the application starts |
| `open -a NAME`, `open PATH.app` | the application starts (also Pafari, TextEdit, KeyboardSetupAssistant) |
| `open FILE`, `open URL` | -10814 (no application knows how to open it): the lsd database has Bundle records but no Claim records, so Launch Services finds no default handler for a type or a URL scheme (LaunchServices/lsd/apps.m: "Claims, types and services are not written yet"; layout of the Claim record: research LAUNCHSERVICES-WIRE.md 5.14, fields w0..w9 not decoded) |
| `open -a APP FILE` | the application starts; the file is NOT delivered (the 'odoc' Apple event has no route: appleeventsd only answers the check-in) |
| any launch | the tool prints `LSOpenURLsWithRole() failed with error -600` and exits 1 although the process was started: the client library of Launch Services finds no record of the new process in launchservicesd right after the launch (the Dock ignores the status) |

Not done: `-W`, `-f`, `-i`, `-o`, `-s`; `-R` opens the folder that holds the item in the Finder (does not select it).
