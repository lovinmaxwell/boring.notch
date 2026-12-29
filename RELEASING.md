# Releasing Notchyard

Published Notchyard builds are signed with Developer ID, notarized by Apple and update themselves with [Sparkle 2](https://sparkle-project.org). Builds from source never check for updates.

## How updates work

- The app's feed is `https://github.com/lovinmaxwell/boring.notch/releases/latest/download/appcast.xml`: the `appcast.xml` attached to the newest **published** GitHub release. Drafts and pre-releases are never "latest", so nothing reaches users until a person publishes a draft.
- Every update is signed with this fork's own EdDSA key. The app carries the public key (`SUPublicEDKey`) and refuses a DMG or a feed not signed with the matching private key (`SUVerifyUpdateBeforeExtraction`, `SURequireSignedFeed`), a feed made for another app (`SURequireFeedBundleIdentifier`), installer packages (`SUAllowsPackageUpdates` off) and any version that is not newer than the installed one.
- The updater only starts when the build carries a public key and an HTTPS feed. The project leaves `SPARKLE_PUBLIC_ED_KEY` empty, so builds from source never create an updater; only the release workflow puts the key in.
- On the second launch Sparkle asks the user whether to check for updates automatically (and offers automatic downloads). Nothing is checked before the user answers.
- The app is sandboxed; Sparkle installs through its installer XPC service (`SUEnableInstallerLauncherService`, with the `-spks` and `-spki` mach-lookup exceptions in `boringNotch.entitlements`).

## How a release is signed

- `script/release/build-app.sh` builds the Release archive. It needs no certificate and runs where the tests run.
- `script/release/sign-app.sh` signs every piece inside out with the Developer ID Application identity: Sparkle's XPC services, `Autoupdate`, `Updater.app` and framework, the other frameworks, the adapter's test client, the XPC helper with its entitlements, then the app with its entitlements. Every piece gets the Hardened Runtime and a secure timestamp, so library validation is on everywhere. It warns when the certificate has under 30 days left and stops when it has expired.
- `script/release/check-app.sh` stops the release unless every component is signed by the same team with a timestamp, carries exactly the entitlements in `boringNotch.entitlements` or `BoringNotchXPCHelper.entitlements` (everything else none), runs with the Hardened Runtime, the app has the App Sandbox, and the signed XPC helper answers the app but refuses a caller with another identifier and an ad-hoc caller claiming the app's identifier. Between the app and the helper each side requires the other's identifier and, in a Developer ID build, the same Apple-issued team (`anchor apple generic and certificate leaf[subject.OU] = <team>`).
- `script/release/notarize.sh` notarizes with an App Store Connect API key and staples: first the app, then the DMG, which is itself signed with Developer ID. The workflow then requires `spctl` to report `source=Notarized Developer ID` for both and `stapler validate` to pass.
- `script/release/sign-update.sh` signs the DMG and the appcast with the EdDSA key, and `verify-update.swift` checks both signatures with the public key before anything is uploaded.

## One-time setup

1. **Certificate.** Use a Developer ID Application certificate issued by the **G2** Sub-CA. The current one, "Developer ID Application: Lovin Johnson Maxwell (K264U9WDCR)", comes from the original Sub-CA and stops working on 1 February 2027 (see below), so make the new one first: Xcode › Settings › Accounts › your team › Manage Certificates › + › Developer ID Application (or developer.apple.com › Certificates › + › Developer ID Application, choosing **G2 Sub-CA**). Then in Keychain Access › login › My Certificates, right-click the new "Developer ID Application" identity › Export… › save a `.p12` with a strong password.
2. **Notary key.** App Store Connect › Users and Access › Integrations › App Store Connect API › Team Keys › + › name "Notchyard notarization", access **Developer** › Generate. Download `AuthKey_<KEYID>.p8` (only possible once) and note the Key ID and the Issuer ID shown above the list.
3. **Secrets.** Run, with the GitHub CLI signed in as a repository admin:

   ```bash
   script/release/setup-release-secrets.sh \
     --developer-id-p12 ~/Desktop/DeveloperID.p12 \
     --notary-key ~/Downloads/AuthKey_<KEYID>.p8 \
     --notary-key-id <KEYID> \
     --notary-issuer <ISSUER-ID>
   ```

   Type the `.p12` password when asked, and allow `security` to read the "notchyard" Keychain item when macOS asks. The script sets the secrets `DEVELOPER_ID_P12_BASE64`, `DEVELOPER_ID_P12_PASSWORD`, `NOTARY_API_KEY`, `NOTARY_API_KEY_ID`, `NOTARY_API_ISSUER_ID` and `SPARKLE_PRIVATE_KEY`, sets the variable `SPARKLE_PUBLIC_ED_KEY`, and prints only the update public key. The update key pair is made with Sparkle's `generate_keys` and kept in your login Keychain (account `notchyard`); running the script again reuses it and refuses to replace a different public key that is already set. Each part can be run alone by leaving out its options.
4. **Backups.** Back up the update private key offline (`security find-generic-password -a notchyard -s https://sparkle-project.org -w` prints it). If it is lost, installed copies cannot verify new updates. A new key can then only reach them through Sparkle's key rotation: a release whose DMG is Developer ID signed, notarized and stapled, which installed copies accept only after they have failed to verify the feed for 20 days (`SUSignedFeedFailureExpirationInterval`). Keep the `.p8`; delete the `.p12` export.
5. Make sure `.github/workflows/notchyard-release.yml` is on `main`: GitHub only offers "Run workflow" for workflows on the default branch.

## Making a release

1. Pick a version: three numbers, newer than the latest release (for example `1.0.0`, then `1.0.1`). It becomes both the version people see and the build number Sparkle compares.
2. Start the workflow: Actions › **Notchyard release (draft)** › Run workflow, choose the branch (normally `main`) and enter the version. Or: `gh workflow run notchyard-release.yml --repo lovinmaxwell/boring.notch --ref main -f version=1.0.0`.
3. The workflow runs the tests and builds the app on one runner without secrets, then signs, checks, notarizes and signs the update on a fresh runner, and creates a **draft** release `v<version>` with `Notchyard-<version>.dmg` and `appcast.xml`. It stops with a message naming the missing secret if a credential is missing.
4. Read the draft and try the DMG if you like; installed copies cannot see a draft.
5. Publish the draft with "Set as the latest release" ticked. Installed copies find the update at their next check.

Do not publish a release without `appcast.xml`, do not mark a Notchyard release as a pre-release, and do not edit `appcast.xml` by hand: its signature covers every byte. To withdraw a release before anyone installs it, delete the draft; after publishing, a newer release is the only fix. Nothing in this workflow runs on a push, tag or schedule; upstream's `release.yml`, `nightly.yml` and other publishing workflows only run in TheBoredTeam/boring.notch.

## Certificate expiry

The current Developer ID certificate was issued by the original Developer ID Sub-CA, which Apple retires on 1 February 2027; certificates from it stop working that day ([Apple](https://developer.apple.com/news/?id=w4atic4c)). G2 certificates last a year and are renewed the same way.

- **Releases already published keep working.** Their signatures carry a secure timestamp and are notarized, so they keep launching and installing after the certificate expires ([Apple](https://developer.apple.com/help/account/certificates/certificates-overview)). Never *revoke* a certificate unless it leaked: revoking can stop software signed with it.
- **New releases need a valid certificate.** `sign-app.sh` warns when fewer than 30 days are left and stops once it has expired.
- **Updates and permissions survive a new certificate.** The app's designated requirement names the identifier and the team, not the certificate, so a build signed with a new certificate from the same team keeps its permissions and Keychain access, and the helper still accepts the app.
- **To replace it:** make a new Developer ID Application certificate (G2 Sub-CA) as in step 1, export it as `.p12`, and run `script/release/setup-release-secrets.sh --developer-id-p12 <file>`.

## Moving from a local build to the Developer ID build

Local builds (Xcode, `CODE_SIGNING_ALLOWED=NO`, or ad hoc) share the bundle identifier `dev.lovinmaxwell.notchyard` with the published app, so they share its settings and sandbox container. Run only one of them at a time.

- **First launch.** macOS records who owns the app's sandbox container. A container made by a local build is owned by unsigned code (`validationCategory: none` in `~/Library/Containers/dev.lovinmaxwell.notchyard/.com.apple.containermanagerd.metadata.plist`), so the first time the Developer ID build opens, macOS asks: "“Notchyard” differs from previously opened versions. Are you sure you want to open it? Opening “Notchyard” will allow it to access data from previously used versions of “Notchyard”." Choose **Open Anyway** to keep all settings and data; Don't Open leaves the app closed. After that the container belongs to the Developer ID team and updates open without asking (tested with a throwaway copy: a Developer ID 2.0.0 that updated itself to 2.0.1 reopened with no dialog).
- **Permissions** (Accessibility, Screen Recording, Automation, Calendar and others) are remembered per designated requirement. A local build's requirement is the hash of that exact build, so the Developer ID build counts as a new app: macOS asks once more. For Accessibility, remove the old Notchyard entry in System Settings › Privacy & Security › Accessibility, then allow the new one. After that, permissions survive every Developer ID update, because the requirement is "this identifier from this team".
- **Keychain.** Sign-in tokens and keys (Spotify, Last.fm, Google Calendar, the browser bridge pairing, agents) are login Keychain items whose access list names the app that created them. The first time the Developer ID build reads one, macOS asks whether Notchyard may use it: choose Always Allow (or sign in again). Later Developer ID updates are not asked again.
- **Going back** to a local build reverses all three: it is again a different app to macOS.

## Local test builds

For trying the signing and update path without the certificate, `sign-app.sh --local-adhoc-test <app>` and `check-app.sh --local-adhoc-test <app> <version>` sign and check ad hoc. Ad-hoc code has no Team ID, so library validation would refuse the app's own frameworks; this mode alone gives the main app the `com.apple.security.cs.disable-library-validation` exception. `check-app.sh` rejects that exception in every other mode, and the release workflow never uses this flag.
