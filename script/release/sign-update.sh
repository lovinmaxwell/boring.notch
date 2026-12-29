#!/usr/bin/env bash
# Signs a Notchyard update DMG and writes its signed appcast.
#
# Usage: script/release/sign-update.sh <update.dmg> <download-url-prefix> <out-dir> [release-page-url]
#   The EdDSA private key is read from standard input and handed to Sparkle's
#   generate_appcast on its standard input; it is never written anywhere.
# Environment:
#   GENERATE_APPCAST  path to Sparkle's generate_appcast (same version as the app's Sparkle).
#
# Writes <out-dir>/appcast.xml: one item for the DMG, the DMG's EdDSA signature,
# and the feed's own signature (the app sets SURequireSignedFeed).
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

[[ $# -ge 3 && $# -le 4 ]] || die "usage: $0 <update.dmg> <download-url-prefix> <out-dir> [release-page-url]"
DMG="$1"
URL_PREFIX="$2"
OUT_DIR="$3"
RELEASE_PAGE="${4:-}"
[[ -f "$DMG" ]] || die "no DMG at $DMG"
[[ -x "${GENERATE_APPCAST:-}" ]] || die "set GENERATE_APPCAST to Sparkle's generate_appcast"
[[ ! -t 0 ]] || die "pipe the private key in on standard input"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/updates"
cp "$DMG" "$WORK/updates/"

ARGS=(--ed-key-file - --download-url-prefix "$URL_PREFIX" --maximum-versions 1 --maximum-deltas 0)
if [[ -n "$RELEASE_PAGE" ]]; then
  ARGS+=(--link "$RELEASE_PAGE" --full-release-notes-url "$RELEASE_PAGE")
fi
"$GENERATE_APPCAST" "${ARGS[@]}" -o "$WORK/updates/appcast.xml" "$WORK/updates"

mkdir -p "$OUT_DIR"
cp "$WORK/updates/appcast.xml" "$OUT_DIR/appcast.xml"
echo "Wrote $OUT_DIR/appcast.xml"
