#!/usr/bin/env bash
# Notarizes a file with Apple's notary service and staples the ticket.
#
# Usage: script/release/notarize.sh <file-to-submit> [<file-to-staple>]
#   Submit a .zip of the app and staple the .app, or submit and staple a .dmg.
# Environment (an App Store Connect API key, never printed):
#   NOTARY_KEY_FILE   path to the AuthKey_<id>.p8 file
#   NOTARY_KEY_ID     the key's ID
#   NOTARY_ISSUER_ID  the issuer ID shown above the keys in App Store Connect
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

[[ $# -ge 1 && $# -le 2 ]] || die "usage: $0 <file-to-submit> [<file-to-staple>]"
SUBMIT="$1"
STAPLE="${2:-$1}"
[[ -e "$SUBMIT" && -e "$STAPLE" ]] || die "missing $SUBMIT or $STAPLE"
[[ -s "${NOTARY_KEY_FILE:-}" && -n "${NOTARY_KEY_ID:-}" && -n "${NOTARY_ISSUER_ID:-}" ]] \
  || die "the notary API key is missing: set NOTARY_KEY_FILE, NOTARY_KEY_ID and NOTARY_ISSUER_ID (RELEASING.md)"

AUTH=(--key "$NOTARY_KEY_FILE" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")
RESULT="$(xcrun notarytool submit "$SUBMIT" "${AUTH[@]}" --wait --timeout 1h --output-format json)" \
  || die "notarytool could not submit $(basename "$SUBMIT"): check the notary API key secrets"
read -r STATUS ID < <(/usr/bin/python3 -c 'import json, sys; d = json.load(sys.stdin); print(d.get("status", ""), d.get("id", ""))' <<< "$RESULT")
if [[ "$STATUS" != Accepted ]]; then
  [[ -n "$ID" ]] && xcrun notarytool log "$ID" "${AUTH[@]}" >&2 || true
  die "Apple did not notarize $(basename "$SUBMIT") (status: ${STATUS:-unknown})"
fi
xcrun stapler staple "$STAPLE"
xcrun stapler validate "$STAPLE"
echo "Notarized and stapled $(basename "$STAPLE") (submission $ID)"
