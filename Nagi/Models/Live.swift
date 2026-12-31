import ActivityKit
import Foundation
struct NagiAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        let name: String
        let count: Int
        let progress: Double?
        let rate: String
        let sizes: String
        let eta: String
        let status: String
        let island: Bool
        var taskID:String?
        var paused:Bool?
    }
}

import AppIntents

struct TransferIntent:LiveActivityIntent {
    static var title:LocalizedStringResource { "控制传输" }
    static var openAppWhenRun:Bool { true }
    @Parameter(title:"任务") var identifier:String
    @Parameter(title:"继续") var resume:Bool
    init() {}
    init(_ id:String,_ start:Bool) { identifier = id; resume = start }
    @MainActor func perform() async throws -> some IntentResult {
        #if NAGI_ENABLE_LIVE_ACTIVITY
        let lib = Library.shared
        for _ in 0..<50 where lib.loading { try await Task.sleep(for:.milliseconds(100)) }
        guard let item = lib.items.first(where:{$0.id.uuidString == identifier}) else { throw CocoaError(.fileNoSuchFile) }
        if resume && item.phase == .paused { lib.retry(item) }
        if !resume && item.phase.occupiesSlot { lib.pause(item) }
        Continuation.shared.refresh(lib,force:true)
        #endif
        return .result()
    }
}
