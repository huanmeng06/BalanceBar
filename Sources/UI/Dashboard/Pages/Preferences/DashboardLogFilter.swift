import Foundation

struct DashboardLogFilter: Equatable {
    var minimumLevel: DashboardLogEntry.Level?
    private(set) var query: String
    private let category: String?
    private let keyword: String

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
    }

    var isActive: Bool { minimumLevel != nil || !query.isEmpty }

    func matches(_ entry: DashboardLogEntry) -> Bool {
        if let minimumLevel {
            let levels = DashboardLogEntry.Level.allCases
            guard let level = entry.level, let threshold = levels.firstIndex(of: minimumLevel),
                  levels[threshold...].contains(level) else { return false }
        }
        if let category, !category.isEmpty,
           entry.category.range(of: category, options: [.caseInsensitive, .anchored]) == nil { return false }
        return keyword.isEmpty || entry.rawLine.range(of: keyword, options: .caseInsensitive) != nil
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
