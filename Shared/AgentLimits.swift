//
//  AgentLimits.swift
//  Notchyard
//
//  Usage limits of AI providers: how much of each window is used and when it resets. Each
//  provider has its own source (local records, Claude Code's status line, or a provider
//  endpoint), read only after the user switches that provider on. A provider without a
//  readable source reports "not available"; numbers are never estimated.
//

import Foundation

struct AgentLimitWindow: Codable, Sendable, Equatable, Identifiable {
    var id: String { label }
    /// "5 hours", "Week", "Premium requests", …
    var label: String
    /// 0…100 (can pass 100 when a limit is exceeded).
    var usedPercent: Double
    var resetsAt: Date?
    /// Length of the window, when the source states it; used for the pace.
    var windowSeconds: Double?
}

struct AgentLimitReport: Codable, Sendable, Equatable {
    enum Source: String, Codable, Sendable {
        /// Records the agent writes on this Mac.
        case localRecords
        /// Fields Claude Code documents for its status line.
        case statusLine
        /// An endpoint the provider uses itself but does not document.
        case undocumentedEndpoint
        case none
    }

    /// Why a provider shows no numbers.
    enum Unavailable: String, Codable, Sendable {
        /// Switched off in Settings.
        case switchedOff
        /// No sign-in was found where Notchyard looks.
        case noSignIn
        /// The provider did not accept the sign-in.
        case refused
        /// The source is there but holds no limits yet.
        case noRecords
        /// The provider has no source Notchyard can read.
        case noSource
        /// The read failed: no answer from the helper or the provider, or an answer Notchyard
        /// does not understand.
        case failed

        var title: String {
            switch self {
            case .switchedOff: String(localized: "Switched off")
            case .noSignIn: String(localized: "No sign-in found")
            case .refused: String(localized: "Sign-in not accepted")
            case .noRecords: String(localized: "No limits recorded yet")
            case .noSource: String(localized: "No readable source")
            case .failed: String(localized: "Could not read")
            }
        }
    }

    var provider: String
    var windows: [AgentLimitWindow]
    var observedAt: Date?
    var source: Source
    /// Why there are no numbers; nil when `windows` is not empty.
    var unavailableReason: String?
    var unavailableKind: Unavailable?

    static func unavailable(_ provider: AgentLimitProvider, _ kind: Unavailable, _ reason: String) -> AgentLimitReport {
        AgentLimitReport(
            provider: provider.rawValue, windows: [], observedAt: nil, source: .none,
            unavailableReason: reason, unavailableKind: kind
        )
    }
}

/// GitHub Copilot's account endpoint, read with the sign-in GitHub's editor plugins keep in
/// `~/.config/github-copilot`. The token is sent only to api.github.com and never kept.
/// (The helper does the request; what it means is worked out here.)
enum AgentCopilotLimits {
    static let endpoint = URL(string: "https://api.github.com/copilot_internal/user")!

    static let noSignIn = AgentLimitReport.unavailable(
        .copilot, .noSignIn,
        "No Copilot sign-in in ~/.config/github-copilot, where Copilot's JetBrains and Vim/Neovim plugins keep it. VS Code keeps its sign-in in the Keychain, which Notchyard does not read."
    )

    static func token(home: String) -> String? {
        let folder = (home as NSString).appendingPathComponent(".config/github-copilot")
        for name in ["apps.json", "hosts.json"] {
            guard let data = FileManager.default.contents(atPath: (folder as NSString).appendingPathComponent(name)),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            for (key, value) in object where key.hasPrefix("github.com") {
                if let token = (value as? [String: Any])?["oauth_token"] as? String, !token.isEmpty { return token }
            }
        }
        return nil
    }

    /// What GitHub's answer means. `status` is nil when no answer came.
    static func report(status: Int?, body: Data?, now: Date = Date()) -> AgentLimitReport {
        guard let status else {
            return .unavailable(.copilot, .failed, "GitHub did not answer. Check the network connection.")
        }
        if status == 401 || status == 403 {
            return .unavailable(.copilot, .refused, "GitHub did not accept the stored Copilot sign-in (HTTP \(status)). Sign in to Copilot again in your editor.")
        }
        guard status == 200 else {
            return .unavailable(.copilot, .failed, "GitHub answered with HTTP \(status).")
        }
        guard let body, let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let windows = AgentLimitParser.copilotWindows(object) else {
            return .unavailable(.copilot, .failed, "GitHub's answer has no Copilot quotas Notchyard understands.")
        }
        guard !windows.isEmpty else {
            return .unavailable(.copilot, .noRecords, "Your Copilot plan reports no limited quotas.")
        }
        return AgentLimitReport(
            provider: AgentLimitProvider.copilot.rawValue, windows: windows, observedAt: now,
            source: .undocumentedEndpoint, unavailableReason: nil
        )
    }
}

enum AgentLimitProvider: String, CaseIterable, Sendable, Codable, Identifiable {
    case claude
    case codex
    case copilot
    case cursor
    case antigravity
    case grok
    case opencode

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .copilot: "GitHub Copilot"
        case .cursor: "Cursor"
        case .antigravity: "Antigravity"
        case .grok: "Grok"
        case .opencode: "OpenCode"
        }
    }

    /// Why this provider has no readable limit source, for the ones that have none.
    var unsupportedReason: String? {
        switch self {
        case .claude, .codex, .copilot:
            return nil
        case .cursor:
            return "Cursor publishes no personal usage source, and current versions store their sign-in encrypted."
        case .antigravity:
            return "Antigravity publishes no usage source outside the app."
        case .grok:
            return "xAI publishes no usage source for Grok's apps."
        case .opencode:
            return "OpenCode uses your own provider accounts; their limits belong to those providers."
        }
    }
}

enum AgentLimitPace: Equatable, Sendable {
    /// At the current rate the window lasts until it resets.
    case lasts
    /// At the current rate the window runs out at this time, before it resets.
    case runsOut(Date)
    /// Not enough information (no reset time or window length, or too early to tell).
    case unknown
}

enum AgentLimitParser {
    /// Codex `rate_limits` (local session files): `primary` and `secondary` windows with
    /// `used_percent`, `window_minutes` and `resets_at` (Unix seconds) or older
    /// `resets_in_seconds`. Windows whose reset has passed are dropped.
    static func codexWindows(_ limits: [String: Any], observedAt: Date, now: Date = Date()) -> [AgentLimitWindow]? {
        if let id = limits["limit_id"] as? String, id != "codex" { return nil }
        var windows: [AgentLimitWindow] = []
        for key in ["primary", "secondary"] {
            guard let value = limits[key] as? [String: Any],
                  let used = (value["used_percent"] as? NSNumber)?.doubleValue else { continue }
            let minutes = (value["window_minutes"] as? NSNumber)?.doubleValue
            var reset = (value["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            if reset == nil, let seconds = (value["resets_in_seconds"] as? NSNumber)?.doubleValue {
                reset = observedAt.addingTimeInterval(seconds)
            }
            if let reset, reset <= now { continue }
            windows.append(AgentLimitWindow(
                label: label(forMinutes: minutes) ?? (key == "primary" ? "Short window" : "Long window"),
                usedPercent: used, resetsAt: reset, windowSeconds: minutes.map { $0 * 60 }
            ))
        }
        return windows
    }

    static func label(forMinutes minutes: Double?) -> String? {
        guard let minutes, minutes > 0 else { return nil }
        if minutes == 10_080 { return "Week" }
        if minutes == 1_440 { return "Day" }
        if minutes.truncatingRemainder(dividingBy: 60) == 0 { return "\(Int(minutes / 60)) hours" }
        return "\(Int(minutes)) minutes"
    }

    /// Claude Code's status line input: `rate_limits.five_hour` / `seven_day` with
    /// `used_percentage` and `resets_at` (Unix seconds), and `spend_limit` behind a gateway.
    static func claudeStatusLineWindows(_ object: [String: Any], now: Date = Date()) -> [AgentLimitWindow]? {
        guard let limits = object["rate_limits"] as? [String: Any] else { return nil }
        let specs: [(key: String, label: String, seconds: Double?)] = [
            ("five_hour", "5 hours", 5 * 3600), ("seven_day", "Week", 7 * 86_400), ("spend_limit", "Spend limit", nil),
        ]
        var windows: [AgentLimitWindow] = []
        for spec in specs {
            guard let value = limits[spec.key] as? [String: Any],
                  let used = (value["used_percentage"] as? NSNumber)?.doubleValue else { continue }
            let reset = (value["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            if let reset, reset <= now { continue }
            windows.append(AgentLimitWindow(label: spec.label, usedPercent: used, resetsAt: reset, windowSeconds: spec.seconds))
        }
        return windows
    }

    /// GitHub's Copilot account endpoint: `quota_snapshots` entries with `percent_remaining`
    /// (unlimited ones skipped) and `quota_reset_date`.
    static func copilotWindows(_ object: [String: Any]) -> [AgentLimitWindow]? {
        guard let snapshots = object["quota_snapshots"] as? [String: Any] else { return nil }
        let reset = (object["quota_reset_date_utc"] as? String).flatMap(AgentUsageParser.date)
            ?? (object["quota_reset_date"] as? String).flatMap(dateOnly)
        let labels = ["premium_interactions": "Premium requests", "chat": "Chat", "completions": "Completions"]
        var windows: [AgentLimitWindow] = []
        for key in ["premium_interactions", "chat", "completions"] {
            guard let value = snapshots[key] as? [String: Any],
                  (value["unlimited"] as? Bool) != true,
                  let remaining = (value["percent_remaining"] as? NSNumber)?.doubleValue else { continue }
            windows.append(AgentLimitWindow(
                label: labels[key] ?? key, usedPercent: max(0, 100 - remaining), resetsAt: reset, windowSeconds: nil
            ))
        }
        return windows
    }

    private static func dateOnly(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text)
    }

    /// Whether the window lasts at the rate used so far in it. Needs the reset time and the
    /// window length; the first 5 % of a window is too early to tell.
    static func pace(of window: AgentLimitWindow, now: Date) -> AgentLimitPace {
        guard let reset = window.resetsAt, let length = window.windowSeconds, length > 0 else { return .unknown }
        let remaining = reset.timeIntervalSince(now)
        guard remaining > 0 else { return .unknown }
        let elapsed = length - remaining
        guard elapsed >= length * 0.05 else { return .unknown }
        if window.usedPercent >= 100 { return .runsOut(now) }
        guard window.usedPercent > 0 else { return .lasts }
        let ratePerSecond = window.usedPercent / elapsed
        let secondsLeft = (100 - window.usedPercent) / ratePerSecond
        return secondsLeft < remaining ? .runsOut(now.addingTimeInterval(secondsLeft)) : .lasts
    }
}
