#!/usr/bin/env bash
# One-time setup of everything the release workflow needs. Run it yourself:
#
#   script/release/setup-release-secrets.sh \
#     --developer-id-p12 ~/Desktop/DeveloperID.p12 \
#     --notary-key ~/Downloads/AuthKey_ABC123DEFG.p8 \
#     --notary-key-id ABC123DEFG \
#     --notary-issuer 01234567-89ab-cdef-0123-456789abcdef
#
# It asks for the .p12 password on the terminal (or reads it from standard input
# when that is not a terminal) and never prints a secret. It sets, in the
# repository lovinmaxwell/boring.notch:
#   secrets   DEVELOPER_ID_P12_BASE64, DEVELOPER_ID_P12_PASSWORD   (signing)
#             NOTARY_API_KEY, NOTARY_API_KEY_ID, NOTARY_API_ISSUER_ID (notarization)
#             SPARKLE_PRIVATE_KEY                                  (update signing)
#   variable  SPARKLE_PUBLIC_ED_KEY (public; built into the app as SUPublicEDKey)
#
# The update signing key pair is made with Sparkle's own generate_keys (the Sparkle
# version pinned in the project) and kept in your login Keychain under the account
# "notchyard"; an existing pair is reused, never replaced. Its private key goes to
# the secret through a pipe, never a file. macOS asks once whether `security` may
# read that Keychain item: allow it. The script prints only the public key.
#
# Each part can be run alone: leave out --developer-id-p12 or the --notary-* options
# to skip that part. Needs Xcode and the GitHub CLI signed in as a repository admin.
set -euo pipefail

REPO="${NOTCHYARD_REPO:-lovinmaxwell/boring.notch}"
ACCOUNT="notchyard"
KEYCHAIN_SERVICE="https://sparkle-project.org" # the item Sparkle's generate_keys writes

die() { echo "error: $*" >&2; exit 1; }

P12=""; NOTARY_KEY=""; NOTARY_KEY_ID=""; NOTARY_ISSUER=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --developer-id-p12) P12="${2:?}"; shift 2 ;;
    --notary-key) NOTARY_KEY="${2:?}"; shift 2 ;;
    --notary-key-id) NOTARY_KEY_ID="${2:?}"; shift 2 ;;
    --notary-issuer) NOTARY_ISSUER="${2:?}"; shift 2 ;;
    *) die "unknown option $1 (see the top of this script)" ;;
  esac
done
if [[ -n "$NOTARY_KEY$NOTARY_KEY_ID$NOTARY_ISSUER" ]]; then
  [[ -n "$NOTARY_KEY" && -n "$NOTARY_KEY_ID" && -n "$NOTARY_ISSUER" ]] \
    || die "give all three: --notary-key, --notary-key-id and --notary-issuer"
  [[ "$(head -1 "$NOTARY_KEY")" == "-----BEGIN PRIVATE KEY-----" ]] || die "$NOTARY_KEY is not an App Store Connect .p8 key"
  [[ "$NOTARY_KEY_ID" =~ ^[A-Z0-9]{10}$ ]] || die "the notary key ID is 10 letters and digits"
  [[ "$NOTARY_ISSUER" =~ ^[0-9a-f-]{36}$ ]] || die "the issuer ID is a UUID like 01234567-89ab-cdef-0123-456789abcdef"
fi
if [[ -n "$P12" ]]; then
  [[ -s "$P12" ]] || die "no .p12 file at $P12"
fi

command -v gh >/dev/null || die "install the GitHub CLI (brew install gh) and run gh auth login"
gh auth status >/dev/null 2>&1 || die "run gh auth login first"

# --- Developer ID certificate --------------------------------------------------
if [[ -n "$P12" ]]; then
  if [[ -t 0 ]]; then
    read -rsp "Password of $(basename "$P12"): " P12_PASSWORD; echo >&2
  else
    IFS= read -r P12_PASSWORD
  fi
  [[ -n "$P12_PASSWORD" ]] || die "the .p12 password is empty"
  base64 -i "$P12" | gh secret set DEVELOPER_ID_P12_BASE64 --repo "$REPO" --app actions >/dev/null
  printf '%s' "$P12_PASSWORD" | gh secret set DEVELOPER_ID_P12_PASSWORD --repo "$REPO" --app actions >/dev/null
  unset P12_PASSWORD
  echo "Set the Developer ID certificate secrets." >&2
fi

# --- Notary API key ------------------------------------------------------------
if [[ -n "$NOTARY_KEY" ]]; then
  gh secret set NOTARY_API_KEY --repo "$REPO" --app actions < "$NOTARY_KEY" >/dev/null
  printf '%s' "$NOTARY_KEY_ID" | gh secret set NOTARY_API_KEY_ID --repo "$REPO" --app actions >/dev/null
  printf '%s' "$NOTARY_ISSUER" | gh secret set NOTARY_API_ISSUER_ID --repo "$REPO" --app actions >/dev/null
  echo "Set the notary API key secrets." >&2
fi

# --- Update signing key (EdDSA) -----------------------------------------------
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
echo "Fetching Sparkle's tools (the version pinned in the project)…" >&2
xcodebuild -resolvePackageDependencies \
  -project "$ROOT/boringNotch.xcodeproj" \
  -clonedSourcePackagesDirPath "$WORK/SourcePackages" >/dev/null
GENERATE_KEYS="$WORK/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys"
[[ -x "$GENERATE_KEYS" ]] || die "Sparkle's generate_keys was not found"

"$GENERATE_KEYS" --account "$ACCOUNT" >/dev/null # creates the pair, or reuses the existing one
PUBLIC_KEY="$("$GENERATE_KEYS" --account "$ACCOUNT" -p)"
[[ "$(printf '%s' "$PUBLIC_KEY" | base64 --decode 2>/dev/null | wc -c | tr -d ' ')" == 32 ]] \
  || die "generate_keys did not return an Ed25519 public key"
# Installed copies only accept updates signed with the key they were built with.
if EXISTING="$(gh variable get SPARKLE_PUBLIC_ED_KEY --repo "$REPO" 2>/dev/null)" && [[ -n "$EXISTING" ]]; then
  [[ "$EXISTING" == "$PUBLIC_KEY" ]] \
    || die "$REPO already uses a different update key ($EXISTING). Import that key with generate_keys -f instead of making a new one."
fi
security find-generic-password -a "$ACCOUNT" -s "$KEYCHAIN_SERVICE" -w \
  | gh secret set SPARKLE_PRIVATE_KEY --repo "$REPO" --app actions >/dev/null
gh variable set SPARKLE_PUBLIC_ED_KEY --repo "$REPO" --body "$PUBLIC_KEY" >/dev/null

echo "$PUBLIC_KEY"
cat >&2 <<EOF

Done. The update signing public key above is in the variable SPARKLE_PUBLIC_ED_KEY
of $REPO; its private key is in your login Keychain (account "$ACCOUNT") and in the
secret SPARKLE_PRIVATE_KEY.

Back up that private key somewhere safe and offline (for example your password
manager); this prints it for the backup:
  security find-generic-password -a $ACCOUNT -s $KEYCHAIN_SERVICE -w
Keep the .p8 file too (App Store Connect lets you download it only once), then
delete the .p12 export you made for this script.
EOF
