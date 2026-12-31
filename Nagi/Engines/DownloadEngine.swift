import Foundation

enum EngineEvent: Sendable {
    case newGroup(UUID)
    case stream(UUID,StreamSnapshot,Int)
    case certificate(UUID,[String:String])
    case metrics(UUID,[Transaction])
    case traffic(UUID,Int64)
    case progress(UUID, Int64, Int64)
    case ready(UUID, String?)
    case ariaProgress(UUID, Int64, Int64, Int64)
    case swarm(UUID,Swarm)
    case metadata(UUID,Torrent)
    case torrentDone(UUID)
    case checkpoint(UUID)
    case pauseRejected(UUID)
    case ariaStopped
    case ariaError(String)
    case failed(UUID, String, Data?)
    case paused(UUID, Data?)
    case drained
}

@MainActor
protocol DownloadEngine: AnyObject {
    var onEvent: (@MainActor (EngineEvent) -> Void)? { get set }
    func start(_ token: UUID, source: URL, resumeData: Data?) throws
    func pause(_ token: UUID)
    func cancel(_ token: UUID)
}
