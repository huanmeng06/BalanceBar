import Foundation

struct DashboardLogEntry: Equatable {
    enum Level: String, CaseIterable {
        case debug = "DEBUG", info = "INFO", warning = "WARN", error = "ERROR"
    }

    struct Field: Equatable {
        var key: String
        var value: String
    }

    let id: Int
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

    /// Match occurrences from the end so a trimmed prefix can drop duplicate records too.
    static func restoredIDs(_ ids: Set<Int>, from previous: [Self], to current: [Self]) -> Set<Int> {
        var candidates = Dictionary(grouping: current, by: \.rawLine)
        var restored: Set<Int> = []
        for entry in previous.reversed() {
            guard let match = candidates[entry.rawLine]?.popLast() else { continue }
            if ids.contains(entry.id) { restored.insert(match.id) }
        }
        return restored
    }
}
