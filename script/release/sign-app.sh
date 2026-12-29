#!/usr/bin/env bash
# Signs every piece of a built Notchyard.app, inside out, for distribution.
#
# Release (the only kind that may be published):
#   script/release/sign-app.sh <Notchyard.app> "Developer ID Application: Name (TEAMID)"
#   Hardened Runtime and a secure timestamp on every piece; library validation on
#   everywhere; warns when the certificate has under 30 days left, fails when it
#   has expired.
#
# Local tests only, never published:
#   script/release/sign-app.sh --local-adhoc-test <Notchyard.app>
#   Signs ad hoc. Ad-hoc code has no Team ID, so library validation would refuse
#   the app's own frameworks; this mode alone gives the main app the
#   com.apple.security.cs.disable-library-validation exception. check-app.sh
#   rejects that exception unless it is run with --local-adhoc-test too, and the
#   release workflow never passes that flag.
#
# Entitlements come from the build's own signature (Xcode expands them from
# boringNotch.entitlements and BoringNotchXPCHelper.entitlements); check-app.sh
# compares them with those files.
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }
warn() {
  if [[ -n "${GITHUB_ACTIONS:-}" ]]; then echo "::warning::$*"; else echo "warning: $*" >&2; fi
}

if [[ "${1:-}" == --local-adhoc-test ]]; then
  [[ $# -eq 2 ]] || die "usage: $0 --local-adhoc-test <Notchyard.app>"
  MODE=local-adhoc-test
  APP="$2"
  IDENTITY=-
  TIMESTAMP=--timestamp=none
else
  [[ $# -eq 2 ]] || die "usage: $0 <Notchyard.app> \"Developer ID Application: Name (TEAMID)\""
  MODE=release
  APP="$1"
  IDENTITY="$2"
  TIMESTAMP=--timestamp
  [[ "$IDENTITY" == "Developer ID Application: "*" ("*")" ]] \
    || die "release builds are signed with a \"Developer ID Application: Name (TEAMID)\" identity, got '$IDENTITY'"
  CERT="$(security find-certificate -c "$IDENTITY" -p 2>/dev/null)" \
    || die "the certificate '$IDENTITY' is not in any keychain on this Mac"
  openssl x509 -noout -checkend 0 <<< "$CERT" >/dev/null \
    || die "the Developer ID certificate has expired: make a new one (RELEASING.md)"
  if ! openssl x509 -noout -checkend $((30 * 24 * 3600)) <<< "$CERT" >/dev/null; then
    warn "the Developer ID certificate expires on $(openssl x509 -noout -enddate <<< "$CERT" | cut -d= -f2): make a new one soon (RELEASING.md)"
  fi
fi
[[ -d "$APP/Contents/MacOS" ]] || die "no app at $APP"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

sign() { codesign --force --sign "$IDENTITY" --options runtime "$TIMESTAMP" "$@"; }

# Entitlements of an already signed bundle, minus the library-validation exception.
current_entitlements() { # <bundle> <output plist>
  codesign -d --entitlements - --xml "$1" > "$2" 2>/dev/null
  [[ -s "$2" ]] || die "$1 has no entitlements to keep"
  /usr/libexec/PlistBuddy -c "Delete :com.apple.security.cs.disable-library-validation" "$2" >/dev/null 2>&1 || true
}

# 1. Sparkle, in the order Sparkle documents for re-signing.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
[[ -d "$SPARKLE" ]] || die "Sparkle.framework is missing"
sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"

# 2. The other frameworks and libraries.
for ITEM in "$APP/Contents/Frameworks/"*; do
  [[ "$ITEM" == "$SPARKLE" ]] && continue
  sign "$ITEM"
done

# 3. Executables shipped as resources (the MediaRemote adapter's test client).
while IFS= read -r -d '' FILE; do
  [[ "$(file -b "$FILE")" == *Mach-O* ]] || continue
  sign --preserve-metadata=identifier "$FILE"
done < <(find "$APP/Contents/Resources" -type f -print0)

# 4. The XPC helper, with its own entitlements and library validation on.
HELPER="$APP/Contents/XPCServices/BoringNotchXPCHelper.xpc"
current_entitlements "$HELPER" "$WORK/helper.plist"
sign --entitlements "$WORK/helper.plist" "$HELPER"

# 5. The app itself, last.
current_entitlements "$APP" "$WORK/app.plist"
if [[ "$MODE" == local-adhoc-test ]]; then
  /usr/libexec/PlistBuddy -c "Add :com.apple.security.cs.disable-library-validation bool true" "$WORK/app.plist"
fi
sign --entitlements "$WORK/app.plist" "$APP"

codesign --verify --deep --strict "$APP" || die "the signed app does not verify"
echo "Signed $APP ($MODE, identity: $IDENTITY)"
