//
//  AgentUsageTotals.swift
//  Notchyard
//
//  Totals for the Usage panel from the helper's per-day records, and the cost estimate.
//

import Foundation

/// Day, week, month and year totals for the app, from the per-day records.
struct AgentUsageTotals: Equatable, Sendable {
    enum Period: String, CaseIterable, Sendable { case day, week, month, year }

    struct Row: Equatable, Sendable, Identifiable {
        var id: String { "\(agent)|\(model)" }
        let agent: String
        let model: String
        var tokens: Int
        var cost: Double?
    }

    let period: Period
    let tokens: Int
    /// Estimated cost of the rows with known prices; nil when none has one.
    let cost: Double?
    /// Whether some tokens are from models without a known price.
    let hasUnpricedTokens: Bool
    let rows: [Row]
    /// Tokens per day of the period, oldest first, for the chart.
    let daily: [(day: String, tokens: Int)]

    static func == (lhs: AgentUsageTotals, rhs: AgentUsageTotals) -> Bool {
        lhs.period == rhs.period && lhs.tokens == rhs.tokens && lhs.cost == rhs.cost
            && lhs.hasUnpricedTokens == rhs.hasUnpricedTokens && lhs.rows == rhs.rows
            && lhs.daily.map(\.day) == rhs.daily.map(\.day) && lhs.daily.map(\.tokens) == rhs.daily.map(\.tokens)
    }

    /// The first day of `period` containing `now`.
    static func start(of period: Period, now: Date, calendar: Calendar) -> Date {
        let component: Calendar.Component
        switch period {
        case .day: component = .day
        case .week: component = .weekOfYear
        case .month: component = .month
        case .year: component = .year
        }
        return calendar.dateInterval(of: component, for: now)?.start ?? calendar.startOfDay(for: now)
    }

    init(records: [AgentUsageRecord], period: Period, now: Date, calendar: Calendar, price: (AgentUsageRecord) -> Double?) {
        self.period = period
        let first = AgentUsageAggregator.dayKey(Self.start(of: period, now: now, calendar: calendar), calendar: calendar)
        let last = AgentUsageAggregator.dayKey(now, calendar: calendar)
        let inPeriod = records.filter { $0.day >= first && $0.day <= last }
        var rows: [String: Row] = [:]
        var daily: [String: Int] = [:]
        var unpriced = false
        for record in inPeriod {
            let key = "\(record.agent)|\(record.model)"
            var row = rows[key] ?? Row(agent: record.agent, model: record.model, tokens: 0, cost: nil)
            row.tokens += record.total
            if let value = price(record) {
                row.cost = (row.cost ?? 0) + value
            } else if record.total > 0 {
                unpriced = true
            }
            rows[key] = row
            daily[record.day, default: 0] += record.total
        }
        self.rows = rows.values.sorted { $0.tokens > $1.tokens }
        tokens = self.rows.reduce(0) { $0 + $1.tokens }
        let costs = self.rows.compactMap(\.cost)
        cost = costs.isEmpty ? nil : costs.reduce(0, +)
        hasUnpricedTokens = unpriced
        self.daily = daily.keys.sorted().map { ($0, daily[$0] ?? 0) }
    }
}

/// Public API list prices in US dollars per million tokens, for an estimate only. Models
/// that are not listed get no cost rather than a guessed one.
enum AgentPricing {
    struct Rates: Equatable {
        let input: Double
        let output: Double
        let cacheRead: Double
        let cacheWrite: Double
    }

    static func rates(for model: String) -> Rates? {
        let name = model.lowercased()
        if name.contains("opus") {
            let legacy = ["opus-4-0", "opus-4-1", "opus-4-2025", "opus-4@", "3-opus", "opus-3"].contains { name.contains($0) }
                || name.hasSuffix("opus-4")
            return legacy ? Rates(input: 15, output: 75, cacheRead: 1.5, cacheWrite: 18.75)
                : Rates(input: 5, output: 25, cacheRead: 0.5, cacheWrite: 6.25)
        }
        if name.contains("sonnet") { return Rates(input: 3, output: 15, cacheRead: 0.3, cacheWrite: 3.75) }
        if name.contains("haiku") {
            if name.contains("3-5-haiku") || name.contains("haiku-3-5") { return Rates(input: 0.8, output: 4, cacheRead: 0.08, cacheWrite: 1) }
            if name.contains("3-haiku") || name.contains("haiku-3") { return Rates(input: 0.25, output: 1.25, cacheRead: 0.03, cacheWrite: 0.3) }
            return Rates(input: 1, output: 5, cacheRead: 0.1, cacheWrite: 1.25)
        }
        if name.hasPrefix("gpt-5") {
            if name.contains("nano") { return Rates(input: 0.05, output: 0.4, cacheRead: 0.005, cacheWrite: 0) }
            if name.contains("mini") { return Rates(input: 0.25, output: 2, cacheRead: 0.025, cacheWrite: 0) }
            if name == "gpt-5" || name.hasPrefix("gpt-5-codex") || name.hasPrefix("gpt-5-20") {
                return Rates(input: 1.25, output: 10, cacheRead: 0.125, cacheWrite: 0)
            }
        }
        return nil
    }

    static func cost(of record: AgentUsageRecord) -> Double? {
        guard let rates = rates(for: record.model) else { return nil }
        let million = 1_000_000.0
        return (Double(record.input) * rates.input + Double(record.output) * rates.output
            + Double(record.cacheRead) * rates.cacheRead + Double(record.cacheWrite) * rates.cacheWrite) / million
    }
}
