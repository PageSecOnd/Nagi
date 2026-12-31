import SwiftUI
import Network
import UserNotifications

@MainActor @Observable
final class Library {
    static let shared = Library()
    let traffic = Traffic()
    var network:String { !online ? "offline" : wifi ? "Wi-Fi" : cellular ? "cellular" : "other" }
    func rate(_ item:Download) -> Int64 {
        guard item.phase == .running, let m = item.telemetry.meter, ProcessInfo.processInfo.systemUptime-m.time < 4 else { return 0 }
        return Int64(exactly:m.rate.rounded()) ?? 0
    }
    func upload(_ item:Download) -> Int64 {
        item.phase.occupiesSlot ? item.telemetry.upstream : 0
    }
    func sample(_ item:Download) {
        guard active else { return }
        let c = item.telemetry.connections ?? snapshots[item.attempt].map { Int($0.connections) }
        item.telemetry.record(Point(down:rate(item),up:upload(item),connections:c,progress:item.fraction))
        if Date().timeIntervalSince(traffic.live.points.last?.date ?? .distantPast) >= 1 {
            let running = items.filter { $0.phase.occupiesSlot }
            traffic.live.record(Point(down:running.reduce(0){$0+rate($1)},up:running.reduce(0){$0+upload($1)},connections:nil,progress:nil))
        }
    }
    func reorder(_ rows:[Download],from:IndexSet,to:Int) {
        var changed = rows
        changed.move(fromOffsets:from,toOffset:to)
        let ids = Set(rows.map(\.id))
        var it = changed.makeIterator()
        items = items.map { ids.contains($0.id) ? it.next()! : $0 }
        for (i,item) in items.enumerated() { item.position = i }
        save()
        pump()
    }
    var policy = Policy.load() {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(policy),forKey:"p2p")
            networkChanged()
        }
    }
    private let monitor = NWPathMonitor()
    var cellular = false
    var constrained = false
    var online = true
    var wifi = false
    var snapshots = [UUID:Swarm]()
    var samples = [UUID:[Sample]]()
    private var held = Set<UUID>()
    var permitted: Bool { online && (!cellular || policy.cellular) && (!constrained || policy.constrained) }
    func inspect(_ id: UUID,_ enabled: Bool) {
        aria.inspect(id,enabled)
        if !enabled { snapshots[id] = nil }
    }
    func networkChanged() {
        guard !loading else { return }
        for item in items {
            if !permitted || (cellular && !policy.cellularSeed && item.phase == .seeding) {
                if item.phase == .running || item.phase == .seeding {
                    held.insert(item.id)
                    pause(item)
                }
            } else if active && held.contains(item.id) && item.phase == .paused && (!cellular || policy.cellularSeed || item.manifest == nil || item.received < item.total) {
                held.remove(item.id)
                item.requeue()
            }
        }
        pump()
    }
    private let engine = URLSessionDownloadEngine()
    private let aria = Aria2DownloadEngine()
    private var active = false
    private var suspending = false
    private var lease: UIBackgroundTaskIdentifier = .invalid
    var engineChoice = EngineChoice(rawValue: UserDefaults.standard.string(forKey: "engineChoice") ?? "") ?? .automatic {
        didSet { UserDefaults.standard.set(engineChoice.rawValue, forKey: "engineChoice") }
    }
    var options = AriaOptions.load() {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(options.validated), forKey: "ariaOptions")
            aria.configure(options, slots: limit)
        }
    }
    private var db: History?
    private(set) var items: [Download] = []
    private(set) var files: [URL] = []
    private(set) var meters: [UUID: Meter] = [:]
    private(set) var loading = true
    private(set) var startupError: String?
    var message: String?
    var backgroundCompletion: (() -> Void)?
    var limit = max(1, min(8, UserDefaults.standard.object(forKey: "limit") as? Int ?? 3)) {
        didSet {
            UserDefaults.standard.set(limit, forKey: "limit")
            aria.configure(options, slots: limit)
            pump()
        }
    }
    var notifications = UserDefaults.standard.bool(forKey: "notify") {
        didSet { UserDefaults.standard.set(notifications, forKey: "notify") }
    }

    private init() {
        engine.onEvent = { [weak self] in self?.handle($0) }
        aria.onEvent = { [weak self] in self?.handle($0) }
        aria.configure(options, slots: limit)
        active = UIApplication.shared.applicationState == .active
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                let previous = self.network
                self.cellular = path.usesInterfaceType(.cellular)
                self.wifi = path.usesInterfaceType(.wifi)
                self.online = path.status == .satisfied
                self.constrained = path.isConstrained
                if previous != self.network {
                    for item in self.items where item.phase.occupiesSlot {
                        item.log("network",self.network)
                        item.telemetry.series += 1
                    }
                }
                self.networkChanged()
            }
        }
        monitor.start(queue:DispatchQueue(label:"nagi.path"))
        Task { await restore() }
    }

    func foreground() {
        active = true
        networkChanged()
    }

    func terminate() {
        traffic.flush()
        active = false
        save()
        aria.terminate()
    }

    func expire(_ ids: Set<UUID>,cancel: Bool) {
        if cancel {
            for item in items where ids.contains(item.id) && item.phase.occupiesSlot { pause(item) }
        }
        save()
        if !active { background() }
    }

    func background() {
        traffic.flush()
        active = false
        UIApplication.shared.isIdleTimerDisabled = false
        save()
        let granted = items.contains { Continuation.shared.permits($0) }
        if granted {
            for item in items where item.engine == .aria2 && item.phase.occupiesSlot && !Continuation.shared.permits(item) {
                held.insert(item.id)
                pause(item)
            }
            return
        }
        guard !suspending else { return }
        suspending = true
        lease = UIApplication.shared.beginBackgroundTask(withName: "Save aria2 progress") { [weak self] in
            Task { @MainActor in self?.endLease() }
        }
        aria.suspend()
    }

    private func endLease() {
        guard lease != .invalid else { return }
        UIApplication.shared.endBackgroundTask(lease)
        lease = .invalid
    }

    private func backend(_ item: Download) -> any DownloadEngine {
        if item.engine == .aria2 { return aria }
        return engine
    }

    func restore() async {
        loading = true
        startupError = nil
        do {
            try Files.prepare()
            let history = try History()
            items = try history.load().sorted { ($0.position ?? Int.max) < ($1.position ?? Int.max) }
            db = history
            for item in items {
                if let data = item.responseData { item.telemetry.transactions = (try? JSONDecoder().decode([Transaction].self,from:data)) ?? [] }
                if let data = item.torrentData {
                    item.manifest = try JSONDecoder().decode(Torrent.self,from:data)
                }
            }
            let active = await engine.reconnect(Set(items.filter {
                $0.engine == .urlSession && $0.phase.occupiesSlot
            }.map(\.attempt)))
            for item in items where item.phase.occupiesSlot {
                if FileManager.default.fileExists(atPath: Files.incoming(item.attempt).path) {
                    finish(item, suggested: nil)
                } else if let path = item.relativePath,
                          FileManager.default.fileExists(atPath: URL.documentsDirectory.appending(path: path).path) {
                    complete(item)
                } else if active.contains(item.attempt) {
                    if item.phase == .pausing { engine.pause(item.attempt) }
                } else {
                    item.phase = item.phase == .pausing ? .paused : .queued
                }
            }
            refresh()
            loading = false
            pump()
        } catch {
            startupError = error.localizedDescription
            loading = false
            drain()
        }
    }

    @discardableResult func save() -> Bool {
        guard let db else { return false }
        do { try db.context.save(); return true }
        catch { message = error.localizedDescription; return false }
    }

    func importTorrent(_ url: URL) async throws -> Download {
        guard let db else { throw CocoaError(.fileWriteUnknown) }
        let token = UUID()
        let t = try await Task.detached {
            let scope = url.startAccessingSecurityScopedResource()
            defer { if scope { url.stopAccessingSecurityScopedResource() } }
            let root = Torrent.root(token)
            let local = root.appendingPathComponent("source.torrent")
            let attrs = try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard attrs.isRegularFile == true, attrs.isSymbolicLink != true,
                  (attrs.fileSize ?? 0) <= 16_777_216 else { throw TorrentError.invalid }
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
            do {
                try FileManager.default.copyItem(at:url,to:local)
                return try Torrent.read(local)
            } catch {
                try? FileManager.default.removeItem(at:root)
                throw error
            }
        }.value
        let item = Download(URL(string:"nagi-torrent://local")!,engine:.aria2)
        item.attempt = token
        item.name = t.name
        item.record(t)
        item.phase = .choosing
        db.context.insert(item)
        do { try db.context.save() }
        catch {
            db.context.delete(item)
            try? FileManager.default.removeItem(at:Torrent.root(token))
            throw error
        }
        items.append(item)
        return item
    }

    func choose(_ item: Download, _ torrent: Torrent) {
        guard !torrent.chosen.isEmpty, item.phase == .choosing else { return }
        item.record(torrent)
        item.phase = .queued
        Continuation.shared.request(item)
        pump()
    }

    func add(_ url: URL, choice: EngineChoice, settings:AriaOptions? = nil) {
        let magnet = url.scheme == "magnet"
        let remote = !magnet && url.pathExtension.lowercased() == "torrent"
        let item = Download(url, engine: magnet || remote ? .aria2 : choice.resolved(foreground: active))
        if item.engine == .aria2 && !magnet && !remote { item.configuration = try? JSONEncoder().encode((settings ?? options).validated) }
        if magnet || remote {
            item.name = magnet ? "Magnet" : item.name
            item.record(Torrent(name:item.name))
        }
        db?.context.insert(item)
        items.append(item)
        Continuation.shared.request(item)
        pump()
    }

    private func pump() {
        guard !loading, startupError == nil, save() else { return }
        defer {
            Continuation.shared.refresh(self,force:true)
            if !active && !suspending && items.contains(where:{ $0.engine == .aria2 && $0.phase.occupiesSlot && !Continuation.shared.permits($0) }) { background() }
            UIApplication.shared.isIdleTimerDisabled = active && policy.awake && items.contains { $0.phase.occupiesSlot } }
        guard permitted else { return }
        // Publishing a recovered file does not occupy a network slot.
        for item in items where item.phase == .queued {
            if FileManager.default.fileExists(atPath: Files.incoming(item.attempt).path) {
                finish(item, suggested: nil)
            }
        }
        for item in Scheduler.next(items, limit: limit, allowAria: active && !suspending, btLimit: policy.concurrent) {
            if item.engine == .urlSession {
                item.attempt = UUID()
                item.telemetry.certificate = [:]
                item.telemetry.transactions = []
                item.responseData = nil
            }
            item.phase = .running
            if !save() { item.phase = .queued; return }
            meters[item.id] = Meter(bytes: item.received, time: ProcessInfo.processInfo.systemUptime)
            item.telemetry.meter = meters[item.id]
            do {
                if let t = item.manifest, !t.metadata || item.source.scheme == "magnet" {
                    aria.startBT(item.attempt,item.source,t)
                } else if item.engine == .aria2 && item.manifest == nil {
                    if item.configuration == nil { item.configuration = try? JSONEncoder().encode(options.validated) }
                    aria.startHTTP(item.attempt,item.source,item.settings ?? options)
                } else {
                    try backend(item).start(item.attempt, source: item.source, resumeData: item.resumeData)
                }
                item.resumeData = nil
            } catch {
                item.phase = .failed
                item.issue = error.localizedDescription
            }
        }
        save()
    }

    func pause(_ item: Download) {
        if item.phase == .queued { item.phase = .paused }
        else if item.phase == .running || item.phase == .seeding {
            item.phase = .pausing
            save()
            backend(item).pause(item.attempt)
        }
        save()
    }

    func retry(_ item: Download) { item.requeue(); Continuation.shared.request(item); pump() }

    func cancel(_ item: Download) {
        guard item.phase != .completed else { return }
        held.remove(item.id)
        snapshots[item.attempt] = nil
        samples[item.attempt] = nil
        item.phase = .cancelled
        item.resumeData = nil
        item.issue = nil
        backend(item).cancel(item.attempt)
        try? FileManager.default.removeItem(at: Files.incoming(item.attempt))
        if item.manifest == nil { item.attempt = UUID() }
        meters[item.id] = nil
        pump()
    }

    func forget(_ item: Download) {
        if item.manifest != nil && item.phase == .completed {
            let folder = Torrent.storage(item.attempt)
            if FileManager.default.fileExists(atPath:folder.path) {
                do {
                    try FileManager.default.moveItem(at:folder,to:Files.available(item.name))
                    try FileManager.default.removeItem(at:Torrent.root(item.attempt))
                } catch { message = error.localizedDescription; return }
            }
        }
        if item.phase != .completed { cancel(item) }
        snapshots[item.attempt] = nil
        samples[item.attempt] = nil
        items.removeAll { $0.id == item.id }
        db?.context.delete(item)
        save()
    }

    private func current(_ token: UUID) -> Download? {
        items.first { $0.attempt == token && $0.phase.occupiesSlot }
    }

    private func handle(_ event: EngineEvent) {
        defer { Continuation.shared.refresh(self) }
        switch event {
        case let .certificate(id,details):
            current(id)?.telemetry.certificate = details
            return
        case let .metrics(id,transactions):
            guard let item = items.first(where:{$0.attempt == id}) else { return }
            item.telemetry.transactions = transactions
            item.responseData = try? JSONEncoder().encode(transactions)
            if let t = transactions.last { item.log("HTTP",t.status) }
            save()
            return
        case let .traffic(id,n):
            if let item = current(id) { traffic.add(item,n,0,network) }
            return
        case let .newGroup(id):
            if let item = current(id) {
                item.telemetry.previous = Volume()
                item.telemetry.upstream = 0
                item.telemetry.stream = nil
                item.savedMap = nil
                item.telemetry.transactions = []
                item.responseData = nil
            }
            return
        case let .stream(id,s,count):
            guard let item = current(id) else { return }
            if s.incoming >= 0 {
                let previous = item.telemetry.previous
                traffic.add(item,Volume.delta(s.incoming,previous.down),Volume.delta(s.outgoing,previous.up),network)
                item.telemetry.previous = Volume(down:s.incoming,up:s.outgoing)
            }
            if item.manifest == nil { item.update(s,count) }
            else { item.telemetry.connections = count }
            return
        case let .swarm(id,snap):
            guard let item = current(id) else { return }
            if snap.state == 1 && snapshots[id]?.state != 1 { item.log("checking") }
            snapshots[id] = snap
            item.telemetry.upstream = snap.up
            item.telemetry.checking = snap.state == 1
            sample(item)
            let rate = Int64(meters[item.id]?.rate ?? 0)
            samples[id,default:[]].append(Sample(down:rate,up:snap.up,connections:snap.connections))
            if samples[id]!.count > 2400 { samples[id]?.removeFirst(120) }
            if snap.state == 2 && item.phase == .running && item.manifest?.metadata == false {
                item.phase = .seeding
                networkChanged()
            }
            return
        case let .metadata(id,t):
            guard let item = current(id) else { return }
            item.name = t.name
            item.record(t)
            item.received = 0
            item.total = t.total
            item.phase = .choosing
            meters[item.id] = nil
        case let .torrentDone(id):
            guard let item = current(id) else { return }
            if let t = item.manifest {
                let chosen = Set(t.chosen)
                item.total = t.files.filter { chosen.contains($0.id) }.reduce(0) { $0 + $1.size }
            }
            item.received = item.total
            complete(item)
        case let .ariaProgress(id, count, total, speed):
            guard let item = current(id) else { return }
            if item.manifest?.metadata == true {
                if item.source.scheme != "magnet" && max(count,total) > 16_777_216 {
                    aria.cancel(id)
                    item.phase = .failed
                    item.issue = tr("badTorrent")
                    pump()
                }
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            meters[item.id] = Meter(bytes: count, time: now, rate: Double(max(0, speed)))
            item.received = count
            item.total = total
            item.telemetry.meter = meters[item.id]
            sample(item)
            if now - lastFlush > 3 { save(); lastFlush = now }
            return
        case let .checkpoint(id):
            guard let item = current(id) else { return }
            item.phase = item.phase == .pausing ? .paused : .queued
            meters[item.id] = nil
        case .ariaStopped:
            suspending = false
            save()
            endLease()
        case let .ariaError(reason):
            message = reason
            return
        case let .pauseRejected(id):
            guard let item = current(id) else { return }
            item.phase = .running
            message = tr("pauseFailed")
        case let .progress(id, count, total):
            guard let item = current(id) else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let previous = meters[item.id]?.time ?? 0
            if now - previous < 0.5 && count != total && count >= item.received { return }
            meters[item.id, default: Meter(bytes: item.received, time: now)].sample(count, at: now)
            item.received = count
            item.total = total
            item.telemetry.meter = meters[item.id]
            sample(item)
            if now - lastFlush > 3 { save(); lastFlush = now }
            return
        case let .ready(id, name):
            guard let item = current(id) else {
                try? FileManager.default.removeItem(at: Files.incoming(id))
                return
            }
            finish(item, suggested: name)
        case let .failed(id, reason, resume):
            guard let item = current(id) else { return }
            if UserDefaults.standard.bool(forKey:"failureNotify") {
                let note = UNMutableNotificationContent()
                note.title = tr("failed")
                note.body = "Nagi"
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:id.uuidString,content:note,trigger:nil),withCompletionHandler:nil)
            }
            item.issue = reason
            item.log("error",reason.hasPrefix("aria2") || reason.hasPrefix("HTTP ") || reason.hasPrefix("URLSession ") ? String(reason.prefix(while: { $0 != "·" }).prefix(40)) : "—")
            item.resumeData = resume
            item.phase = .failed
            meters[item.id] = nil
        case let .paused(id, data):
            guard let item = current(id) else { return }
            item.resumeData = data
            item.phase = .paused
            meters[item.id] = nil
            if held.contains(item.id) { networkChanged() }
        case .drained:
            save()
            drain()
            return
        }
        pump()
    }

    private var lastFlush = 0.0

    private func drain() {
        let handler = backgroundCompletion
        backgroundCompletion = nil
        handler?()
    }

    private func finish(_ item: Download, suggested: String?) {
        let staged = Files.incoming(item.attempt)
        if item.manifest?.metadata == true {
            let id = item.attempt
            Task {
                do {
                    let t = try await Task.detached {
                        let value = try Torrent.read(staged)
                        let root = Torrent.root(id)
                        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
                        try FileManager.default.moveItem(at:staged,to:root.appendingPathComponent("source.torrent"))
                        return value
                    }.value
                    handle(.metadata(id,t))
                } catch {
                    try? FileManager.default.removeItem(at:staged)
                    handle(.failed(id,error.localizedDescription,nil))
                }
            }
            return
        }
        item.log("save")
        let target = Files.available(suggested ?? item.name)
        item.name = target.lastPathComponent
        item.relativePath = "Downloads/" + item.name
        item.received = Files.size(staged)
        item.total = item.received
        guard save() else {
            item.phase = .failed
            item.relativePath = nil
            item.issue = message
            return
        }
        do {
            try FileManager.default.moveItem(at: staged, to: target)
            complete(item)
            refresh()
        } catch {
            item.relativePath = nil
            item.issue = error.localizedDescription
            item.phase = .failed
        }
        save()
    }

    private func complete(_ item: Download) {
        traffic.flush()
        item.finished = Date()
        item.phase = .completed
        item.resumeData = nil
        meters[item.id] = nil
        if notifications {
            let content = UNMutableNotificationContent()
            content.title = tr("downloaded")
            content.body = item.name
            content.sound = .default
            let request = UNNotificationRequest(identifier: item.id.uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
        }
    }

    func allowNotifications() async {
        do {
            notifications = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            if !notifications { message = tr("denied") }
        } catch { message = error.localizedDescription }
    }

    private var scan:Task<Void,Never>?
    func refresh() {
        scan?.cancel()
        let paths = items.compactMap { $0.phase == .completed ? $0.relativePath : nil }
        scan = Task {
            do {
                let result = try await Task.detached(priority:.utility) {
                    let files = try Files.list()
                    let missing = Set(paths.filter { !FileManager.default.fileExists(atPath:URL.documentsDirectory.appending(path:$0).path) })
                    return (files,missing)
                }.value
                guard !Task.isCancelled else { return }
                files = result.0
                for item in items where item.phase == .completed {
                    if let path = item.relativePath,result.1.contains(path) { item.relativePath = nil }
                }
                save()
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }

    func relocate(_ file:URL,into folder:URL,name:String) throws {
        let root = Files.directory.resolvingSymlinksInPath().standardizedFileURL.path
        let fm = FileManager.default
        let old = file.standardizedFileURL.path
        let parent = folder.resolvingSymlinksInPath().standardizedFileURL.path
        guard file.resolvingSymlinksInPath().path.hasPrefix(root+"/"),
              parent == root || parent.hasPrefix(root+"/"), parent != old, !parent.hasPrefix(old+"/")
        else { throw CocoaError(.fileWriteNoPermission) }
        if old == folder.appendingPathComponent(Files.clean(name)).path { return }
        let target = Files.available(name,in:folder)
        try fm.moveItem(at:file,to:target)
        for item in items where item.phase == .completed {
            guard let path = item.local?.standardizedFileURL.path, path == old || path.hasPrefix(old+"/") else { continue }
            item.relativePath = "Downloads/" + String(target.path.dropFirst(Files.directory.path.count+1)) + String(path.dropFirst(old.count))
            if path == old { item.name = target.lastPathComponent }
        }
        save()
        refresh()
    }
    func rename(_ file:URL,to name:String) {
        do { try relocate(file,into:file.deletingLastPathComponent(),name:name) }
        catch { message = error.localizedDescription }
    }

    func deleteFile(_ file: URL) {
        do { guard file.resolvingSymlinksInPath().path.hasPrefix(Files.directory.resolvingSymlinksInPath().path+"/") else { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.removeItem(at:file)
            refresh() }
        catch { message = error.localizedDescription }
    }
}
