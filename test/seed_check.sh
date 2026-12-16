#!/bin/sh
# lsd seeding: a bundle without an executable is not registered when another bundle with the same identifier has one (Preview: the system volume
# holds only Info.plist and icons, /Applications has ours); a bundle without a twin is registered.  Usage: seed_check.sh /path/to/lsd
set -e
LSD="${1:?path of lsd}"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mk() { # dir name id exe(0|1)
	mkdir -p "$1/$2.app/Contents/MacOS"
	printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string><key>CFBundleExecutable</key><string>%s</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleName</key><string>%s</string></dict></plist>\n' "$3" "$2" "$2" > "$1/$2.app/Contents/Info.plist"
	if [ "$4" = 1 ]; then printf '#!/bin/sh\n' > "$1/$2.app/Contents/MacOS/$2"; chmod +x "$1/$2.app/Contents/MacOS/$2"; fi
}
mk "$T/sys" Preview com.example.Preview 0; mk "$T/app" Preview com.example.Preview 1; mk "$T/other" Safari com.example.Safari 0
LSD_LOG=1 LSD_SEED_ROOTS="$T/sys:$T/app:$T/other" "$LSD" --write "$T/db" 2> "$T/log"
cat "$T/log"
grep -q "skipped .*/sys/Preview.app (com.example.Preview): no executable" "$T/log"
! grep -q "skipped .*Safari" "$T/log"
grep -q "2 applications registered" "$T/log"
echo "seed_check: ok"
