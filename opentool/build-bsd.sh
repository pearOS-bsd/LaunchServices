#!/bin/sh
# Builds `open` (the command line client of Launch Services) ON FreeBSD (pearOS) or on any host with clang + ld64.lld, no Mac and no header of Apple's (open.c declares what it uses):
#   sh build-bsd.sh OUTDIR        ->  OUTDIR/open   (the image installs it as /usr/bin/open)
# ../../darwinator/tests/macho-toolchain provides the libSystem text stub; CoreFoundation and CoreServices are text stubs made here (install names only, the symbols bind at run time to the Mac's frameworks).
set -e
OUT="${1:?output directory}"; H="$(cd "$(dirname "$0")" && pwd)"; P="$(dirname "$(dirname "$H")")"
LD=$(ls /usr/local/llvm*/bin/ld64.lld /usr/lib/llvm-*/bin/ld64.lld 2>/dev/null | tail -1)
[ -n "$LD" ] || { echo "ERROR: ld64.lld is needed"; exit 2; }
mkdir -p "$OUT/fw" "$OUT/o"
clang --target=x86_64-apple-macosx14.0 -nostdinc -ffreestanding -Wall -Wno-unused-function -O1 -c "$H/open.c" -o "$OUT/o/open.o"
for n in CoreFoundation CoreServices; do
	mkdir -p "$OUT/fw/$n.framework"
	printf -- "--- !tapi-tbd\ntbd-version:     4\ntargets:         [ x86_64-macos ]\ninstall-name:    '/System/Library/Frameworks/$n.framework/Versions/A/$n'\ncurrent-version: 1\nexports:\n  - targets:         [ x86_64-macos ]\n    symbols:         []\n...\n" > "$OUT/fw/$n.framework/$n.tbd"
done
$LD -arch x86_64 -platform_version macos 14.0 14.0 -undefined dynamic_lookup -F"$OUT/fw" -L"${DARWINATOR:-$P/darwinator}/tests/macho-toolchain" -lSystem -framework CoreFoundation -framework CoreServices -o "$OUT/open" "$OUT/o/open.o"
file "$OUT/open" | cut -c1-110
