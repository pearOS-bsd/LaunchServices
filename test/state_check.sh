#!/bin/sh
# what com.apple.lsd.modifydb changed survives a restart of lsd: the state file next to the store is applied by the next build.  Usage: state_check.sh /path/to/lsd
set -e
LSD="${1:?path of lsd}"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
T=$(cd "$T" && pwd -P)
for n in Kept Gone Added; do
	d="$T/apps/$n.app"; [ "$n" = Added ] && d="$T/elsewhere/$n.app"
	mkdir -p "$d/Contents"
	printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.pearos.state.%s</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>\n' "$n" > "$d/Contents/Info.plist"
done
build() { LSD_SEED_ROOTS="$T/apps" LSD_PREFS="$T/secure.plist" "$LSD" --write "$T/db"; }
has() { grep -a -q "com.pearos.state.$1" "$T/db"; }
build
has Kept && has Gone && ! has Added || { echo "state_check: FAIL, without a state file"; exit 1; }
cat > "$T/db.lsdstate" <<X
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>Registered</key><array><string>$T/elsewhere/Added.app</string></array>
<key>Unregistered</key><array><string>$T/apps/Gone.app</string></array>
<key>ExtensionPoints</key><array><dict><key>name</key><string>com.pearos.state.point</string><key>platform</key><integer>1</integer><key>info</key><dict/></dict></array>
</dict></plist>
X
build
has Kept || { echo "state_check: FAIL, Kept is missing"; exit 1; }
! has Gone || { echo "state_check: FAIL, the unregistered bundle is still there"; exit 1; }
has Added || { echo "state_check: FAIL, the registered bundle is missing"; exit 1; }
has point || { echo "state_check: FAIL, the registered extension point is missing"; exit 1; }
echo "state_check: ok"
