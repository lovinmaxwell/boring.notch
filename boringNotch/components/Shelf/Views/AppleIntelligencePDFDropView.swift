//
//  AppleIntelligencePDFDropView.swift
//  boringNotch
//
//  Shelf tile that summarizes dropped (or picked) PDFs with the on-device
//  Apple Intelligence model. Shown only when enabled in Shelf settings.
//

import AppKit
import Defaults
import SwiftUI
import UniformTypeIdentifiers

struct PDFSummaryChatMessage: Identifiable, Equatable {
    enum Role {
        case user
        case assistant
        case error
    }

    let id = UUID()
    let role: Role
    let text: String
}

@MainActor
final class AppleIntelligencePDFSummaryState: ObservableObject {
    static let shared = AppleIntelligencePDFSummaryState()

    @Published private(set) var isPresented = false
    @Published private(set) var isProcessing = false
    @Published private(set) var progress = 0.0
    @Published private(set) var title = ""
    @Published private(set) var summary = ""
    @Published private(set) var statusMessage = ""
    @Published private(set) var errorMessage: String?
    @Published private(set) var chatMessages: [PDFSummaryChatMessage] = []
    @Published private(set) var isAnswering = false

    private var documentText = ""
    private var progressTask: Task<Void, Never>?
    private var summaryTask: Task<Void, Never>?

    /// Whether the feature can be offered: enabled in Settings and supported by this OS.
    static var isEnabled: Bool {
        Defaults[.appleIntelligencePDFSummary] && PDFAppleIntelligenceSummaryService.isSupportedOS
    }

    /// Summarizes the PDFs among `urls` and presents the result over the shelf.
    func summarize(_ urls: [URL]) {
        let pdfURLs = urls.filter(AppleIntelligencePDFDropHandler.isPDF)
        guard !pdfURLs.isEmpty else {
            showError(String(localized: "Drop a PDF file on the Apple Intelligence tile to summarize it."))
            return
        }

        let title = Self.title(for: pdfURLs)
        start(title: title)
        summaryTask?.cancel()
        summaryTask = Task { @MainActor in
            do {
                let result = try await pdfURLs.accessSecurityScopedResources { urls in
                    try await PDFAppleIntelligenceSummaryService.shared.summarizePDFsWithContext(at: urls)
                }
                guard !Task.isCancelled else { return }
                show(summary: result.summary, title: title, documentText: result.documentText)
            } catch {
                guard !Task.isCancelled else { return }
                Log.shelf.error("Failed to summarize PDF: \(error.localizedDescription)")
                showError(error.localizedDescription)
            }
        }
    }

    func dismiss() {
        progressTask?.cancel()
        summaryTask?.cancel()
        isPresented = false
        isProcessing = false
        isAnswering = false
        progress = 0
        chatMessages = []
        documentText = ""
    }

    func ask(_ question: String) async {
        let trimmedQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuestion.isEmpty, !isProcessing, !isAnswering, errorMessage == nil else { return }

        withAnimation(.smooth(duration: 0.22)) {
            chatMessages.append(PDFSummaryChatMessage(role: .user, text: trimmedQuestion))
            isAnswering = true
        }

        do {
            let response = try await PDFAppleIntelligenceSummaryService.shared.answerQuestion(
                trimmedQuestion,
                summary: summary,
                documentText: documentText
            )
            guard isPresented else { return }
            withAnimation(.smooth(duration: 0.25)) {
                chatMessages.append(PDFSummaryChatMessage(role: .assistant, text: response))
                isAnswering = false
            }
        } catch {
            guard isPresented else { return }
            withAnimation(.smooth(duration: 0.25)) {
                chatMessages.append(PDFSummaryChatMessage(role: .error, text: error.localizedDescription))
                isAnswering = false
            }
        }
    }

    private func start(title: String) {
        progressTask?.cancel()
        self.title = title
        summary = ""
        documentText = ""
        errorMessage = nil
        chatMessages = []
        isAnswering = false
        statusMessage = Self.statusMessage(for: 0)
        progress = 0.06
        isProcessing = true
        isPresented = true

        // The model reports no progress; this eases towards 92% until the reply arrives.
        progressTask = Task { @MainActor in
            while !Task.isCancelled && isProcessing {
                try? await Task.sleep(for: .milliseconds(520))
                guard !Task.isCancelled && isProcessing else { return }

                let step = max(0.012, (0.92 - progress) * 0.16)
                withAnimation(.smooth(duration: 0.5)) {
                    progress = min(0.92, progress + step)
                    statusMessage = Self.statusMessage(for: progress)
                }
            }
        }
    }

    private func show(summary: String, title: String, documentText: String) {
        progressTask?.cancel()
        self.title = title
        self.summary = summary
        self.documentText = documentText
        errorMessage = nil
        withAnimation(.smooth(duration: 0.25)) {
            progress = 1
            isProcessing = false
            isPresented = true
        }
    }

    private func showError(_ message: String) {
        progressTask?.cancel()
        title = String(localized: "Apple Intelligence")
        summary = ""
        documentText = ""
        errorMessage = message
        chatMessages = []
        isAnswering = false
        withAnimation(.smooth(duration: 0.25)) {
            progress = 1
            isProcessing = false
            isPresented = true
        }
    }

    private static func title(for urls: [URL]) -> String {
        guard urls.count > 1 else {
            return urls.first?.deletingPathExtension().lastPathComponent ?? ""
        }
        return String(localized: "\(urls.count) PDFs summarized")
    }

    private static func statusMessage(for progress: Double) -> String {
        switch progress {
        case ..<0.24:
            return String(localized: "Reading PDF")
        case ..<0.46:
            return String(localized: "Finding the important parts")
        case ..<0.68:
            return String(localized: "Apple Intelligence is summarizing")
        case ..<0.88:
            return String(localized: "Almost done")
        default:
            return String(localized: "Finishing up")
        }
    }
}

struct AppleIntelligencePDFDropView: View {
    let dropInteraction: DropInteractionState
    @ObservedObject private var summaryState = AppleIntelligencePDFSummaryState.shared

    private static let acceptedTypes: [UTType] = [.fileURL, .url, .pdf]

    private var isTargeted: Bool { dropInteraction.appleIntelligenceDropTargeting }

    var body: some View {
        @Bindable var interaction = dropInteraction

        dropArea
            .onDrop(of: Self.acceptedTypes, isTargeted: $interaction.appleIntelligenceDropTargeting) { providers in
                interaction.dropEvent = true
                Task { @MainActor in
                    let urls = await AppleIntelligencePDFDropHandler.pdfURLs(from: providers)
                    summaryState.summarize(urls)
                }
                return true
            }
            .onTapGesture {
                choosePDFsAndSummarize()
            }
            .help("Summarize PDFs with Apple Intelligence")
    }

    private var dropArea: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(
                    LinearGradient(
                        colors: [Color.black.opacity(0.35), Color.black.opacity(0.20)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            isTargeted ? Color.white.opacity(0.72) : Color.white.opacity(0.1),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10])
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(AppleIntelligenceGradient.angular, lineWidth: 2)
                        .opacity(isTargeted ? 1 : 0)
                )
                .shadow(color: Color.black.opacity(0.6), radius: 6, x: 0, y: 2)

            VStack(spacing: 5) {
                Image(systemName: isTargeted ? "apple.intelligence" : "doc.text.magnifyingglass")
                    .font(.system(size: 31, weight: .semibold))
                    .foregroundStyle(isTargeted ? AnyShapeStyle(AppleIntelligenceGradient.linear) : AnyShapeStyle(Color.gray))
                    .frame(width: 56, height: 56)
                    .scaleEffect(isTargeted ? 1.06 : 1.0)
                    .animation(.spring(response: 0.36, dampingFraction: 0.7), value: isTargeted)

                Text("Summarize with Apple Intelligence")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor(.white.opacity(0.86))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)

            if summaryState.isProcessing {
                RoundedRectangle(cornerRadius: 12)
                    .fill(.black.opacity(0.35))
                    .overlay(
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                            .scaleEffect(0.8)
                    )
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }

    private func choosePDFsAndSummarize() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.pdf]
        panel.title = String(localized: "Select PDFs to summarize")
        panel.message = String(localized: "Choose PDFs to summarize with Apple Intelligence")

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        summaryState.summarize(panel.urls)
    }
}

enum AppleIntelligenceGradient {
    static let colors: [Color] = [
        Color(red: 0.50, green: 0.82, blue: 1.0),
        Color(red: 0.72, green: 0.66, blue: 1.0),
        Color(red: 1.0, green: 0.66, blue: 0.86),
        Color(red: 1.0, green: 0.78, blue: 0.62),
        Color(red: 1.0, green: 0.92, blue: 0.58)
    ]

    static var linear: LinearGradient {
        LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
    }

    static var angular: AngularGradient {
        AngularGradient(colors: colors + [colors[0]], center: .center)
    }
}

enum AppleIntelligencePDFDropHandler {
    static func pdfURLs(from providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        var seen = Set<String>()

        for provider in providers {
            var candidate = await provider.extractFileURL()
            if candidate == nil, let url = await provider.extractURL(), url.isFileURL {
                candidate = url
            }
            if candidate == nil {
                candidate = await provider.extractItem()
            }
            guard let url = candidate, isPDF(url),
                  seen.insert(url.standardizedFileURL.path).inserted else { continue }
            urls.append(url)
        }

        return urls
    }

    static func isPDF(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "pdf" {
            return true
        }
        if let contentType = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType {
            return contentType.conforms(to: .pdf)
        }
        return false
    }
}
