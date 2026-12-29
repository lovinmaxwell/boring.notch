#!/usr/bin/env bash
# Builds Notchyard.app for an update-enabled release and checks the result.
#
# Usage: script/release/build-app.sh <version> <output-dir> [build-setting=value ...]
#   <version>        1.2.3 style; becomes both CFBundleShortVersionString and
#                    CFBundleVersion, which Sparkle compares.
#   build settings   extra xcodebuild settings (local update tests pass
#                    SPARKLE_FEED_URL=http://127.0.0.1:…/appcast.xml).
# Environment:
#   SPARKLE_PUBLIC_ED_KEY  required: the EdDSA public key updates are signed with.
#   DERIVED_DATA_PATH      optional: reuse a DerivedData folder between builds.
#
# Notchyard has no Apple Developer ID, so the app is signed ad hoc ("Sign to Run
# Locally"). App Sandbox and the Hardened Runtime stay on everywhere. Library
# validation stays on for every embedded executable except the main app: ad-hoc
# code has no Team ID, so with library validation the app could not load its own
# frameworks and is killed at launch. NOTCHYARD_ADHOC_RELEASE=YES grants that one
# exception, and only the main app target reads it (RELEASING.md explains this
# and how a Developer ID build drops it).
#
# The checks at the end fail the build if any signed component has an entitlement
# outside its expected list, an executable lacks the Hardened Runtime, the App
# Sandbox is missing, or the signed XPC helper does not answer the app.
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

[[ $# -ge 2 ]] || die "usage: $0 <version> <output-dir> [build-setting=value ...]"
VERSION="$1"
OUT_DIR="$2"
shift 2

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version must look like 1.2.3, got '$VERSION'"
KEY="${SPARKLE_PUBLIC_ED_KEY:-}"
KEY_BYTES="$(printf '%s' "$KEY" | base64 --decode 2>/dev/null | wc -c | tr -d ' ')" || true
[[ "$KEY_BYTES" == 32 ]] || die "SPARKLE_PUBLIC_ED_KEY must be a base64 Ed25519 public key (32 bytes)"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
DERIVED="${DERIVED_DATA_PATH:-$WORK/DerivedData}"

xcodebuild archive \
  -project "$ROOT/boringNotch.xcodeproj" \
  -scheme boringNotch \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$WORK/Notchyard.xcarchive" \
  -derivedDataPath "$DERIVED" \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="$VERSION" \
  SPARKLE_PUBLIC_ED_KEY="$KEY" \
  NOTCHYARD_ADHOC_RELEASE=YES \
  CODE_SIGN_IDENTITY=- \
  DEVELOPMENT_TEAM= \
  ONLY_ACTIVE_ARCH=NO \
  "$@"

APP="$WORK/Notchyard.xcarchive/Products/Applications/Notchyard.app"
[[ -d "$APP" ]] || die "archive has no Notchyard.app"

# --- Version, update key and feed -------------------------------------------
plist_value() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist" 2>/dev/null || true; }
[[ "$(plist_value CFBundleShortVersionString)" == "$VERSION" ]] || die "CFBundleShortVersionString is not $VERSION"
[[ "$(plist_value CFBundleVersion)" == "$VERSION" ]] || die "CFBundleVersion is not $VERSION"
[[ "$(plist_value SUPublicEDKey)" == "$KEY" ]] || die "SUPublicEDKey in the app does not match SPARKLE_PUBLIC_ED_KEY"
FEED="$(plist_value SUFeedURL)"
[[ -n "$FEED" ]] || die "SUFeedURL is empty"
[[ -d "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc" ]] \
  || die "Sparkle's installer service is missing"

# --- Signatures, entitlements and the Hardened Runtime ------------------------
codesign --verify --deep --strict "$APP" || die "code signature does not verify"

entitlement_keys_of_file() { # <entitlements plist>
  plutil -convert json -o - "$1" | /usr/bin/python3 -c 'import json, sys; print("\n".join(sorted(json.load(sys.stdin))))'
}
signed_entitlement_keys() { # <code>
  local xml="$WORK/signed-entitlements.plist"
  codesign -d --entitlements - --xml "$1" > "$xml" 2>/dev/null || true
  if [[ -s "$xml" ]]; then entitlement_keys_of_file "$xml"; fi
}
expected_entitlement_keys() { # <path inside the app>
  case "$1" in
    Contents/MacOS/Notchyard)
      { entitlement_keys_of_file "$ROOT/boringNotch/boringNotch.entitlements"
        echo com.apple.security.cs.disable-library-validation; } | sort ;;
    Contents/XPCServices/BoringNotchXPCHelper.xpc/Contents/MacOS/BoringNotchXPCHelper)
      entitlement_keys_of_file "$ROOT/BoringNotchXPCHelper/BoringNotchXPCHelper.entitlements" ;;
    Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate)
      echo com.apple.application-identifier ;; # as Sparkle ships it
    *) ;;
  esac
}

CHECKED=0
while IFS= read -r -d '' FILE; do
  DESCRIPTION="$(file -b "$FILE")"
  [[ "$DESCRIPTION" == *Mach-O* ]] || continue
  REL="${FILE#"$APP"/}"
  ACTUAL="$(signed_entitlement_keys "$FILE")"
  EXPECTED="$(expected_entitlement_keys "$REL")"
  if [[ "$ACTUAL" != "$EXPECTED" ]]; then
    echo "expected entitlements of $REL:" >&2; echo "${EXPECTED:-  (none)}" >&2
    echo "signed entitlements:" >&2; echo "${ACTUAL:-  (none)}" >&2
    die "unexpected entitlements in $REL"
  fi
  if [[ "$DESCRIPTION" == *executable* && "$(codesign -dv "$FILE" 2>&1)" != *"flags="*"runtime"* ]]; then
    die "$REL runs without the Hardened Runtime (and so without library validation)"
  fi
  CHECKED=$((CHECKED + 1))
done < <(find "$APP" -type f -print0)
[[ "$CHECKED" -ge 5 ]] || die "found only $CHECKED signed components"
codesign -d --entitlements - --xml "$APP" > "$WORK/app-entitlements.plist" 2>/dev/null
[[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$WORK/app-entitlements.plist" 2>/dev/null)" == true ]] \
  || die "the App Sandbox is off"

# --- The signed XPC helper answers the app and refuses other callers ---------
# Debug builds are linker-signed and never set a code-signing requirement, so this
# is the only place the signed path runs before users get it.
PROBE_APP="$WORK/probe/Notchyard.app"
mkdir -p "$WORK/probe"
ditto "$APP" "$PROBE_APP"
xcrun swiftc -O "$ROOT/script/release/helper-probe.swift" -o "$WORK/helper-probe"
cp "$WORK/helper-probe" "$PROBE_APP/Contents/MacOS/probe-as-app"
codesign --force --sign - --identifier dev.lovinmaxwell.notchyard "$PROBE_APP/Contents/MacOS/probe-as-app"
cp "$WORK/helper-probe" "$PROBE_APP/Contents/MacOS/probe-as-other"
codesign --force --sign - --identifier dev.lovinmaxwell.notchyard.probe-other "$PROBE_APP/Contents/MacOS/probe-as-other"
"$PROBE_APP/Contents/MacOS/probe-as-app" || die "the signed XPC helper did not answer the app"
if "$PROBE_APP/Contents/MacOS/probe-as-other"; then
  die "the signed XPC helper answered a caller that is not the app"
fi

mkdir -p "$OUT_DIR"
rm -rf "$OUT_DIR/Notchyard.app"
ditto "$APP" "$OUT_DIR/Notchyard.app"
echo "Built Notchyard $VERSION (feed: $FEED) at $OUT_DIR/Notchyard.app"
