import BackgroundTasks
import ActivityKit
import UIKit

@MainActor
final class Continuation {
    static let shared = Continuation()
    let key = (Bundle.main.bundleIdentifier ?? "com.nonishiki.nagi") + ".download.batch"
    var registered = false
    private var task: BGContinuedProcessingTask?
    private var pending = false
    private var last = Date.distantPast
    private var success = true
    private var userIDs = Set<UUID>()
    #if NAGI_ENABLE_LIVE_ACTIVITY
    // Pass only value snapshots across isolation. Acquire Activity on the executor
    // performing its asynchronous operation instead of sending a UIKit-owned reference.
    private nonisolated static func publish(_ id: String, _ state: NagiAttributes.ContentState? = nil, end: Bool) async {
        guard let activity = Activity<NagiAttributes>.activities.first(where: { $0.id == id }) else { return }
        let content = state.map { ActivityContent(state:$0,staleDate:Date().addingTimeInterval(60)) }
        if end { await activity.end(content,dismissalPolicy:.immediate) }
        else if let content { await activity.update(content) }
    }
    #endif
    private var defaults: UserDefaults { .standard }
    var allowed: Bool {
        defaults.bool(forKey:"continued") && (!ProcessInfo.processInfo.isLowPowerModeEnabled || defaults.bool(forKey:"lowPower"))
    }
    func register() {
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier:key,using:.main) { raw in
            MainActor.assumeIsolated {
                guard let job = raw as? BGContinuedProcessingTask else { raw.setTaskCompleted(success:false); return }
                Continuation.shared.accept(job)
            }
        }
        #if NAGI_ENABLE_LIVE_ACTIVITY
        for id in Activity<NagiAttributes>.activities.map(\.id) { Task { await Self.publish(id,end:true) } }
        #endif
    }
    func request(_ item: Download) {
        guard item.engine == .aria2, item.manifest?.metadata != true,
              registered, allowed, UIApplication.shared.applicationState == .active else { return }
        userIDs.insert(item.id)
        guard !pending, task == nil else { return }
        success = true
        let req = BGContinuedProcessingTaskRequest(identifier:key,title:"Nagi",subtitle:tr("running"))
        req.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(req)
            pending = true
        } catch { pending = false; userIDs.removeAll() }
    }
    private func accept(_ job: BGContinuedProcessingTask) {
        guard pending, allowed else { job.setTaskCompleted(success:false); pending = false; return }
        pending = false
        task = job
        job.expirationHandler = {
            Task { @MainActor in Continuation.shared.expire() }
        }
        refresh(Library.shared,force:true)
    }
    func permits(_ item: Download) -> Bool {
        task != nil && allowed && userIDs.contains(item.id) && item.phase == .running
    }
    func expire() {
        guard let job = task else { return }
        let cancelled = job.progress.isCancelled
        let ids = userIDs
        finish(false)
        Library.shared.expire(ids,cancel:cancelled)
    }
    private func finish(_ ok: Bool) {
        if pending { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier:key) }
        pending = false
        let job = task
        task = nil
        userIDs.removeAll()
        job?.expirationHandler = nil
        job?.setTaskCompleted(success:ok)
    }
    func refresh(_ lib: Library,force: Bool = false) {
        if !force && Date().timeIntervalSince(last) < 4 { return }
        last = Date()
        let batch = lib.items.filter { userIDs.contains($0.id) }
        if batch.contains(where:{ $0.phase == .failed || $0.phase == .cancelled }) { success = false }
        if task?.progress.isCancelled == true { expire(); return }
        if (pending || task != nil) && (!allowed || !batch.contains(where:{ $0.phase == .running || $0.phase == .queued })) {
            finish(success && !batch.contains { $0.phase == .paused || $0.phase == .pausing })
        }
        if let job = task {
            let total = batch.reduce(0.0) { $0 + Double(max(0,$1.total)) }
            let done = batch.reduce(0.0) { $0 + Double($1.received) }
            let known = batch.allSatisfy { $0.total > 0 }
            job.progress.totalUnitCount = known ? 10000 : -1
            job.progress.completedUnitCount = known && total > 0 ? Int64(min(10000,10000*done/total)) : 0
        }
        #if NAGI_ENABLE_LIVE_ACTIVITY
        let active = lib.items.filter { $0.phase == .running || $0.phase == .seeding }
        let paused = active.isEmpty ? lib.items.filter { $0.phase == .paused } : []
        let rows = active.isEmpty ? paused : active
        let old = Activity<NagiAttributes>.activities.first?.id
        let show = task == nil && !pending && defaults.bool(forKey:"live") && ActivityAuthorizationInfo().areActivitiesEnabled
        guard show, let first = rows.first else {
            if let old { Task { await Self.publish(old,end:true) } }
            return
        }
        let rate = rows.reduce(0.0) { $0 + Double(lib.rate($1)) }
        var status = tr(first.state)
        if !lib.permitted { status = tr("等待网络") }
        else if first.phase == .running && first.manifest?.metadata == true { status = tr("resolving") }
        else if lib.snapshots[first.attempt]?.state == 1 { status = tr("checking") }
        let total = rows.allSatisfy { $0.total > 0 } ? rows.reduce(Int64(0)) { $0 + min(Int64.max-$0,$1.total) } : -1
        let done = rows.reduce(Int64(0)) { $0 + min(Int64.max-$0,max(0,$1.received)) }
        let state = NagiAttributes.ContentState(name:defaults.bool(forKey:"showName") ? first.name : "Nagi",
            count:rows.count,progress:total > 0 ? min(1,Double(done)/Double(total)) : nil,
            rate:Metrics.size(Int64(rate)) + "/s",sizes:Metrics.size(done) + " / " + Metrics.size(total),
            eta:Metrics.duration(Metrics.eta(done,total,rate)),status:status,island:defaults.bool(forKey:"island"),
            taskID:rows.count == 1 ? first.id.uuidString : nil,paused:first.phase == .paused)
        let content = ActivityContent(state:state,staleDate:Date().addingTimeInterval(60))
        if let old { Task { await Self.publish(old,state,end:false) } }
        else if !active.isEmpty && UIApplication.shared.applicationState == .active {
            do { _ = try Activity.request(attributes:NagiAttributes(),content:content,pushType:nil) }
            catch { lib.message = error.localizedDescription }
        }
        #endif
    }
}
