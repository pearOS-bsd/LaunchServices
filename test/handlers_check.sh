#!/bin/sh
# lsd default handlers: builds a database with an LSHandlers file and checks the HandlerPref records.  Usage: handlers_check.sh /path/to/lsd
set -e
LSD="${1:?path of lsd}"; H="$(cd "$(dirname "$0")" && pwd)"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat > "$T/secure.plist" <<X
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>LSHandlers</key><array>
<dict><key>LSHandlerContentType</key><string>com.pearos.Probe.Type</string><key>LSHandlerRoleViewer</key><string>com.pearos.b</string><key>LSHandlerRoleAll</key><string>com.pearos.A</string>
<key>LSHandlerPreferredVersions</key><dict><key>LSHandlerRoleAll</key><string>1.2</string></dict><key>LSHandlerModificationDate</key><integer>700000000</integer></dict>
<dict><key>LSHandlerURLScheme</key><string>pearprobe</string><key>LSHandlerRoleViewer</key><string>com.pearos.b</string><key>LSHandlerRoleAll</key><string>com.pearos.a</string></dict>
</array></dict></plist>
X
mkdir "$T/apps"
LSD_SEED_ROOTS="$T/apps" LSD_PREFS="$T/secure.plist" "$LSD" --write "$T/db"
python3 "$H/handlers_check.py" "$T/db" "$H/claims_check.py"
echo "handlers_check: ok"
