import Foundation
import SwiftData

enum Phase: String {
    case queued, running, pausing, paused, failed, cancelled, completed
    var occupiesSlot: Bool { self == .running || self == .pausing }
    var canRetry: Bool { self == .paused || self == .failed || self == .cancelled }
}

@Model
final class Download {
    @Attribute(.unique) var id: UUID
    var attempt: UUID
    var source: URL
    var name: String
    var relativePath: String?
    var created: Date
    var finished: Date?
    var received: Int64
    var total: Int64
    var state: String
    var issue: String?
    @Attribute(.externalStorage) var resumeData: Data?

    var phase: Phase {
        get { Phase(rawValue: state) ?? .failed }
        set { state = newValue.rawValue }
    }

    init(_ url: URL) {
        id = UUID()
        attempt = UUID()
        source = url
        name = url.lastPathComponent == "/" ? "Download" : Files.clean(url.lastPathComponent)
        created = Date()
        received = 0
        total = -1
        state = Phase.queued.rawValue
    }

    func requeue() {
        guard phase.canRetry else { return }
        if resumeData == nil { received = 0; total = -1 }
        issue = nil
        phase = .queued
    }
}

enum Scheduler {
    static func next(_ items: [Download], limit: Int) -> [Download] {
        let occupied = items.filter { $0.phase.occupiesSlot }.count
        return Array(items.filter { $0.phase == .queued }.prefix(max(0, limit - occupied)))
    }
}
