#!/usr/bin/env bash
# Checks a signed Notchyard.app before it goes anywhere.
#
# Release:  script/release/check-app.sh <Notchyard.app> <version> "Developer ID Application: Name (TEAMID)"
# Local tests only:
#           script/release/check-app.sh --local-adhoc-test <Notchyard.app> <version>
#
# Fails unless:
# - the version, the update key (SPARKLE_PUBLIC_ED_KEY when set) and the feed are right;
# - every signed component carries exactly its expected entitlements: the app and
#   the helper those in their .entitlements files, everything else none; the
#   library-validation exception is only accepted with --local-adhoc-test;
# - every executable runs with the Hardened Runtime and the app with the App Sandbox;
# - release: every component is signed by the same Developer ID team with a secure
#   timestamp;
# - the signed XPC helper answers the app and refuses other callers (Debug builds
#   are linker-signed and never set a code-signing requirement, so this is the only
#   place that path runs before users get it). In a release this includes refusing
#   an ad-hoc caller that claims the app's identifier: the helper also requires the
#   app's team.
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

if [[ "${1:-}" == --local-adhoc-test ]]; then
  [[ $# -eq 3 ]] || die "usage: $0 --local-adhoc-test <Notchyard.app> <version>"
  MODE=local-adhoc-test
  APP="$2"
  VERSION="$3"
  IDENTITY=-
  TEAM=
else
  [[ $# -eq 3 ]] || die "usage: $0 <Notchyard.app> <version> \"Developer ID Application: Name (TEAMID)\""
  MODE=release
  APP="$1"
  VERSION="$2"
  IDENTITY="$3"
  TEAM="${IDENTITY##*(}"
  TEAM="${TEAM%)}"
  [[ "$IDENTITY" == "Developer ID Application: "* && "$TEAM" =~ ^[A-Z0-9]{10}$ ]] \
    || die "release builds are checked against a \"Developer ID Application: Name (TEAMID)\" identity"
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# --- Version, update key and feed -------------------------------------------
plist_value() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist" 2>/dev/null || true; }
[[ "$(plist_value CFBundleIdentifier)" == dev.lovinmaxwell.notchyard* ]] || die "unexpected bundle identifier"
[[ "$(plist_value CFBundleShortVersionString)" == "$VERSION" ]] || die "CFBundleShortVersionString is not $VERSION"
[[ "$(plist_value CFBundleVersion)" == "$VERSION" ]] || die "CFBundleVersion is not $VERSION"
KEY="$(plist_value SUPublicEDKey)"
[[ "$(printf '%s' "$KEY" | base64 --decode 2>/dev/null | wc -c | tr -d ' ')" == 32 ]] || die "SUPublicEDKey is missing"
if [[ -n "${SPARKLE_PUBLIC_ED_KEY:-}" && "$KEY" != "$SPARKLE_PUBLIC_ED_KEY" ]]; then
  die "SUPublicEDKey in the app does not match SPARKLE_PUBLIC_ED_KEY"
fi
FEED="$(plist_value SUFeedURL)"
if [[ "$MODE" == release ]]; then
  [[ "$FEED" == https://* ]] || die "the feed is not HTTPS: $FEED"
fi
[[ -d "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc" ]] \
  || die "Sparkle's installer service is missing"

# --- Signatures, entitlements, Hardened Runtime, team ------------------------
codesign --verify --deep --strict "$APP" || die "the code signature does not verify"

keys_of() { # <entitlements plist>
  plutil -convert json -o - "$1" | /usr/bin/python3 -c 'import json, sys; print("\n".join(sorted(json.load(sys.stdin))))'
}
signed_keys() { # <code>
  codesign -d --entitlements - --xml "$1" > "$WORK/signed.plist" 2>/dev/null || true
  if [[ -s "$WORK/signed.plist" ]]; then keys_of "$WORK/signed.plist"; fi
}
expected_keys() { # <path inside the app>
  case "$1" in
    Contents/MacOS/Notchyard)
      { keys_of "$ROOT/boringNotch/boringNotch.entitlements"
        if [[ "$MODE" == local-adhoc-test ]]; then echo com.apple.security.cs.disable-library-validation; fi
      } | sort ;;
    Contents/XPCServices/BoringNotchXPCHelper.xpc/Contents/MacOS/BoringNotchXPCHelper)
      keys_of "$ROOT/BoringNotchXPCHelper/BoringNotchXPCHelper.entitlements" ;;
    *) ;;
  esac
}

CHECKED=0
while IFS= read -r -d '' FILE; do
  DESCRIPTION="$(file -b "$FILE")"
  [[ "$DESCRIPTION" == *Mach-O* ]] || continue
  REL="${FILE#"$APP"/}"
  ACTUAL="$(signed_keys "$FILE")"
  EXPECTED="$(expected_keys "$REL")"
  if [[ "$ACTUAL" != "$EXPECTED" ]]; then
    echo "expected entitlements of $REL:" >&2; echo "${EXPECTED:-  (none)}" >&2
    echo "signed entitlements:" >&2; echo "${ACTUAL:-  (none)}" >&2
    die "unexpected entitlements in $REL"
  fi
  INFO="$(codesign -dvv "$FILE" 2>&1)"
  if [[ "$DESCRIPTION" == *executable* && "$INFO" != *"flags="*"runtime"* ]]; then
    die "$REL runs without the Hardened Runtime (and so without library validation)"
  fi
  if [[ "$MODE" == release ]]; then
    [[ "$INFO" == *"Authority=Developer ID Application: "* ]] || die "$REL is not signed with Developer ID"
    [[ "$INFO" == *"TeamIdentifier=$TEAM"* ]] || die "$REL is not signed by team $TEAM"
    [[ "$INFO" == *"Timestamp="* ]] || die "$REL has no secure timestamp"
  fi
  CHECKED=$((CHECKED + 1))
done < <(find "$APP" -type f -print0)
[[ "$CHECKED" -ge 5 ]] || die "found only $CHECKED signed components"

codesign -d --entitlements - --xml "$APP" > "$WORK/app.plist" 2>/dev/null
[[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$WORK/app.plist" 2>/dev/null)" == true ]] \
  || die "the App Sandbox is off"

# --- The signed XPC helper answers the app and refuses other callers ---------
PROBE_APP="$WORK/probe/Notchyard.app"
mkdir -p "$WORK/probe"
ditto "$APP" "$PROBE_APP"
xcrun swiftc -O "$ROOT/script/release/helper-probe.swift" -o "$WORK/helper-probe"
probe() { # <name> <signing identity> <identifier>; prints the probe's answer, returns its status
  cp "$WORK/helper-probe" "$PROBE_APP/Contents/MacOS/$1"
  codesign --force --sign "$2" --timestamp=none --identifier "$3" "$PROBE_APP/Contents/MacOS/$1" 2>/dev/null
  "$PROBE_APP/Contents/MacOS/$1"
}
probe probe-as-app "$IDENTITY" dev.lovinmaxwell.notchyard || die "the signed XPC helper did not answer the app"
if probe probe-as-other "$IDENTITY" dev.lovinmaxwell.notchyard.probe-other; then
  die "the signed XPC helper answered a caller with another identifier"
fi
if [[ "$MODE" == release ]] && probe probe-adhoc-as-app - dev.lovinmaxwell.notchyard; then
  die "the signed XPC helper answered an ad-hoc caller from another team"
fi

echo "Checked $APP ($MODE): $CHECKED signed components, version $VERSION, feed $FEED"
