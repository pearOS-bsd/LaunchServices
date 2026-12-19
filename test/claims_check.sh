#!/bin/sh
# lsd claims: builds a database from three probe applications (test/claims/*.plist) and compares their Claim records with what macOS 26.7.2's lsd wrote for the
# same Info.plists (test/claims_check.py).  Usage: claims_check.sh /path/to/lsd
set -e
LSD="${1:?path of lsd}"; H="$(cd "$(dirname "$0")" && pwd)"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
for n in ClaimProbe ClaimProbe2 ClaimProbe3; do
	mkdir -p "$T/apps/$n.app/Contents/MacOS"
	cp "$H/claims/$n.plist" "$T/apps/$n.app/Contents/Info.plist"
	printf '#!/bin/sh\n' > "$T/apps/$n.app/Contents/MacOS/$n"; chmod +x "$T/apps/$n.app/Contents/MacOS/$n"
done
LSD_LOG=1 LSD_SEED_ROOTS="$T/apps" "$LSD" --write "$T/db" 2> "$T/log"
cat "$T/log"
grep -q "claims of .*ClaimProbe3.app: 7 document types" "$T/log"
python3 "$H/claims_check.py" "$T/db"
echo "claims_check: ok"
