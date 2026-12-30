import Foundation
import SwiftData

enum Phase: String {
    case choosing, seeding, queued, running, pausing, paused, failed, cancelled, completed
    var occupiesSlot: Bool { self == .seeding || self == .running || self == .pausing }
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
    // Optional addition for lightweight migration of the 0.1 store.
    var torrentData: Data?
    @Transient var manifest: Torrent?
    func record(_ value: Torrent) {
        manifest = value
        torrentData = try? JSONEncoder().encode(value)
    }
    var engineRaw: String?
    var engine: EngineChoice {
        engineRaw == EngineChoice.aria2.rawValue ? .aria2 : .urlSession
    }
    var issue: String?
    @Attribute(.externalStorage) var resumeData: Data?

    var phase: Phase {
        get { Phase(rawValue: state) ?? .failed }
        set { state = newValue.rawValue }
    }

    init(_ url: URL, engine: EngineChoice = .urlSession) {
        engineRaw = engine.rawValue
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
        if phase == .cancelled || (engine == .urlSession && resumeData == nil) {
            received = 0
            total = -1
        }
        issue = nil
        phase = .queued
    }
}

enum Scheduler {
    static func next(_ items: [Download], limit: Int, allowAria: Bool = true, btLimit: Int = 8) -> [Download] {
        let occupied = items.filter { $0.phase.occupiesSlot && $0.phase != .seeding }.count
        var room = btLimit - items.filter { $0.manifest != nil && $0.phase.occupiesSlot && $0.phase != .seeding }.count
        return Array(items.filter { item in
            guard item.phase == .queued && (allowAria || item.engine != .aria2) else { return false }
            if item.manifest != nil { room -= 1; return room >= 0 }
            return true
        }
            .prefix(max(0, limit - occupied)))
    }
}
