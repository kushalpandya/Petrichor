#!/bin/sh
# Fails if any key declared in Secrets.xcconfig.template, or its value from Secrets.xcconfig, is readable in a
# built app's Info.plist, executable or IntegrationKeys.bin.
# Usage: check-bundle-secrets.sh <Petrichor.app> <Secrets.xcconfig>
set -eu

app="$1"
config="$2"
names=$(sed -n 's/^[[:space:]]*\([A-Za-z_][A-Za-z0-9_]*\)[[:space:]]*=.*/\1/p' "$config.template")
contents="$app/Contents"
keys="$contents/Resources/IntegrationKeys.bin"
executable=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$contents/Info.plist")
plist=$(plutil -p "$contents/Info.plist")
binary_text=$(strings -a "$contents/MacOS/$executable" "$keys" 2>/dev/null || true)
status=0

[ -f "$keys" ] || { echo "FAIL: IntegrationKeys.bin is missing"; status=1; }

for name in $names; do
    if printf '%s' "$plist" | grep -q "$name"; then
        echo "FAIL: $name appears in Info.plist"
        status=1
    fi
    value=$(sed -n "s/^[[:space:]]*$name[[:space:]]*=[[:space:]]*//p" "$config" | sed 's/[[:space:]]*$//')
    [ -z "$value" ] && continue
    if printf '%s\n%s' "$plist" "$binary_text" | grep -qF "$value"; then
        echo "FAIL: the value of $name is readable in the app"
        status=1
    fi
done

[ "$status" -eq 0 ] && echo "OK: no readable secrets"
exit "$status"
