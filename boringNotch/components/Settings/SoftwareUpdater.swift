//
//  SoftwareUpdater.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Notchyard's Sparkle updater. It only runs when the build carries this
//  fork's EdDSA public key (SUPublicEDKey) and an update feed (SUFeedURL);
//  builds without them, including every build from source, never create an
//  updater and never contact the network for updates.
//
//  Scheduled checks put a found update in `AppUpdater.availableUpdate` for the
//  app's own update card instead of opening Sparkle's window; the card answers
//  with `installUpdate()`, `remindLater()` or `skipUpdate()`. Checks the user
//  starts with `checkForUpdates()` use Sparkle's standard windows. Sparkle asks
//  the user before it turns on automatic checks.
//

import Combine
import Foundation
import Sparkle
import os

/// The feed and key an update-enabled build carries in its Info.plist.
/// `nil` means updates are off.
struct AppUpdateConfiguration: Equatable {
    let feedURL: URL
    let publicEDKey: String

    init?(infoDictionary: [String: Any]) {
        guard let key = (infoDictionary["SUPublicEDKey"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              // An Ed25519 public key is 32 bytes; anything else (empty, an
              // unexpanded build setting) leaves updates off.
              Data(base64Encoded: key)?.count == 32,
              let feedString = (infoDictionary["SUFeedURL"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              let feedURL = URL(string: feedString),
              Self.isAllowedFeed(feedURL)
        else { return nil }
        self.feedURL = feedURL
        self.publicEDKey = key
    }

    /// HTTPS, or plain HTTP to this Mac only (used to test updates locally).
    private static func isAllowedFeed(_ url: URL) -> Bool {
        guard let host = url.host, !host.isEmpty else { return false }
        switch url.scheme?.lowercased() {
        case "https":
            return true
        case "http":
            return ["127.0.0.1", "localhost", "::1"].contains(host.lowercased())
        default:
            return false
        }
    }
}

/// The updater interface the rest of the app uses.
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater(bundle: .main)

    /// An update found by a scheduled check, waiting for the user's answer.
    struct AvailableUpdate: Equatable {
        /// The version people see, e.g. "1.2.0".
        let displayVersion: String
        /// The bundle version Sparkle compares (CFBundleVersion).
        let bundleVersion: String
        /// The release page, when the feed names one.
        let releaseNotesURL: URL?
        /// True when Sparkle already downloaded it and only needs to install.
        let isDownloaded: Bool
    }

    /// True when this build carries an update feed and public key. When false
    /// the updater never starts: hide every update control.
    let isConfigured: Bool
    /// True while a manual check can start (updater running, no check busy).
    @Published private(set) var canCheckForUpdates = false
    /// The update the update card should offer, if any.
    @Published private(set) var availableUpdate: AvailableUpdate?

    private let bundle: Bundle
    private var updater: SPUUpdater?
    private var userDriver: NotchyardUpdateUserDriver?
    private var canCheckObservation: AnyCancellable?
    private static let logger = Logger(subsystem: "dev.lovinmaxwell.notchyard", category: "Updates")

    init(bundle: Bundle) {
        self.bundle = bundle
        isConfigured = AppUpdateConfiguration(infoDictionary: bundle.infoDictionary ?? [:]) != nil
    }

    /// Starts Sparkle once. Does nothing when the build has no feed or key.
    func start() {
        guard isConfigured, updater == nil else { return }
        let driver = NotchyardUpdateUserDriver(hostBundle: bundle, owner: self)
        let updater = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: driver, delegate: nil)
        do {
            try updater.start()
        } catch {
            Self.logger.error("Updater did not start: \(error.localizedDescription, privacy: .public)")
            return
        }
        self.userDriver = driver
        self.updater = updater
        canCheckObservation = updater.publisher(for: \.canCheckForUpdates, options: [.initial, .new])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.canCheckForUpdates = value }
    }

    /// "Check for Updates…": a check the user started. Sparkle shows its
    /// progress, the result and any update in its own window. While an update
    /// waits on the card, this opens it in that window instead.
    func checkForUpdates() {
        updater?.checkForUpdates()
    }

    /// Download (if needed), install and relaunch the update on the card.
    func installUpdate() {
        userDriver?.answerPendingUpdate(.install)
    }

    /// Hide the card; Sparkle offers the update again at the next scheduled check.
    func remindLater() {
        userDriver?.answerPendingUpdate(.dismiss)
    }

    /// Never offer this version again; a later version is still offered.
    func skipUpdate() {
        userDriver?.answerPendingUpdate(.skip)
    }

    fileprivate func setAvailableUpdate(_ update: AvailableUpdate?) {
        availableUpdate = update
    }
}

/// Sparkle's standard windows for everything except updates found by
/// scheduled checks, which go to `AppUpdater.availableUpdate`.
@MainActor
private final class NotchyardUpdateUserDriver: NSObject, SPUUserDriver {
    private struct PendingUpdate {
        let item: SUAppcastItem
        let state: SPUUserUpdateState
        let reply: (SPUUserUpdateChoice) -> Void
    }

    private let standard: SPUStandardUserDriver
    private weak var owner: AppUpdater?
    private var pending: PendingUpdate?

    init(hostBundle: Bundle, owner: AppUpdater) {
        standard = SPUStandardUserDriver(hostBundle: hostBundle, delegate: nil)
        self.owner = owner
        super.init()
    }

    func answerPendingUpdate(_ choice: SPUUserUpdateChoice) {
        guard let pending else { return }
        // An information-only item has nothing to install; Sparkle's window
        // handles it (it opens the release page).
        if choice == .install, pending.item.isInformationOnlyUpdate {
            showPendingUpdateInStandardWindow()
            return
        }
        clearPending()
        pending.reply(choice)
    }

    private func clearPending() {
        pending = nil
        owner?.setAvailableUpdate(nil)
    }

    private func showPendingUpdateInStandardWindow() {
        guard let pending else { return }
        clearPending()
        standard.showUpdateFound(with: pending.item, state: pending.state, reply: pending.reply)
        standard.showUpdateInFocus()
    }

    // MARK: SPUUserDriver

    func showUpdateFound(
        with appcastItem: SUAppcastItem,
        state: SPUUserUpdateState,
        reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        guard !state.userInitiated, let owner else {
            standard.showUpdateFound(with: appcastItem, state: state, reply: reply)
            return
        }
        pending = PendingUpdate(item: appcastItem, state: state, reply: reply)
        owner.setAvailableUpdate(
            AppUpdater.AvailableUpdate(
                displayVersion: appcastItem.displayVersionString,
                bundleVersion: appcastItem.versionString,
                releaseNotesURL: appcastItem.fullReleaseNotesURL ?? appcastItem.releaseNotesURL ?? appcastItem.infoURL,
                isDownloaded: state.stage != .notDownloaded
            )
        )
    }

    func showUpdateInFocus() {
        if pending != nil {
            showPendingUpdateInStandardWindow()
        } else {
            standard.showUpdateInFocus()
        }
    }

    func dismissUpdateInstallation() {
        if pending != nil { clearPending() }
        standard.dismissUpdateInstallation()
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        standard.show(request, reply: reply)
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        standard.showUserInitiatedUpdateCheck(cancellation: cancellation)
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        standard.showUpdateReleaseNotes(with: downloadData)
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {
        standard.showUpdateReleaseNotesFailedToDownloadWithError(error)
    }

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        standard.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement)
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        standard.showUpdaterError(error, acknowledgement: acknowledgement)
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        standard.showDownloadInitiated(cancellation: cancellation)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        standard.showDownloadDidReceiveExpectedContentLength(expectedContentLength)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        standard.showDownloadDidReceiveData(ofLength: length)
    }

    func showDownloadDidStartExtractingUpdate() {
        standard.showDownloadDidStartExtractingUpdate()
    }

    func showExtractionReceivedProgress(_ progress: Double) {
        standard.showExtractionReceivedProgress(progress)
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        standard.showReady(toInstallAndRelaunch: reply)
    }

    func showInstallingUpdate(
        withApplicationTerminated applicationTerminated: Bool,
        retryTerminatingApplication: @escaping () -> Void
    ) {
        standard.showInstallingUpdate(
            withApplicationTerminated: applicationTerminated,
            retryTerminatingApplication: retryTerminatingApplication
        )
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        standard.showUpdateInstalledAndRelaunched(relaunched, acknowledgement: acknowledgement)
    }
}
