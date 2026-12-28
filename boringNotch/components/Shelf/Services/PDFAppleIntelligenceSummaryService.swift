//
//  PDFAppleIntelligenceSummaryService.swift
//  boringNotch
//
//  Summarizes PDFs and answers questions about them with the on-device
//  Apple Intelligence model (FoundationModels, macOS 26+). Nothing leaves the Mac.
//

import Foundation
import PDFKit
#if canImport(FoundationModels)
import FoundationModels
#endif

enum PDFAppleIntelligenceSummaryServiceError: LocalizedError {
    case noReadablePDFText
    case unsupportedOS
    case modelUnavailable(String)
    case emptyModelResponse

    var errorDescription: String? {
        switch self {
        case .noReadablePDFText:
            return String(localized: "No readable text was found in the selected PDF.")
        case .unsupportedOS:
            return String(localized: "Apple Intelligence summaries require macOS 26 or later.")
        case .modelUnavailable(let reason):
            return reason
        case .emptyModelResponse:
            return String(localized: "Apple Intelligence returned an empty response.")
        }
    }
}

actor PDFAppleIntelligenceSummaryService {
    static let shared = PDFAppleIntelligenceSummaryService()

    /// The on-device model has a small context window (about 4K tokens), so the
    /// extracted text is capped well below it to leave room for the instructions and the reply.
    private static let maxCharactersPerPDF = 6_000
    private static let maxCharactersTotal = 6_000

    /// Whether this build and OS can run the on-device model at all.
    nonisolated static var isSupportedOS: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }

    /// Nil when the on-device model is ready; otherwise why it can't be used on this Mac.
    nonisolated static func unavailabilityReason() -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return nil
            case .unavailable(.deviceNotEligible):
                return String(localized: "This Mac does not support Apple Intelligence.")
            case .unavailable(.appleIntelligenceNotEnabled):
                return String(localized: "Turn on Apple Intelligence in System Settings to use PDF summaries.")
            case .unavailable(.modelNotReady):
                return String(localized: "The Apple Intelligence model is still downloading. Try again later.")
            case .unavailable:
                return String(localized: "Apple Intelligence is not available on this Mac.")
            }
        }
        #endif
        return PDFAppleIntelligenceSummaryServiceError.unsupportedOS.errorDescription
    }

    func summarizePDFsWithContext(at urls: [URL]) async throws -> (summary: String, documentText: String) {
        let extractedText = extractText(from: urls)
        guard !extractedText.isEmpty else {
            throw PDFAppleIntelligenceSummaryServiceError.noReadablePDFText
        }

        let prompt = """
        Summarize the following PDF content.
        Keep it concise and structured:
        - 5 key points
        - Important dates/numbers
        - 1 short takeaway
        Reply in the same language as the PDF content.

        PDF content:
        \(extractedText)
        """
        let summary = try await respond(
            to: prompt,
            instructions: "You are a precise assistant that summarizes documents faithfully."
        )
        return (summary, extractedText)
    }

    func answerQuestion(_ question: String, summary: String, documentText: String) async throws -> String {
        let trimmedQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuestion.isEmpty else {
            throw PDFAppleIntelligenceSummaryServiceError.emptyModelResponse
        }

        let context = documentText.isEmpty ? summary : documentText
        let prompt = """
        Answer the user's question using only the PDF context below.
        If the answer is not present in the PDF context, say that the document does not contain enough information.
        Reply in the same language as the question and keep the answer concise.

        PDF context:
        \(context)

        Question:
        \(trimmedQuestion)
        """
        return try await respond(
            to: prompt,
            instructions: "You are a precise assistant that answers questions about a PDF document faithfully."
        )
    }

    private func respond(to prompt: String, instructions: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if let reason = Self.unavailabilityReason() {
                throw PDFAppleIntelligenceSummaryServiceError.modelUnavailable(reason)
            }
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                throw PDFAppleIntelligenceSummaryServiceError.emptyModelResponse
            }
            return text
        }
        #endif
        throw PDFAppleIntelligenceSummaryServiceError.unsupportedOS
    }

    private func extractText(from urls: [URL]) -> String {
        var sections: [String] = []
        var totalCount = 0

        for url in urls {
            let remaining = Self.maxCharactersTotal - totalCount
            guard remaining > 0 else { break }
            guard let document = PDFDocument(url: url),
                  let rawText = document.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawText.isEmpty else {
                continue
            }

            let text = String(rawText.prefix(min(Self.maxCharactersPerPDF, remaining)))
            sections.append("Document: \(url.lastPathComponent)\n\(text)")
            totalCount += text.count
        }

        return sections.joined(separator: "\n\n---\n\n")
    }
}
