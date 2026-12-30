import Foundation

enum EngineEvent: Sendable {
    case progress(UUID, Int64, Int64)
    case ready(UUID, String?)
    case directoryReady(UUID, URL)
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
