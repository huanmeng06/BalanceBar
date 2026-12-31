import Foundation
import OSLog

/// A deadline the shared reset service (#607) read from one official post. It is an announced
/// window boundary, never proof of a reset, and is usable only while codex-reset.com still
/// publishes the same post with the same text. That live check replaces the service's
/// `valid_until`, so an unchanged post keeps its countdown however rarely the service runs.
struct CodexResetAIDeadline: Codable, Equatable {
    static let serviceURL = URL(string: "https://huanmeng06.github.io/BalanceBar/reset-service/v1/latest.json")!

    let postID: String
    /// Post text with whitespace runs collapsed, so only real edits invalidate the deadline.
    let postText: String
    let deadlineAt: Date

    /// Same absolute range as `ResponseParsingSupport.timestampDate`; anything outside it is
    /// damaged data that could overflow the countdown.
    private static let validTimestamps: Range<TimeInterval> = 1_000_000_000..<10_000_000_000

    /// Observed length of a `summary` the website cut off; it documents none.
    private static let truncatedSummaryLength = 200

    init?(postID: String, postText: String, deadlineAt: Date) {
        let text = Self.normalized(postText)
        guard !postID.isEmpty, !text.isEmpty,
              Self.validTimestamps.contains(deadlineAt.timeIntervalSince1970) else { return nil }
        self.postID = postID
        self.postText = text
        self.deadlineAt = deadlineAt
    }

    /// Returns nil unless the service states an explicit deadline in a schema this version knows.
    static func parse(data: Data) -> CodexResetAIDeadline? {
        struct Payload: Decodable {
            struct Signal: Decodable {
                let post_id: String
                let text: String
            }
            struct Observation: Decodable {
                let kind: String
                let deadline_at: String?
            }
            let schema_version: Int
            let status: String
            let signal: Signal?
            let observation: Observation
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.schema_version == 1,
              payload.status == "deadline",
              payload.observation.kind == "explicit_deadline",
              let signal = payload.signal,
              let deadlineAt = ResponseParsingSupport.timestampDate(payload.observation.deadline_at) else { return nil }
        return CodexResetAIDeadline(postID: signal.post_id, postText: signal.text, deadlineAt: deadlineAt)
    }

    func matches(_ signal: CodexResetOfficialSignal) -> Bool {
        guard signal.postID == postID,
              let summary = signal.postText, isSummarized(by: summary),
              let publishedAt = signal.publishedAt else { return false }
        return deadlineAt > publishedAt
    }

    /// Same text, or its cut-off start. The service applies the same rule (its README, Contract).
    /// Counts and compares Unicode scalars, because the cut may fall inside a composed character.
    private func isSummarized(by summary: String) -> Bool {
        let text = Self.normalized(summary).unicodeScalars
        guard !text.isEmpty else { return false }
        return text.elementsEqual(postText.unicodeScalars)
            || (summary.unicodeScalars.count >= Self.truncatedSummaryLength && postText.unicodeScalars.starts(with: text))
    }

    private static func normalized(_ text: String) -> String {
        // Per scalar: a combining mark after a space is part of the space's `Character`, not whitespace.
        text.unicodeScalars.split(whereSeparator: \.properties.isWhitespace).map(String.init).joined(separator: " ")
    }
}

extension CodexResetForecast {
    /// The website's structured time wins over the AI deadline, which wins over the local
    /// phrase parser. Probability, episode identity and reset confirmation stay untouched.
    func applyingAIDeadline(_ deadline: CodexResetAIDeadline) -> CodexResetForecast {
        guard var signal = officialSignal, signal.acceptsAIDeadline, deadline.matches(signal) else { return self }
        signal.targetAt = deadline.deadlineAt
        signal.windowKind = .deadline
        signal.targetSource = .aiInterpreted
        var copy = self
        copy.officialSignal = signal
        return copy
    }
}

/// Keeps the adopted deadline across launches: the service replaces a good result with an
/// error or `uncertain` one, which must not drop the countdown of an unchanged post.
struct CodexResetAIDeadlineStore {
    private struct StoredDeadline: Codable {
        let version: Int
        let deadline: CodexResetAIDeadline
    }

    private let fileURL: URL

    init(fileURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.fileURL = fileURL ?? support
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "BalanceBar", isDirectory: true)
            .appendingPathComponent("Quota", isDirectory: true)
            .appendingPathComponent("codex-reset-ai-deadline.json")
    }

    /// Missing, damaged and unknown-version files all read as "nothing saved".
    func load() -> CodexResetAIDeadline? {
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode(StoredDeadline.self, from: data),
              stored.version == 1 else { return nil }
        // Decoding bypasses the validating initializer, so run the saved values through it.
        let saved = stored.deadline
        return CodexResetAIDeadline(postID: saved.postID, postText: saved.postText, deadlineAt: saved.deadlineAt)
    }

    func save(_ deadline: CodexResetAIDeadline) {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(StoredDeadline(version: 1, deadline: deadline)).write(to: fileURL, options: .atomic)
        } catch {
            Logger(subsystem: Bundle.main.bundleIdentifier ?? "BalanceBar", category: "Quota")
                .debug("Codex reset AI deadline write failed")
        }
    }

    func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
