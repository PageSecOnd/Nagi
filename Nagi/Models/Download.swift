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
    var position:Int?
    var started:Date?
    var attempts:Int?
    var journal:Data?
    var configuration:Data?
    var responseData:Data?
    @Attribute(.externalStorage) var savedMap:Data?
    @Transient var telemetry = Telemetry()
    @Attribute(.externalStorage) var resumeData: Data?

    var phase: Phase {
        get { Phase(rawValue: state) ?? .failed }
        set {
            guard state != newValue.rawValue else { return }
            state = newValue.rawValue
            log(state)
            if newValue == .running {
                if started == nil { started = Date() }
                attempts = (attempts ?? 0)+1
                telemetry.series += 1
            } else if !newValue.occupiesSlot {
                telemetry.connections = nil
                if newValue == .cancelled { savedMap = nil; telemetry.stream = nil }
                else if let bitmap = telemetry.stream?.bitmap { savedMap = bitmap.archive }
                if !telemetry.transactions.isEmpty { responseData = try? JSONEncoder().encode(telemetry.transactions) }
            }
        }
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
        log("created")
        log("queued")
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
