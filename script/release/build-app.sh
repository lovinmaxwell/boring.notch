#!/usr/bin/env bash
# Builds an unsigned-for-distribution Notchyard.app for a release.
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
# The archive is only signed ad hoc as a placeholder: it needs no certificate, so
# this step runs without any secret. script/release/sign-app.sh then signs every
# piece with Developer ID and check-app.sh checks the result. Until then the app
# cannot launch: the Hardened Runtime's library validation refuses its frameworks.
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
  CODE_SIGN_IDENTITY=- \
  DEVELOPMENT_TEAM= \
  ONLY_ACTIVE_ARCH=NO \
  "$@"

APP="$WORK/Notchyard.xcarchive/Products/Applications/Notchyard.app"
[[ -d "$APP" ]] || die "archive has no Notchyard.app"
mkdir -p "$OUT_DIR"
rm -rf "$OUT_DIR/Notchyard.app"
ditto "$APP" "$OUT_DIR/Notchyard.app"
echo "Built Notchyard $VERSION at $OUT_DIR/Notchyard.app (not yet signed for distribution)"
