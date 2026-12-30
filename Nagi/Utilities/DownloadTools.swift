import Foundation

func tr(_ key: String) -> String { NSLocalizedString(key, comment: "") }

enum Links {
    static func parse(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: { $0.isWhitespace || $0.isNewline }),
              var parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              (1...65535).contains(parts.port ?? 80) else { return nil }
        parts.fragment = nil
        return parts.url
    }
}

enum Metrics {
    static func size(_ bytes: Int64) -> String {
        guard bytes >= 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func eta(_ received: Int64, _ total: Int64, _ speed: Double) -> Int? {
        guard total > 0, received >= 0, speed > 0 else { return nil }
        return Int(exactly: ceil(Double(max(0, total - received)) / speed))
    }

    static func duration(_ seconds: Int?) -> String {
        guard let s = seconds else { return "—" }
        return String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

struct Meter {
    var bytes: Int64
    var time: TimeInterval
    var rate = 0.0

    mutating func sample(_ count: Int64, at now: TimeInterval) {
        let delta = now - time
        guard delta >= 0.5 || count < bytes else { return }
        rate = delta > 0 ? Double(max(0, count - bytes)) / delta : 0
        bytes = count
        time = now
    }
}
