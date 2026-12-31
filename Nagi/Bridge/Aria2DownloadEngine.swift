import Foundation

@MainActor
final class Aria2DownloadEngine: DownloadEngine {
    static let version = String(cString: nagi_core_version())
    var onEvent: (@MainActor (EngineEvent) -> Void)?
    private var options = AriaOptions()
    private var slots = 3
    private lazy var worker = AriaWorker { [weak self] event in self?.onEvent?(event) }

    func configure(_ options: AriaOptions, slots: Int) {
        self.options = options.validated
        self.slots = slots
        worker.configure(self.options, slots: slots)
    }

    func start(_ token: UUID, source: URL, resumeData: Data?) throws {
        guard resumeData == nil, Links.parse(source.absoluteString) != nil else {
            throw URLError(.unsupportedURL)
        }
        worker.start(token, source.absoluteString, options, slots)
    }

    func startHTTP(_ token:UUID,_ source:URL,_ settings:AriaOptions) {
        worker.start(token,source.absoluteString,settings.validated,slots)
    }

    func inspect(_ id: UUID, _ enabled: Bool) { worker.inspect(id,enabled) }
    func startBT(_ token: UUID, _ url: URL, _ torrent: Torrent) {
        worker.start(token,url.absoluteString,options,slots,torrent)
    }

    func pause(_ token: UUID) { worker.pause(token) }
    func cancel(_ token: UUID) { worker.cancel(token) }
    func suspend() { worker.suspend() }
    func terminate() { worker.terminate() }
}

// All mutable worker state, disk work and C calls are confined to queue.
// Each RUN_ONCE yields to pending control commands. Events return in FIFO order.
private final class AriaWorker: @unchecked Sendable {
    private struct Job {
        let gid: UInt64
        var bt: Torrent?
        var started = ProcessInfo.processInfo.systemUptime
        var paused = false
        var cancelling = false
        var lastUpdate: TimeInterval = -1
    }
    private let queue = DispatchQueue(label: "com.nonishiki.nagi.aria2", qos: .utility)
    private let send: @MainActor @Sendable (EngineEvent) -> Void
    private let root = URL.applicationSupportDirectory.appending(path: "Aria2", directoryHint: .isDirectory)
    private var jobs: [UUID: Job] = [:]
    private var opened = false
    private var scheduled = false
    private var inspecting = Set<UUID>()
    private var geo = [String:[String]]()
    private var epoch = 0.0
    private var last = [UUID:TimeInterval]()
    func inspect(_ id: UUID,_ enabled: Bool) {
        queue.async { [self] in
            if enabled { inspecting.insert(id) } else { inspecting.remove(id); geo.removeAll() }
        }
    }

    init(send: @escaping @MainActor @Sendable (EngineEvent) -> Void) { self.send = send }

    private func emit(_ event: EngineEvent) {
        DispatchQueue.main.async { [send] in send(event) }
    }

    private func directory(_ token: UUID) -> URL { root.appendingPathComponent(token.uuidString) }

    private func limits(_ opt: AriaOptions, _ slots: Int) -> Bool {
        nagi_limits(Int32(min(8, slots + jobs.values.filter { $0.bt != nil }.count)), Int64(opt.downKiB) * 1024, Int64(opt.upKiB) * 1024) == 0
    }

    func configure(_ opt: AriaOptions, slots: Int) {
        queue.async { [self] in
            if opened && !limits(opt, slots) { emit(.ariaError("aria2.changeGlobalOption")) }
        }
    }

    func start(_ token: UUID, _ url: String, _ opt: AriaOptions, _ slots: Int, _ torrent: Torrent? = nil) {
        queue.async { [self] in
            let folder = directory(token)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let policy = Policy.load()
                if !opened {
                    guard nagi_open(root.path,policy.dht4 ? 1 : 0,policy.dht6 ? 1 : 0) == 0 else {
                        emit(.failed(token, "aria2.sessionNew", nil))
                        return
                    }
                    opened = true
                }
                guard limits(opt, slots) else {
                    emit(.failed(token, "aria2.changeGlobalOption", nil))
                    return
                }
                if let job = jobs[token] {
                    guard job.paused && nagi_action(job.gid, 1) == 0 else {
                        emit(.failed(token, "aria2.unpauseDownload", nil))
                        return
                    }
                    jobs[token]?.paused = false
                } else {
                    let gid: UInt64
                    if let t = torrent {
                        let dir = t.metadata ? Torrent.root(token) : Torrent.storage(token)
                        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        let source = t.metadata ? url : Torrent.root(token).appendingPathComponent("source.torrent").path
                        let extras = t.locked || t.metadata ? [] : Policy.parse((t.extras + (t.global ? policy.trackers : [])).joined(separator:" "))
                        let seed = Policy.seeds.firstIndex(of:t.seed ?? policy.seed) ?? 0
                        gid = nagi_bt(source,dir.path,t.chosen.map { String($0) }.joined(separator:","),t.metadata ? 1 : 0,
                            extras.joined(separator:","), t.locked ? "" : t.disabled.joined(separator:","),
                            !t.locked && policy.pex ? 1 : 0,Int32(policy.peers),Int32(seed),Int32(policy.minutes),Int32(policy.ratio))
                    } else {
                        gid = nagi_add(url, folder.path, opt.agent, Int32(opt.connections),
                                       Int32(opt.splits), Int32(opt.minMiB),
                                       Int32(opt.retries), Int32(opt.waitSeconds), Int32(opt.taskLimit ?? 0), opt.headers ?? "")
                    }
                    guard gid != 0 else { emit(.failed(token, "aria2.addUri", nil)); return }
                    last[token] = nil
                    emit(.newGroup(token))
                    jobs[token] = Job(gid: gid, bt: torrent)
                }
                schedule()
            } catch { emit(.failed(token, error.localizedDescription, nil)) }
        }
    }

    func pause(_ token: UUID) {
        queue.async { [self] in
            guard let job = jobs[token] else { return }
            if nagi_action(job.gid, 0) < 0 && nagi_read(job.gid).state == 0 {
                emit(.pauseRejected(token))
            }
            schedule()
        }
    }

    func cancel(_ token: UUID) {
        queue.async { [self] in
            if let job = jobs[token] {
                jobs[token]?.cancelling = true
                jobs[token]?.paused = false
                _ = nagi_action(job.gid, 2)
                schedule()
            } else { clean(token) }
        }
    }

    private func clean(_ token: UUID) {
        let folder = directory(token)
        if FileManager.default.fileExists(atPath: folder.path) {
            do { try FileManager.default.removeItem(at: folder) }
            catch { emit(.ariaError(error.localizedDescription)) }
        }
    }

    private func schedule() {
        guard !scheduled, opened, jobs.values.contains(where: { !$0.paused }) else { return }
        scheduled = true
        queue.async { [self] in
            scheduled = false
            guard opened, !jobs.isEmpty else { return }
            guard nagi_step() > 0 else { stop(failed: true); return }
            let now = ProcessInfo.processInfo.systemUptime
            for (token, job) in jobs where !job.paused {
                let state = nagi_read(job.gid)
                if job.cancelling {
                    if state.state != 0 {
                        jobs[token] = nil
                        clean(token)
                    }
                    continue
                }
                if job.bt?.metadata == true && now - job.started > 180 && state.state == 0 {
                    jobs[token]?.cancelling = true
                    _ = nagi_action(job.gid, 2)
                    emit(.failed(token,URLError(.timedOut).localizedDescription,nil))
                    continue
                }
                let sampling = state.state != 0 || now - (last[token] ?? 0) >= 1
                if sampling {
                    last[token] = now
                    if let raw = nagi_http(job.gid, job.bt == nil && (inspecting.contains(token) || state.state != 0) ? 1 : 0) {
                        let stream = StreamSnapshot(String(cString:raw),total:state.total)
                        free(raw)
                        emit(.stream(token,stream,Int(state.connections)))
                    }
                }
                if job.bt != nil && state.state == 0 && sampling {
                    let value = UserDefaults.standard.double(forKey:"geoEpoch")
                    if epoch != value { geo.removeAll(); epoch = value }
                    let detail: Int32 = inspecting.contains(token) ? (job.bt?.metadata == true ? 2 : 1) : 0
                    if let raw = nagi_details(job.gid,detail) {
                        var snap = Swarm(String(cString:raw),cache:&geo)
                        if let torrent = job.bt,!snap.bits.isEmpty {
                            snap.map = PieceMap(torrent.total,Int64(torrent.piece),torrent.count,snap.bits)
                        }
                        free(raw)
                        emit(.swarm(token,snap))
                    }
                }
                if state.state != 0 { last[token] = nil }
                switch state.state {
                case 0:
                    if now - job.lastUpdate >= 0.4 {
                        jobs[token]?.lastUpdate = now
                        emit(.ariaProgress(token, state.received, state.total > 0 ? state.total : -1, Int64(state.speed)))
                    }
                case 1:
                    jobs[token]?.paused = true
                    emit(.paused(token, nil))
                case 2:
                    jobs[token] = nil
                    do {
                        if let t = job.bt {
                            if t.metadata {
                                let root = Torrent.root(token)
                                let files = try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)
                                guard let file = files.first(where: { $0.pathExtension == "torrent" }) else { throw TorrentError.invalid }
                                let parsed = try Torrent.read(file)
                                let dest = root.appendingPathComponent("source.torrent")
                                if file.path != dest.path { try FileManager.default.moveItem(at:file,to:dest) }
                                emit(.metadata(token,parsed))
                            } else { emit(.torrentDone(token)) }
                            continue
                        }
                        let payload = directory(token).appendingPathComponent("payload")
                        try FileManager.default.moveItem(at: payload, to: Files.incoming(token))
                        clean(token)
                        emit(.ready(token, nil))
                    } catch { emit(.failed(token, error.localizedDescription, nil)) }
                default:
                    jobs[token] = nil
                    emit(.failed(token, "aria2 · " + String(state.error), nil))
                }
            }
            schedule()
        }
    }

    func suspend() { queue.async { [self] in stop(failed: false) } }

    func terminate() {
        queue.async { [self] in
            stop(failed: false)
            nagi_terminate()
        }
    }

    private func stop(failed: Bool) {
        let closeFailed = opened && nagi_close() != 0
        opened = false
        for (token, job) in jobs {
            if job.cancelling { clean(token) }
            else if failed || closeFailed { emit(.failed(token, "aria2.run / shutdown", nil)) }
            else { emit(.checkpoint(token)) }
        }
        jobs.removeAll()
        emit(.ariaStopped)
    }
}
