import SwiftUI
import UserNotifications

@MainActor @Observable
final class Library {
    static let shared = Library()
    private let engine = URLSessionDownloadEngine()
    private var db: History?
    private(set) var items: [Download] = []
    private(set) var files: [URL] = []
    private(set) var meters: [UUID: Meter] = [:]
    private(set) var loading = true
    private(set) var startupError: String?
    var message: String?
    var backgroundCompletion: (() -> Void)?
    var limit = max(1, min(8, UserDefaults.standard.object(forKey: "limit") as? Int ?? 3)) {
        didSet { UserDefaults.standard.set(limit, forKey: "limit"); pump() }
    }
    var notifications = UserDefaults.standard.bool(forKey: "notify") {
        didSet { UserDefaults.standard.set(notifications, forKey: "notify") }
    }

    private init() {
        engine.onEvent = { [weak self] in self?.handle($0) }
        Task { await restore() }
    }

    func restore() async {
        loading = true
        startupError = nil
        do {
            try Files.prepare()
            let history = try History()
            items = try history.load()
            db = history
            let active = await engine.reconnect(Set(items.filter { $0.phase.occupiesSlot }.map(\.attempt)))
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

    func add(_ url: URL) {
        let item = Download(url)
        db?.context.insert(item)
        items.append(item)
        pump()
    }

    private func pump() {
        guard !loading, startupError == nil, save() else { return }
        // Publishing a recovered file does not occupy a network slot.
        for item in items where item.phase == .queued {
            if FileManager.default.fileExists(atPath: Files.incoming(item.attempt).path) {
                finish(item, suggested: nil)
            }
        }
        for item in Scheduler.next(items, limit: limit) {
            item.attempt = UUID()
            item.phase = .running
            if !save() { item.phase = .queued; return }
            meters[item.id] = Meter(bytes: item.received, time: ProcessInfo.processInfo.systemUptime)
            do {
                try engine.start(item.attempt, source: item.source, resumeData: item.resumeData)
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
        else if item.phase == .running {
            item.phase = .pausing
            save()
            engine.pause(item.attempt)
        }
        save()
    }

    func retry(_ item: Download) { item.requeue(); pump() }

    func cancel(_ item: Download) {
        guard item.phase != .completed else { return }
        item.phase = .cancelled
        item.resumeData = nil
        item.issue = nil
        engine.cancel(item.attempt)
        try? FileManager.default.removeItem(at: Files.incoming(item.attempt))
        meters[item.id] = nil
        pump()
    }

    func forget(_ item: Download) {
        if item.phase != .completed { cancel(item) }
        items.removeAll { $0.id == item.id }
        db?.context.delete(item)
        save()
    }

    private func current(_ token: UUID) -> Download? {
        items.first { $0.attempt == token && $0.phase.occupiesSlot }
    }

    private func handle(_ event: EngineEvent) {
        switch event {
        case .directoryReady:
            return // Background URLSession only produces individual files.
        case let .progress(id, count, total):
            guard let item = current(id) else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let previous = meters[item.id]?.time ?? 0
            if now - previous < 0.5 && count != total && count >= item.received { return }
            meters[item.id, default: Meter(bytes: item.received, time: now)].sample(count, at: now)
            item.received = count
            item.total = total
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
            item.issue = reason
            item.resumeData = resume
            item.phase = .failed
            meters[item.id] = nil
        case let .paused(id, data):
            guard let item = current(id) else { return }
            item.resumeData = data
            item.phase = .paused
            meters[item.id] = nil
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

    func refresh() {
        do {
            files = try Files.list()
            let paths = Set(files.map { "Downloads/" + $0.lastPathComponent })
            for item in items where item.phase == .completed {
                if let path = item.relativePath, !paths.contains(path) { item.relativePath = nil }
            }
            save()
        } catch { message = error.localizedDescription }
    }

    func rename(_ file: URL, to name: String) {
        do {
            let clean = Files.clean(name)
            guard file.lastPathComponent != clean else { return }
            let target = Files.available(clean)
            try FileManager.default.moveItem(at: file, to: target)
            for item in items where item.relativePath == "Downloads/" + file.lastPathComponent {
                item.name = target.lastPathComponent
                item.relativePath = "Downloads/" + item.name
            }
            refresh()
        } catch { message = error.localizedDescription }
    }

    func deleteFile(_ file: URL) {
        do { try FileManager.default.removeItem(at: file); refresh() }
        catch { message = error.localizedDescription }
    }
}
