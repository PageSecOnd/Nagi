import Foundation

// Experimental. One instance per process. An aria2 attempt owns a directory,
// possibly containing many files. Never route it through the single-file mover.
@MainActor
final class Aria2DownloadEngine: DownloadEngine {
    struct Options: Sendable {
        var trackers: [URL] = []
        var selected: [Int] = []
        var downloadLimit: Int32 = 0
        var uploadLimit: Int32 = 0
        var connections: Int32 = 4
    }
    var options = Options()
    var onEvent: (@MainActor (EngineEvent) -> Void)?
    private var ids: [UUID: UInt64] = [:]
    private var paused = Set<UUID>()
    private let worker = DispatchQueue(label: "nagi.libaria2")
    private let root: URL
    private var running = true
    private var polling = false

    init(root: URL, dht: Bool = false) throws {
        self.root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        guard worker.sync(execute: { nagi_open(root.path, dht ? 1 : 0) }) == 0 else {
            throw URLError(.cannotLoadFromNetwork)
        }
    }

    func start(_ token: UUID, source: URL, resumeData: Data?) throws {
        guard running, resumeData == nil else { throw URLError(.cannotDecodeContentData) }
        if let gid = ids[token] {
            worker.async { _ = nagi_action(gid, 1) }
            return
        }
        let torrent = source.isFileURL && source.pathExtension.lowercased() == "torrent"
        guard torrent || ["http", "https", "ftp", "magnet"].contains(source.scheme?.lowercased() ?? "") else {
            throw URLError(.unsupportedURL)
        }
        let folder = root.appendingPathComponent(token.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let opt = options
        let input = torrent ? source.path : source.absoluteString
        ids[token] = 0
        worker.async {
            let gid = nagi_add(input, torrent ? 1 : 0, folder.path,
                               opt.trackers.map(\.absoluteString).joined(separator: ","),
                               opt.selected.filter { $0 > 0 }.map { String($0) }.joined(separator: ","),
                               max(0, opt.downloadLimit), max(0, opt.uploadLimit), min(16, max(1, opt.connections)))
            Task { @MainActor in
                guard self.ids[token] != nil else {
                    if gid != 0 { self.worker.async { _ = nagi_action(gid, 2) } }
                    return
                }
                if gid == 0 {
                    self.ids[token] = nil
                    self.onEvent?(.failed(token, "aria2.add", nil))
                } else {
                    self.ids[token] = gid
                    self.poll()
                }
            }
        }
    }

    private func poll() {
        guard !polling, running, !ids.isEmpty else { return }
        polling = true
        let batch = ids
        worker.asyncAfter(deadline: .now() + .milliseconds(120)) {
            let status = nagi_step()
            let snapshots = batch.filter { $0.value != 0 }.mapValues { nagi_read($0) }
            Task { @MainActor in
                self.polling = false
                guard self.running else { return }
                for (token, snap) in snapshots where batch[token] == self.ids[token] {
                    if status <= 0 || snap.state < 0 {
                        self.ids[token] = nil
                        self.onEvent?(.failed(token, "aria2 \(snap.error)", nil))
                    } else if snap.next != 0 {
                        self.ids[token] = snap.next
                    } else if snap.state == 2 {
                        self.ids[token] = nil
                        self.onEvent?(.directoryReady(token, self.root.appendingPathComponent(token.uuidString)))
                    } else if snap.state == 1 {
                        if self.paused.insert(token).inserted { self.onEvent?(.paused(token, nil)) }
                    } else {
                        self.paused.remove(token)
                        self.onEvent?(.progress(token, snap.received, snap.total))
                    }
                }
                self.poll()
            }
        }
    }

    func pause(_ token: UUID) {
        if let gid = ids[token] { worker.async { _ = nagi_action(gid, 0) } }
    }

    func cancel(_ token: UUID) {
        paused.remove(token)
        if let gid = ids.removeValue(forKey: token) { worker.async { _ = nagi_action(gid, 2) } }
    }

    func close() {
        running = false
        ids.removeAll()
        worker.async { nagi_close() }
    }
}
