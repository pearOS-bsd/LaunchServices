#!/bin/sh
# lsd Services menu records: builds a database with the probe application and checks its Service records.  Usage: services_check.sh /path/to/lsd
set -e
LSD="${1:?path of lsd}"; H="$(cd "$(dirname "$0")" && pwd)"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/apps/ServiceProbe.app/Contents/MacOS"
cp "$H/services/Info.plist" "$T/apps/ServiceProbe.app/Contents/"
printf '#!/bin/sh\n' > "$T/apps/ServiceProbe.app/Contents/MacOS/ServiceProbe"; chmod +x "$T/apps/ServiceProbe.app/Contents/MacOS/ServiceProbe"
LSD_SEED_ROOTS="$T/apps" LSD_PREFS="$T/secure.plist" "$LSD" --write "$T/db"
python3 "$H/services_check.py" "$T/db" "$H/claims_check.py"
echo "services_check: ok"
