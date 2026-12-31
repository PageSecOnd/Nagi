import Foundation
import Observation

struct Entry:Codable,Identifiable {
    var id = UUID()
    var date = Date()
    let kind:String
    var detail = ""
}
struct Point:Identifiable {
    var date = Date()
    var id:Date { date }
    let down,up:Int64
    let connections:Int?
    let progress:Double?
    var series = 0
}
@Observable final class Telemetry {
    var meter:Meter?
    var upstream:Int64 = 0
    var checking = false
    var stream:StreamSnapshot?
    var connections:Int?
    var certificate = [String:String]()
    var transactions:[Transaction] = []
    var points = [Point]()
    var peak:Int64 = 0
    var mean:Double = 0
    var samples = 0
    var series = 0
    var previous = Volume()
    func record(_ point:Point) {
        if let last = points.last {
            let gap = point.date.timeIntervalSince(last.date)
            if gap < 1 { return }
            if gap > 4 { series += 1 }
        }
        var p = point
        p.series = series
        peak = max(peak,p.down)
        samples += 1
        mean += (Double(p.down)-mean)/Double(samples)
        points.append(p)
        if points.count > 3600 { points.removeFirst(120) }
    }
}
struct Ledger:Codable {
    var since = Date()
    var days = [Date:Volume]()
    var groups = [String:Volume]()
}
@MainActor @Observable final class Traffic {
    var ledger = UserDefaults.standard.data(forKey:"traffic06").flatMap { try? JSONDecoder().decode(Ledger.self,from:$0) } ?? Ledger()
    var session = Volume()
    var live = Telemetry()
    private var last = Date.distantPast
    func add(_ item:Download,_ down:Int64,_ up:Int64,_ network:String) {
        guard down > 0 || up > 0 else { return }
        session.add(down,up)
        ledger.days[Calendar.current.startOfDay(for:.now),default:Volume()].add(down,up)
        for group in [item.engine.title,item.category,network] { ledger.groups[group,default:Volume()].add(down,up) }
        if Date().timeIntervalSince(last)>15 { flush() }
    }
    func flush() {
        last = Date()
        UserDefaults.standard.set(try? JSONEncoder().encode(ledger),forKey:"traffic06")
    }
}
extension Download {
    var fraction:Double? { total > 0 ? min(1,max(0,Double(received)/Double(total))) : nil }
    var local:URL? { relativePath.map { URL.documentsDirectory.appending(path:$0) } }
    var events:[Entry] { journal.flatMap { try? JSONDecoder().decode([Entry].self,from:$0) } ?? [] }
    func log(_ kind:String,_ detail:String = "") {
        var history = events
        history.append(Entry(kind:kind,detail:detail))
        journal = try? JSONEncoder().encode(history.suffix(120))
    }
    var settings:AriaOptions? { configuration.flatMap { try? JSONDecoder().decode(AriaOptions.self,from:$0) } }
    func update(_ value:StreamSnapshot,_ count:Int) {
        var s = value
        let trace = telemetry
        if let old = trace.stream {
            if s.bitmap == nil && !old.parts.isEmpty { s.bitmap = old.bitmap }
            let delta = s.time-old.time
            for i in s.parts.indices {
                if let p = old.parts.first(where:{$0.id == s.parts[i].id}), delta > 0.1 {
                    s.parts[i].speed = Int64(exactly:(Double(max(0,s.parts[i].written-p.written))/delta).rounded())
                }
            }
        }
        if count > 0 && (trace.connections ?? 0) == 0 { log("activeConnections",String(count)) }
        if s.ranges > 0 && (trace.stream?.ranges ?? 0) <= 0 { log("Range",String(s.ranges)) }
        if s.parts.count > 1 && (trace.stream?.parts.count ?? 0) < 2 { log("segments",String(s.parts.count)) }
        if !s.transactions.isEmpty {
            if trace.transactions.isEmpty { log("HTTP",s.transactions[0].status) }
            if let retry = Int(s.transactions.last?.fields["Try"] ?? ""), retry > (Int(trace.transactions.last?.fields["Try"] ?? "0") ?? 0) {
                log("retry",String(retry))
            }
            for i in s.transactions.indices where i < trace.transactions.count {
                let old = trace.transactions[i]
                if old.command == s.transactions[i].command && old.host == s.transactions[i].host {
                    s.transactions[i].id = old.id
                }
            }
            trace.transactions = s.transactions
        }
        trace.stream = s
        trace.connections = count
    }
}
