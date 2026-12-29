# Releasing Notchyard

Published Notchyard builds update themselves with [Sparkle 2](https://sparkle-project.org). Builds from source never check for updates.

## How updates work

- The app's feed is `https://github.com/lovinmaxwell/boring.notch/releases/latest/download/appcast.xml`: the `appcast.xml` attached to the newest **published** GitHub release. Drafts and pre-releases are never "latest", so nothing reaches users until a person publishes a draft.
- Every update is signed with this fork's own EdDSA key. The app carries the public key (`SUPublicEDKey`) and refuses a DMG or a feed that is not signed with the matching private key (`SUVerifyUpdateBeforeExtraction`, `SURequireSignedFeed`), a feed made for another app (`SURequireFeedBundleIdentifier`), installer packages (`SUAllowsPackageUpdates` off) and any version that is not newer than the installed one.
- The updater only starts when the build carries a public key and an HTTPS feed. The project leaves `SPARKLE_PUBLIC_ED_KEY` empty, so builds from source (Xcode, `xcodebuild`, the CI build) never create an updater; only the release workflow puts the key in.
- On the second launch Sparkle asks the user whether to check for updates automatically (and offers automatic downloads). Nothing is checked before the user answers. "Check for Updates…" always works.
- The app is sandboxed; Sparkle installs through its installer XPC service (`SUEnableInstallerLauncherService`, with the `-spks` and `-spki` mach-lookup exceptions in `boringNotch.entitlements`).

## One-time setup

1. Run `script/release/create-update-key.sh` on your Mac (needs Xcode and the GitHub CLI signed in as a repository admin). It makes the key pair with Sparkle's `generate_keys`, keeps the private key in your login Keychain (account `notchyard`), sends it to the repository secret `SPARKLE_PRIVATE_KEY` through standard input, stores the public key in the repository variable `SPARKLE_PUBLIC_ED_KEY`, and prints only the public key. Running it again reuses the same key, and it refuses to replace a different public key that is already set.
2. Back up the private key somewhere safe and offline (`security find-generic-password -a notchyard -s https://sparkle-project.org -w` prints it). If it is lost, no installed copy can be updated again: without a Developer ID there is no way to rotate keys, and every user would have to download a new build by hand.
3. Make sure `.github/workflows/notchyard-release.yml` is on `main`. GitHub only offers "Run workflow" for workflows on the default branch.

## Making a release

1. Pick a version: three numbers, newer than the latest release (for example `1.0.0`, then `1.0.1`). It becomes both the version people see and the build number Sparkle compares.
2. Start the workflow: Actions › **Notchyard release (draft)** › Run workflow, choose the branch to release (normally `main`) and enter the version. Or: `gh workflow run notchyard-release.yml --repo lovinmaxwell/boring.notch --ref main -f version=1.0.0`.
3. The workflow runs the tests, builds and checks the app, makes `Notchyard-<version>.dmg`, signs it and the appcast on a separate runner that is the only place the private key is available, checks both signatures with the public key, and creates a **draft** release `v<version>` with the DMG and `appcast.xml`.
4. Read the draft. Download the DMG and try it if you like; installed copies cannot see a draft.
5. Publish the draft with "Set as the latest release" ticked. From then on, installed copies find the update at their next check.

Do not publish a release without `appcast.xml`, do not mark a Notchyard release as a pre-release, and do not edit `appcast.xml` by hand: its signature covers every byte. To withdraw a release before anyone installs it, delete the draft. After publishing, a newer release is the only fix.

Nothing in this workflow runs on a push, tag or schedule. Upstream's `release.yml`, `nightly.yml` and the other publishing workflows only run in TheBoredTeam/boring.notch.

## Without an Apple Developer ID

Notchyard is signed ad hoc ("Sign to Run Locally") and not notarized, because the repository has no paid Apple Developer account. That has consequences:

- **First launch.** macOS blocks the app the first time it is opened from a download ("Apple could not verify Notchyard is free of malware"). Since macOS 15, Control-click › Open no longer bypasses this: the user clicks Done, then System Settings › Privacy & Security › **Open Anyway** ([Apple](https://support.apple.com/en-us/102445), [Apple developer news](https://developer.apple.com/news/?id=saqachfa)). The release notes say so. Users must move the app to Applications first: an app run from the DMG or from Downloads is translocated and Sparkle cannot replace it.
- **Permissions after updates.** macOS remembers permissions (Accessibility, Screen Recording, Automation and others) by the app's designated requirement. For ad-hoc signed code that requirement is the hash of the exact build (`codesign -d -r-` shows `designated => cdhash H"…"`), so each update looks like a new app and those permissions may have to be granted again ([Apple DTS](https://developer.apple.com/forums/thread/795739), [TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)).
- **Library validation is off in published builds.** With the Hardened Runtime, library validation only lets a process load code from Apple or from its own Team ID. Ad-hoc code has no Team ID, so a published build with library validation on is killed at launch: dyld refuses the app's own `MediaRemoteAdapter.framework` and `Sparkle.framework` ("mapping process and mapped file (non-platform) have different Team IDs"). `script/release/build-app.sh` therefore sets `NOTCHYARD_ADHOC_RELEASE=YES`, which only the main app target turns into `com.apple.security.cs.disable-library-validation`. The Hardened Runtime and the App Sandbox stay on, the XPC helper and every other embedded executable keep library validation, and the script fails if any signed component has an entitlement or runtime exception outside its expected list. Extensions are still only loaded when notarized by a Developer ID publisher the user approved.

### Turning it back on with a Developer ID

With a Developer ID Application certificate:

1. In `build-app.sh`, sign with it (`CODE_SIGN_IDENTITY="Developer ID Application"`, `DEVELOPMENT_TEAM=<team>`; in CI import the certificate into a temporary keychain) and drop `NOTCHYARD_ADHOC_RELEASE=YES` and the matching entry in the script's expected-entitlement list. Library validation is then on again, because the app and its frameworks share the Team ID.
2. Notarize and staple the DMG (`xcrun notarytool submit --wait`, `xcrun stapler staple`). The first-launch warning goes away.
3. Permissions then survive updates, because the designated requirement names the Team ID instead of a build hash. The first update from an ad-hoc build to a Developer ID build is accepted through its EdDSA signature; users grant permissions once more.
