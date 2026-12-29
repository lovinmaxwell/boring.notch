//
//  AgentsUsageViews.swift
//  Notchyard
//
//  The Usage and Limits sections of the Advanced panel.
//

import Defaults
import SwiftUI

struct AgentsUsageView: View {
    @ObservedObject private var data = AgentsDataStore.shared
    @Default(.agentUsageEnabled) private var enabled

    var body: some View {
        if !enabled {
            AgentsPanelMessage(text: "Switch on Usage in Settings > Agents to see tokens per day from the agents' local logs.")
        } else if let report = data.usage {
            AgentUsageReportView(report: report)
        } else if let error = data.usageError {
            AgentsPanelMessage(text: error)
        } else {
            VStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Reading local logs…").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct AgentUsageReportView: View {
    let report: AgentUsageReport
    @State var period: AgentUsageTotals.Period = .day

    var body: some View {
        let totals = AgentUsageTotals(records: report.records, period: period, now: Date(), calendar: .current, price: AgentPricing.cost)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Picker("", selection: $period) {
                    Text("Day").tag(AgentUsageTotals.Period.day)
                    Text("Week").tag(AgentUsageTotals.Period.week)
                    Text("Month").tag(AgentUsageTotals.Period.month)
                    Text("Year").tag(AgentUsageTotals.Period.year)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text("\(AgentNumberFormat.tokens(totals.tokens)) tokens")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    if let cost = totals.cost {
                        Text("≈ \(cost.formatted(.currency(code: "USD")))\(totals.hasUnpricedTokens ? "+" : "")")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .help("Estimated at public API list prices. Subscriptions are billed differently; models without a known price are left out.")
                    }
                }
            }
            if !report.complete {
                HStack(spacing: 6) {
                    ProgressView(value: Double(report.filesRead), total: Double(max(1, report.filesTotal)))
                        .progressViewStyle(.linear)
                        .frame(width: 80)
                    Text("Reading local logs, \(report.filesRead) of \(report.filesTotal) files. Totals so far.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            if period != .day, totals.daily.count > 1 {
                AgentUsageBars(daily: totals.daily)
                    .frame(height: 36)
            }
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(totals.rows) { row in
                        HStack(spacing: 6) {
                            Text(AgentUsageSource(rawValue: row.agent)?.displayName ?? row.agent)
                                .foregroundStyle(.secondary)
                                .frame(width: 80, alignment: .leading)
                            Text(row.model).lineLimit(1)
                            Spacer()
                            Text(AgentNumberFormat.tokens(row.tokens)).monospacedDigit()
                            Text(row.cost.map { $0.formatted(.currency(code: "USD")) } ?? "—")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 64, alignment: .trailing)
                        }
                        .font(.system(size: 11))
                    }
                    if totals.rows.isEmpty {
                        Text("No usage in this period.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .foregroundStyle(.white)
    }
}

struct AgentUsageBars: View {
    let daily: [(day: String, tokens: Int)]

    var body: some View {
        GeometryReader { geometry in
            let peak = max(1, daily.map(\.tokens).max() ?? 1)
            let spacing: CGFloat = daily.count > 60 ? 0.5 : 2
            let width = max(1, (geometry.size.width - spacing * CGFloat(daily.count - 1)) / CGFloat(daily.count))
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(daily, id: \.day) { item in
                    RoundedRectangle(cornerRadius: min(2, width / 2))
                        .fill(Color.effectiveAccent.opacity(0.8))
                        .frame(width: width, height: max(1, geometry.size.height * CGFloat(item.tokens) / CGFloat(peak)))
                        .help("\(item.day): \(AgentNumberFormat.tokens(item.tokens)) tokens")
                }
            }
        }
    }
}

struct AgentsLimitsView: View {
    @ObservedObject private var data = AgentsDataStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(data.limitRows, id: \.provider) { row in
                    AgentLimitRow(provider: row.provider, report: row.report)
                }
            }
        }
    }
}

struct AgentLimitRow: View {
    let provider: AgentLimitProvider
    let report: AgentLimitReport?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(provider.displayName).font(.system(size: 12, weight: .semibold))
                if let source = report?.source, source != .none {
                    Text(source.label).font(.system(size: 9)).foregroundStyle(.secondary)
                }
                Spacer()
                if let observed = report?.observedAt {
                    Text(observed, style: .relative).font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
            if let report, !report.windows.isEmpty {
                ForEach(report.windows) { window in
                    AgentLimitBar(window: window)
                }
            } else if let report {
                VStack(alignment: .leading, spacing: 1) {
                    Text((report.unavailableKind ?? .failed).title)
                        .font(.system(size: 10, weight: .medium))
                    if let reason = report.unavailableReason, !reason.isEmpty {
                        Text(reason)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                Text("Checking…")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.white)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.05)))
    }
}

struct AgentLimitBar: View {
    let window: AgentLimitWindow

    var body: some View {
        let used = min(100, max(0, window.usedPercent))
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(LocalizedStringKey(window.label)).font(.system(size: 10))
                Spacer()
                Text("\(Int(used.rounded()))% used").font(.system(size: 10, weight: .medium).monospacedDigit())
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    Capsule().fill(color(for: used)).frame(width: geometry.size.width * used / 100)
                }
            }
            .frame(height: 5)
            Text(detail)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
    }

    private var detail: String {
        var parts: [String] = []
        if let reset = window.resetsAt {
            parts.append("Resets \(reset.formatted(date: Calendar.current.isDateInToday(reset) ? .omitted : .abbreviated, time: .shortened))")
        }
        switch AgentLimitParser.pace(of: window, now: Date()) {
        case .lasts: parts.append("at this pace it lasts")
        case .runsOut(let date): parts.append("at this pace it runs out \(date.formatted(date: .omitted, time: .shortened))")
        case .unknown: break
        }
        return parts.joined(separator: " · ")
    }

    private func color(for used: Double) -> Color {
        used >= 90 ? .red : used >= 70 ? .orange : .green
    }
}

struct AgentsPanelMessage: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension AgentLimitReport.Source {
    var label: String {
        switch self {
        case .localRecords: "from local records"
        case .statusLine: "from Claude Code's status line"
        case .undocumentedEndpoint: "from an undocumented endpoint"
        case .none: ""
        }
    }
}
