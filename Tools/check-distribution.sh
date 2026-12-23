#!/bin/bash
# Checks that this Mac can sign, notarize and package Typio for direct
# download. Reads no secrets: it only asks the Keychain and notarytool
# whether things exist and work.
#
#   Tools/check-distribution.sh
#
# Exits non-zero if anything required is missing, with what to do about it.

set -uo pipefail
cd "$(dirname "$0")/.."

TEAM_ID="${TEAM_ID:-}"
NOTARY_PROFILE=${TYPIO_NOTARY_PROFILE:-YOUR_NOTARY_PROFILE}
failures=0

ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
warn() { printf '  \033[33m!\033[0m %s\n' "$1"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$1"; failures=$((failures + 1)); }

echo "Xcode"
if path=$(xcode-select -p 2>/dev/null) && [ -d "$path" ]; then ok "$(xcodebuild -version | head -1) at $path"; else fail "Xcode isn't selected. Install Xcode, then run: sudo xcode-select -s /Applications/Xcode.app"; fi
for tool in notarytool stapler; do
    xcrun --find "$tool" >/dev/null 2>&1 && ok "$tool" || fail "$tool is missing. Install Xcode's command-line tools."
done

echo "Signing identity (team $TEAM_ID)"
identity=$(security find-identity -v -p codesigning | grep -o "\"Developer ID Application: [^\"]*($TEAM_ID)\"" | head -1 | tr -d '"')
if [ -z "$identity" ]; then
    fail "No Developer ID Application certificate for team $TEAM_ID in the Keychain. In Xcode → Settings → Accounts → Manage Certificates, add \"Developer ID Application\"."
else
    expiry=$(security find-certificate -c "$identity" -p | openssl x509 -noout -enddate | cut -d= -f2)
    days=$(( ( $(date -j -f "%b %d %T %Y %Z" "$expiry" +%s) - $(date +%s) ) / 86400 ))
    if [ "$days" -lt 0 ]; then fail "$identity expired on $expiry. Renew it in Xcode → Settings → Accounts."
    elif [ "$days" -lt 90 ]; then warn "$identity expires in $days days ($expiry). Renew it before then; installed copies keep working."
    else ok "$identity (expires in $days days)"; fi
fi

echo "Notarization"
if xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
    ok "Keychain profile \"$NOTARY_PROFILE\" signs in to Apple's notary service"
else
    fail "Keychain profile \"$NOTARY_PROFILE\" doesn't work. Create it once (it asks for an app-specific password and stores it in the Keychain): xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <your Apple Account> --team-id $TEAM_ID"
fi

echo "Updates (Sparkle)"
sparkle=$(find build/DerivedData/SourcePackages/artifacts -path "*Sparkle/bin/generate_keys" 2>/dev/null | head -1)
if [ -z "$sparkle" ]; then
    warn "Sparkle's tools aren't downloaded yet; any build fetches them."
elif public=$("$sparkle" --account typio -p 2>/dev/null) && grep -q "$public" Config/Typio.xcconfig; then
    ok "Update signing key is in the Keychain and matches the app"
else
    fail "Typio's update signing key isn't in this Mac's Keychain (account typio), or doesn't match TYPIO_SPARKLE_PUBLIC_KEY. Import it from the Mac that has it: generate_keys --account typio -x / -f."
fi
ok "Update feed: MaclovingKit (macloving.app/api/v1/apps/typio/appcast.xml)"

echo
if [ "$failures" -eq 0 ]; then echo "Ready to sign, notarize and package Typio."; else echo "$failures problem(s) to fix first."; fi
exit "$failures"
