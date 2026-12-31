import Foundation

enum EngineChoice: String, Codable, CaseIterable, Identifiable {
    case automatic, aria2, urlSession
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: tr("automatic")
        case .aria2: "aria2"
        case .urlSession: "URLSession"
        }
    }

    // Resolution is final at enqueue time, including for retries.
    func resolved(foreground: Bool) -> EngineChoice {
        self == .automatic ? (foreground ? .aria2 : .urlSession) : self
    }
}

struct AriaOptions: Codable, Sendable, Equatable {
    static let counts = [1, 2, 4, 8, 16]
    static let defaultAgent = "Nagi/0.6.0"
    var connections = 4
    var splits = 4
    var minMiB = 4
    var downKiB = 0
    var upKiB = 0
    var retries = 4
    var waitSeconds = 3
    var agent = defaultAgent
    var taskLimit:Int?
    var headers:String?

    var validated: Self {
        var value = self
        if !Self.counts.contains(connections) { value.connections = 4 }
        if !Self.counts.contains(splits) { value.splits = 4 }
        value.minMiB = min(1024, max(1, minMiB))
        value.downKiB = min(1_048_576, max(0, downKiB))
        value.upKiB = min(1_048_576, max(0, upKiB))
        value.retries = min(100, max(0, retries))
        value.waitSeconds = min(600, max(0, waitSeconds))
        let text = agent.trimmingCharacters(in: .whitespaces)
        if let taskLimit { value.taskLimit = min(1048576,max(0,taskLimit)) }
        if !Privacy.allowed(headers ?? "") { value.headers = nil }
        value.agent = !text.isEmpty && text.utf8.count <= 256 && text.utf8.allSatisfy { (32...126).contains($0) }
            ? text : Self.defaultAgent
        return value
    }

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: "ariaOptions"),
              let decoded = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return decoded.validated
    }
}
