//
//  AgentsDataStore.swift
//  Notchyard
//
//  Usage, limits and per-session numbers for the Advanced panel and the closed-notch ring.
//  Everything here is read only after the user switches the matching option on.
//

import Defaults
import Foundation
import SwiftUI

@MainActor
final class AgentsDataStore: ObservableObject {
    static let shared = AgentsDataStore()

    @Published private(set) var usage: AgentUsageReport?
    @Published private(set) var usageError: String?
    @Published private(set) var limits: [AgentLimitProvider: AgentLimitReport] = [:]
    /// Transcript summaries by session key.
    @Published private(set) var summaries: [String: AgentTranscriptSummary] = [:]
    @Published private(set) var discovered: [AgentDiscoveredSession] = []
    /// Problem with the Claude status line forwarder, for Settings.
    @Published private(set) var statusLineMessage: String?
    @Published private(set) var statusLineBusy = false

    private var advancedTimer: Timer?
    private var limitsTimer: Timer?
    /// The read in progress; cancelled when the Advanced panel closes.
    private var usageTask: Task<Void, Never>?
    private var usageGeneration = 0
    /// Work per helper call while usage is read; the panel updates after each.
    private static let usageSliceMilliseconds = 1500
    private var advancedTicks = 0
    private var lastCopilotFetch = Date.distantPast

    private init() {}

    // MARK: - Lifecycle (driven by AgentsManager)

    func start() {
        limitsTimer?.invalidate()
        limitsTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refreshLimits() }
        }
        Task { await refreshLimits() }
    }

    func stop() {
        limitsTimer?.invalidate()
        limitsTimer = nil
        advancedTimer?.invalidate()
        advancedTimer = nil
        usage = nil
        limits = [:]
        summaries = [:]
        discovered = []
    }

    /// Rewrites the status line forwarder with the current port and token.
    func reconnect(port: Int, token: String) async {
        guard Defaults[.agentLimitsClaude] else { return }
        let outcome = await XPCHelperClient.shared.setClaudeStatusLineForwarding(true, port: port, token: token)
        statusLineMessage = outcome.message
    }

    /// The Advanced panel refreshes session summaries every 10 s and usage every 2 min
    /// while it is on screen.
    func setAdvancedVisible(_ visible: Bool) {
        advancedTimer?.invalidate()
        advancedTimer = nil
        if !visible {
            usageTask?.cancel()
            usageTask = nil
        }
        guard visible, AgentsManager.shared.isEnabled else { return }
        advancedTicks = 0
        refreshAdvanced(includeUsage: true)
        advancedTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.advancedTicks += 1
                self.refreshAdvanced(includeUsage: self.advancedTicks % 12 == 0)
            }
        }
    }

    private func refreshAdvanced(includeUsage: Bool) {
        Task { await refreshSummaries() }
        if includeUsage { refreshUsage() }
        if Defaults[.agentShowOpenCode] { Task { await refreshDiscovered() } }
    }

    // MARK: - Session summaries

    func refreshSummaries() async {
        let manager = AgentsManager.shared
        let open = manager.sessions
        // Finished sessions do not change; read each once.
        let finished = manager.completed.prefix(20).filter { summaries[$0.id] == nil }
        for session in open + finished {
            guard let path = session.transcriptPath,
                  let summary = await XPCHelperClient.shared.agentTranscriptSummary(session.agent, path: path),
                  summaries[session.id] != summary
            else { continue }
            summaries[session.id] = summary
        }
        let known = Set((manager.sessions + manager.completed).map(\.id))
        summaries = summaries.filter { known.contains($0.key) }
    }

    // MARK: - Usage

    func setUsageEnabled(_ enabled: Bool) {
        Defaults[.agentUsageEnabled] = enabled
        usageTask?.cancel()
        usageTask = nil
        usage = nil
        usageError = nil
        if enabled {
            refreshUsage()
        } else {
            // What was read stays only while Usage is on.
            Task { await XPCHelperClient.shared.forgetAgentUsage() }
        }
    }

    /// Reads usage in slices, publishing each partial report, until the helper has read every
    /// log file or the task is cancelled (the panel closed). A read already running is kept.
    func refreshUsage() {
        guard Defaults[.agentUsageEnabled], usageTask == nil else { return }
        usageGeneration += 1
        let generation = usageGeneration
        usageTask = Task { [weak self] in
            defer { if self?.usageGeneration == generation { self?.usageTask = nil } }
            while !Task.isCancelled {
                guard let report = await XPCHelperClient.shared.agentUsage(
                    AgentUsageSource.allCases, budgetMilliseconds: Self.usageSliceMilliseconds
                ) else {
                    if self?.usage == nil { self?.usageError = "The agents' local logs could not be read." }
                    return
                }
                guard !Task.isCancelled, let self, Defaults[.agentUsageEnabled] else { return }
                self.usage = report
                self.usageError = nil
                if report.complete { return }
            }
        }
    }

    // MARK: - Other agents

    func refreshDiscovered() async {
        guard Defaults[.agentShowOpenCode] else {
            discovered = []
            return
        }
        let sessions = await XPCHelperClient.shared.discoverAgentSessions(.opencode)
        if sessions != discovered { discovered = sessions }
    }

    // MARK: - Limits

    var enabledLimitProviders: [AgentLimitProvider] {
        AgentLimitProvider.allCases.filter(\.isSwitchedOn)
    }

    /// Every provider with its numbers, or why there are none: switched-on ones first.
    var limitRows: [(provider: AgentLimitProvider, report: AgentLimitReport?)] {
        let on = enabledLimitProviders.map { (provider: $0, report: limits[$0]) }
        let off = AgentLimitProvider.allCases.filter { !$0.isSwitchedOn }.map { provider in
            (provider: provider, report: Optional(provider.enabledKey == nil
                ? AgentLimitReport.unavailable(provider, .noSource, provider.unsupportedReason ?? "")
                : AgentLimitReport.unavailable(provider, .switchedOff, String(localized: "Switch it on under Limits in Settings > Agents."))))
        }
        return on + off
    }

    func setLimitEnabled(_ provider: AgentLimitProvider, _ enabled: Bool) async {
        guard let key = provider.enabledKey else { return }
        if provider == .claude {
            statusLineBusy = true
            defer { statusLineBusy = false }
            let endpoint = AgentsManager.shared.endpoint()
            let outcome = await XPCHelperClient.shared.setClaudeStatusLineForwarding(enabled, port: endpoint.port, token: endpoint.token)
            statusLineMessage = outcome.message
            guard outcome == .done else { return }
        }
        Defaults[key] = enabled
        if !enabled { limits[provider] = nil }
        await refreshLimits(force: true)
    }

    func refreshLimits(force: Bool = false) async {
        guard AgentsManager.shared.isEnabled else { return }
        for provider in AgentLimitProvider.allCases where !provider.isSwitchedOn {
            limits[provider] = nil
        }
        for provider in enabledLimitProviders {
            switch provider {
            case .claude:
                if limits[.claude] == nil {
                    limits[.claude] = .unavailable(.claude, .noRecords, "Waiting for Claude Code's status line. Claude Code reports limits on Pro and Max plans, after a session's first reply.")
                }
            case .copilot:
                guard force || limits[.copilot] == nil || Date().timeIntervalSince(lastCopilotFetch) >= 300 else { continue }
                lastCopilotFetch = Date()
                limits[provider] = await Self.helperLimits(provider)
            default:
                limits[provider] = await Self.helperLimits(provider)
            }
        }
    }

    private static func helperLimits(_ provider: AgentLimitProvider) async -> AgentLimitReport {
        await XPCHelperClient.shared.agentLimits(provider)
            ?? .unavailable(provider, .failed, String(localized: "Notchyard's helper did not answer."))
    }

    func handleStatusLine(_ payload: AgentStatusLinePayload) {
        guard Defaults[.agentLimitsClaude], let windows = payload.windows else { return }
        let report = windows.isEmpty
            ? AgentLimitReport.unavailable(.claude, .noRecords, "Claude Code reported no current limit windows.")
            : AgentLimitReport(provider: AgentLimitProvider.claude.rawValue, windows: windows, observedAt: Date(), source: .statusLine, unavailableReason: nil)
        // The status line runs often; publish only real changes.
        if limits[.claude]?.windows != report.windows || limits[.claude]?.unavailableReason != report.unavailableReason
            || Date().timeIntervalSince(limits[.claude]?.observedAt ?? .distantPast) > 60 {
            limits[.claude] = report
        }
    }

    /// The most-used window across the switched-on providers, for the closed-notch ring.
    var ringWindow: AgentLimitWindow? {
        guard Defaults[.agentLimitRing] else { return nil }
        return limits.values.flatMap(\.windows).max { $0.usedPercent < $1.usedPercent }
    }
}

extension AgentLimitProvider {
    var enabledKey: Defaults.Key<Bool>? {
        switch self {
        case .claude: .agentLimitsClaude
        case .codex: .agentLimitsCodex
        case .copilot: .agentLimitsCopilot
        case .cursor, .antigravity, .grok, .opencode: nil
        }
    }

    var isSwitchedOn: Bool { enabledKey.map { Defaults[$0] } ?? false }

    /// What switching this provider on reads, shown before the user does.
    var explanation: String {
        switch self {
        case .claude:
            "Routes Claude Code's status line through Notchyard's forwarder, which sends the rate-limit fields Claude Code documents for the status line to Notchyard and then runs your own status line unchanged. This changes ~/.claude/settings.json; switching it off puts your setting back."
        case .codex:
            "Reads the limit records Codex writes into its session files in ~/.codex/sessions."
        case .copilot:
            "Reads the GitHub sign-in that Copilot's editor plugins keep in ~/.config/github-copilot and sends it only to GitHub (api.github.com), to a Copilot account endpoint that GitHub uses but does not document. Notchyard does not store the sign-in or send it anywhere else."
        case .cursor, .antigravity, .grok, .opencode:
            unsupportedReason ?? ""
        }
    }
}
