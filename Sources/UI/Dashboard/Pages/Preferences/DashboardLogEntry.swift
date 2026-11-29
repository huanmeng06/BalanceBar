import Foundation

struct DashboardLogEntry: Equatable {
    enum Level: String, CaseIterable {
        case debug = "DEBUG", info = "INFO", warning = "WARN", error = "ERROR"
    }

    struct Field: Equatable {
        var key: String
        var value: String
    }

    var id: Int
    var date: Date?
    var rawTimestamp: String
    var level: Level?
    var category: String
    var session: String?
    var message: String
    var fields: [Field]
    var rawLine: String

    private static let prefix = try! NSRegularExpression(
        pattern: #"^\[([^\]]+)\] \[(DEBUG|INFO|WARN|ERROR)\] \[([^\]]*)\] \[session=([^\]]*)\] ([\s\S]*)$"#
    )
    private static let fieldKey = try! NSRegularExpression(pattern: #"^[A-Za-z0-9_.\-]+\z"#)

    static func parse(_ text: String) -> [Self] {
        let timestamp = ISO8601DateFormatter()
        timestamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
            .enumerated().compactMap { id, slice in
                guard !slice.isEmpty else { return nil }
                let line = String(slice)
                let source = line as NSString
                guard let match = prefix.firstMatch(in: line, range: NSRange(location: 0, length: source.length)) else {
                    return Self(id: id, date: nil, rawTimestamp: "", level: nil, category: "",
                                session: nil, message: line, fields: [], rawLine: line)
                }

                let rawTimestamp = source.substring(with: match.range(at: 1))
                let parts = source.substring(with: match.range(at: 5)).components(separatedBy: "; ")
                var message = parts[0]
                var fields: [Field] = []
                for part in parts.dropFirst() {
                    if let equals = part.firstIndex(of: "=") {
                        let key = String(part[..<equals])
                        if fieldKey.firstMatch(in: key, range: NSRange(key.startIndex..., in: key)) != nil {
                            fields.append(Field(key: key, value: String(part[part.index(after: equals)...])))
                            continue
                        }
                    }
                    message += "; " + part
                }
                return Self(id: id, date: timestamp.date(from: rawTimestamp), rawTimestamp: rawTimestamp,
                            level: Level(rawValue: source.substring(with: match.range(at: 2))),
                            category: source.substring(with: match.range(at: 3)),
                            session: source.substring(with: match.range(at: 4)),
                            message: message, fields: fields, rawLine: line)
            }
    }

    static func displayText(_ text: String, folded: Bool = false) -> String {
        var result = ""
        var characters = text.unicodeScalars.makeIterator()
        while let character = characters.next() {
            guard character == "\\", let next = characters.next() else {
                result.unicodeScalars.append(character)
                continue
            }
            switch next {
            case "n": result += folded ? " " : "\n"
            case "r": result += folded ? " " : "\r"
            case "\\": result += "\\"
            default:
                result += "\\"
                result.unicodeScalars.append(next)
            }
        }
        return result
    }

    /// Length of the longest old suffix that is also the new prefix.
    static func overlap(from old: [Self], to new: [Self]) -> Int {
        guard !new.isEmpty else { return 0 }
        let pattern = new.map(\.rawLine)
        var borders = Array(repeating: 0, count: pattern.count)
        var length = 0
        for index in pattern.indices.dropFirst() {
            while length > 0 && pattern[index] != pattern[length] { length = borders[length - 1] }
            if pattern[index] == pattern[length] { length += 1 }
            borders[index] = length
        }
        length = 0
        for entry in old {
            while length > 0 && (length == pattern.count || entry.rawLine != pattern[length]) {
                length = borders[length - 1]
            }
            if entry.rawLine == pattern[length] { length += 1 }
        }
        return length
    }

    static func align(_ parsed: [Self], after previous: [Self], nextID: inout Int) -> [Self] {
        let count = overlap(from: previous, to: parsed)
        let retained = previous.suffix(count)
        var entries = parsed
        if count > 0 {
            for (index, old) in retained.enumerated() { entries[index].id = old.id }
        } else {
            // A replacement snapshot can still contain exact matches out of sequence.
            var candidates = Dictionary(grouping: previous, by: \.rawLine)
            for index in entries.indices.reversed() {
                entries[index].id = candidates[entries[index].rawLine]?.popLast()?.id ?? -1
            }
        }
        for index in entries.indices where count > 0 ? index >= count : entries[index].id == -1 {
            entries[index].id = nextID
            nextID += 1
        }
        return entries
    }
}
