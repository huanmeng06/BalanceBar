import Foundation

struct DashboardLogFilter: Equatable {
    var minimumLevel: DashboardLogEntry.Level?
    private(set) var query: String
    private let category: String?
    private let keyword: String
    private let keywordBytes: [UInt8]
    private let categoryBytes: [UInt8]
    private let requiresNonASCII: Bool
    private let usesASCIIComparison: Bool

    init(minimumLevel: DashboardLogEntry.Level? = nil, query: String = "") {
        self.minimumLevel = minimumLevel
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if self.query.lowercased().hasPrefix("category:") {
            let parts = self.query.dropFirst("category:".count).split(maxSplits: 1, whereSeparator: \.isWhitespace)
            category = parts.first.map(String.init) ?? ""
            keyword = parts.dropFirst().first.map(String.init) ?? ""
        } else {
            category = nil
            keyword = self.query
        }
        keywordBytes = Array(keyword.utf8).map(Self.foldASCII)
        categoryBytes = Array((category ?? "").utf8).map(Self.foldASCII)
        requiresNonASCII = Self.requiresNonASCII(keyword) || Self.requiresNonASCII(category ?? "")
        usesASCIIComparison = keywordBytes.allSatisfy { $0 < 128 } && categoryBytes.allSatisfy { $0 < 128 }
    }

    var isActive: Bool { minimumLevel != nil || !query.isEmpty }

    // Writer timestamps are 24 ASCII bytes. Keep alternate formats and
    // Unicode candidates on the exact parser path.
    func mayMatch(_ line: UnsafeRawBufferPointer.SubSequence) -> Bool {
        let start = line.startIndex
        if let minimumLevel, line.count > 33, line[start] == 91,
           line[start + 25] == 93, line[start + 26] == 32, line[start + 27] == 91 {
            switch line[start + 28] {
            case 68: if minimumLevel != .debug { return false }
            case 73: if minimumLevel == .warning || minimumLevel == .error { return false }
            case 87: if minimumLevel == .error { return false }
            default: break
            }
        }
        guard !keywordBytes.isEmpty || !categoryBytes.isEmpty else { return true }
        guard requiresNonASCII || usesASCIIComparison else { return true }
        guard line.allSatisfy({ $0 < 128 }) else { return true }
        if requiresNonASCII { return false }
        if !categoryBytes.isEmpty,
           line.count > 34, line[start] == 91, line[start + 25] == 93,
           let endLevel = line.dropFirst(28).firstIndex(of: 93),
           endLevel + 2 < line.endIndex, line[endLevel + 1] == 32, line[endLevel + 2] == 91 {
            let categoryStart = endLevel + 3
            guard let categoryEnd = line[categoryStart...].firstIndex(of: 93),
                  categoryEnd - categoryStart >= categoryBytes.count,
                  zip(line[categoryStart..<categoryEnd], categoryBytes).allSatisfy({ Self.foldASCII($0.0) == $0.1 })
            else { return false }
        }
        if !keywordBytes.isEmpty {
            guard line.count >= keywordBytes.count else { return false }
            for index in start...(line.endIndex - keywordBytes.count)
                where Self.foldASCII(line[index]) == keywordBytes[0] {
                if zip(line[index...], keywordBytes).allSatisfy({ Self.foldASCII($0.0) == $0.1 }) { return true }
            }
            return false
        }
        return true
    }

    private static func foldASCII(_ byte: UInt8) -> UInt8 {
        (65...90).contains(byte) ? byte + 32 : byte
    }

    private static func requiresNonASCII(_ text: String) -> Bool {
        guard text.utf8.contains(where: { $0 >= 128 }) else { return false }
        // Foundation's case-insensitive search can match ASCII for these
        // scalars even when folding and normalization leave non-ASCII bytes.
        guard !text.unicodeScalars.contains(where: { $0.value == 0x0345 || $0.value == 0x1E9A }) else {
            return false
        }
        return text.folding(options: .caseInsensitive, locale: nil)
            .precomposedStringWithCanonicalMapping.utf8.contains { $0 >= 128 }
    }

    func matches(_ entry: DashboardLogEntry) -> Bool {
        if let minimumLevel {
            let levels = DashboardLogEntry.Level.allCases
            guard let level = entry.level, let threshold = levels.firstIndex(of: minimumLevel),
                  levels[threshold...].contains(level) else { return false }
        }
        if let category, !category.isEmpty,
           entry.category.range(of: category, options: [.caseInsensitive, .anchored]) == nil { return false }
        return matchesKeyword(in: entry.rawLine)
    }

    func matchesKeyword(in text: String) -> Bool {
        keyword.isEmpty || text.range(of: keyword, options: .caseInsensitive) != nil
    }

    func highlightRanges(in text: String) -> [Range<String.Index>] {
        guard !keyword.isEmpty else { return [] }
        var ranges: [Range<String.Index>] = []
        var start = text.startIndex
        while let match = text.range(of: keyword, options: .caseInsensitive, range: start..<text.endIndex) {
            ranges.append(match)
            start = match.upperBound
        }
        return ranges
    }
}
