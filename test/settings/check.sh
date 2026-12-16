#!/bin/sh
# Checks settingspanes against made-up extension bundles (no Apple file).  usage: check.sh /path/to/settingspanes
set -e
BIN="$1"
R=$(mktemp -d)
trap 'rm -rf "$R"' EXIT

mk() { # directory identifier name extension-point [SettingsExtensionAttributes body]
	mkdir -p "$R$1/Contents"
	cat > "$R$1/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$2</string>
<key>CFBundleDisplayName</key><string>$3</string>
<key>EXAppExtensionAttributes</key><dict>
<key>EXExtensionPointIdentifier</key><string>$4</string>
<key>SettingsExtensionAttributes</key><dict>$5</dict>
</dict></dict></plist>
EOF
}

E=/System/Library/ExtensionKit/Extensions
mk "$E/Look.appex" test.Look-Settings.extension Look com.apple.Settings.extension.ui \
   '<key>legacyBundleIdentifier</key><string>test.preference.look</string><key>allowsXAppleSystemPreferencesURLScheme</key><true/>'
mk "$E/Widget.appex" test.widget Widget com.apple.widgetkit-extension ''
mk "/Applications/Some.app/Contents/Extensions/Own.appex" test.Own-Settings.extension Own com.apple.Settings.extension.ui ''
mk "/Applications/Some.app/Contents/PlugIns/Dup.appex" test.Look-Settings.extension Duplicate com.apple.Settings.extension.ui ''

same() { [ "$1" = "$2" ] || { echo "FAIL $3: got '$1', want '$2'"; exit 1; }; echo "ok $3"; }
T=$(printf '\t')

same "$("$BIN" -r "$R" ids | tr '\n' ' ')" "test.Look-Settings.extension test.Own-Settings.extension " "only settings panes, one per identifier"
same "$("$BIN" -r "$R" list | head -1)" "Look${T}test.Look-Settings.extension${T}test.preference.look${T}allowsXAppleSystemPreferencesURLScheme,legacyBundleIdentifier" "name, legacy identifier, attributes"
same "$("$BIN" -r "$R" resolve 'x-apple.systempreferences:test.Look-Settings.extension?Dark')" "test.Look-Settings.extension${T}Dark" "URL with anchor"
same "$("$BIN" -r "$R" resolve 'x-apple.systempreferences:test.preference.look')" "test.Look-Settings.extension${T}-" "URL with the legacy identifier"
if "$BIN" -r "$R" resolve 'x-apple.systempreferences:test.widget' >/dev/null; then echo "FAIL a widget resolved"; exit 1; fi
if "$BIN" -r "$R" resolve 'https://test.Look-Settings.extension' >/dev/null; then echo "FAIL another scheme resolved"; exit 1; fi
echo "ok refusals"

mk "$E/Gen.appex" test.General General com.apple.Settings.extension.ui '<key>hosted_bundles</key><array><string>test.Sub</string></array>'
mk "$E/Sub.appex" test.Sub Hosted com.apple.Settings.extension.ui ''
S="$R/System/Applications/System Settings.app/Contents/Resources"
mkdir -p "$S"
cat > "$S/Sidebar.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><array>
<dict><key>content</key><array><string>test.General</string><string>test.absent</string></array></dict>
<dict><key>content</key><array><string>test.absent</string></array></dict>
<dict><key>catch_all</key><true/></dict>
<dict><key>content</key><array><string>test.Look-Settings.extension</string></array></dict>
</array></plist>
EOF
same "$("$BIN" -r "$R" sidebar | tr '\n' '|')" "General||Own||Look|" "sidebar order, catch-all, hosted and absent panes"
