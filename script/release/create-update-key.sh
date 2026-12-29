#!/usr/bin/env bash
# One-time setup for Notchyard's update signing key. Run it yourself on your Mac:
#
#   script/release/create-update-key.sh
#
# It
#   1. makes an EdDSA (Ed25519) key pair with Sparkle's own generate_keys tool
#      (Sparkle version pinned in the Xcode project); the private key stays in
#      your login Keychain under the account "notchyard". If that Keychain item
#      already exists it is reused, never replaced;
#   2. sends the private key to the repository secret SPARKLE_PRIVATE_KEY with
#      `gh secret set`, through a pipe on standard input (never a file, the
#      terminal or the command line);
#   3. stores the public key in the repository variable SPARKLE_PUBLIC_ED_KEY,
#      which the release workflow builds into the app as SUPublicEDKey;
#   4. prints only the public key.
#
# macOS asks once whether `security` may read the new Keychain item: allow it.
# Needs: Xcode, and the GitHub CLI signed in with admin access to the repository.
set -euo pipefail

REPO="${NOTCHYARD_REPO:-lovinmaxwell/boring.notch}"
ACCOUNT="notchyard"
# The Keychain item generate_keys writes (see Sparkle's generate_keys --help).
KEYCHAIN_SERVICE="https://sparkle-project.org"

die() { echo "error: $*" >&2; exit 1; }

command -v gh >/dev/null || die "install the GitHub CLI (brew install gh) and run gh auth login"
gh auth status >/dev/null 2>&1 || die "run gh auth login first"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "Fetching Sparkle's tools (the version pinned in the project)…" >&2
xcodebuild -resolvePackageDependencies \
  -project "$ROOT/boringNotch.xcodeproj" \
  -clonedSourcePackagesDirPath "$WORK/SourcePackages" >/dev/null
GENERATE_KEYS="$WORK/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys"
[[ -x "$GENERATE_KEYS" ]] || die "Sparkle's generate_keys was not found"

# Creates the pair, or reuses the existing one for this account. Its output
# (the public key and Info.plist hint) is not needed; -p below prints the key.
"$GENERATE_KEYS" --account "$ACCOUNT" >/dev/null
PUBLIC_KEY="$("$GENERATE_KEYS" --account "$ACCOUNT" -p)"
[[ "$(printf '%s' "$PUBLIC_KEY" | base64 --decode 2>/dev/null | wc -c | tr -d ' ')" == 32 ]] \
  || die "generate_keys did not return an Ed25519 public key"

# Never replace a key that releases are already signed with: installed copies
# only accept updates signed by the key they were built with.
if EXISTING="$(gh variable get SPARKLE_PUBLIC_ED_KEY --repo "$REPO" 2>/dev/null)" && [[ -n "$EXISTING" ]]; then
  [[ "$EXISTING" == "$PUBLIC_KEY" ]] || die "$REPO already uses a different public key ($EXISTING). Import that key with generate_keys -f instead of making a new one."
fi

security find-generic-password -a "$ACCOUNT" -s "$KEYCHAIN_SERVICE" -w \
  | gh secret set SPARKLE_PRIVATE_KEY --repo "$REPO" --app actions >/dev/null
gh variable set SPARKLE_PUBLIC_ED_KEY --repo "$REPO" --body "$PUBLIC_KEY" >/dev/null

echo "$PUBLIC_KEY"
cat >&2 <<EOF

Done. The private key is in your login Keychain (account "$ACCOUNT") and in the
secret SPARKLE_PRIVATE_KEY; the public key above is in the variable
SPARKLE_PUBLIC_ED_KEY of $REPO.

Back up the private key somewhere safe and offline (for example in your password
manager). Without it no installed copy can be updated again: there is no
Developer ID to rotate keys with. To read it for the backup:
  security find-generic-password -a $ACCOUNT -s $KEYCHAIN_SERVICE -w
EOF
