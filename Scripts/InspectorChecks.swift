import Foundation
import SwiftData

enum Legacy {
    @Model final class Download {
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
    var torrentData: Data?
    var engineRaw:String?
    var issue:String?
    @Attribute(.externalStorage) var resumeData:Data?
    init(_ identity:UUID) {
        id = identity
        attempt = UUID()
        name = "original.bin"
        source = URL(string:"https://example.org/file")!
        created = .now
        total = 91
        received = 19
        state = "paused"
        resumeData = Data([0,1,2])
        torrentData = Data([9,8])
    }
    }
}

@main struct InspectorChecks {
    @MainActor static func main() throws {
        let map = PieceMap(33,4,9,[0x81,0xff])!
        precondition(map.done == 3 && map.complete(7) && !map.complete(1))
        precondition(map.span(8) == 32..<33 && map.index(32) == 8 && map.index(33) == nil)
        precondition(map.completed(0..<9) == 3 && map.completed(2..<8) == 1)
        precondition(PieceMap(-1,1,1,[0]) == nil && PieceMap(5,1,5,[]) == nil)
        let large = PieceMap(Int64.max,Int64.max-1,2,[0x80])!
        precondition(large.span(1)?.upperBound == Int64.max)
        precondition(Metrics.eta(1,-1,1) == nil && Metrics.eta(2,11,4) == 3)
        var meter = Meter(bytes:0,time:0)
        meter.sample(1024,at:2)
        precondition(meter.rate == 512)
        for key in ["Set-Cookie","Cookie","Authorization","X-API-Key","Proxy-Authorization"] {
            precondition(Privacy.header(key,"abc") != "abc" && !Privacy.allowed(key+": abc"))
        }
        precondition(!Privacy.allowed("Referer: https://example.org/private?token=a"))
        precondition(Privacy.origin(URL(string:"https://example.org/secret?sig=abc")) == "https://example.org")
        var v = Volume()
        v.add(Volume.delta(10,5),1)
        v.add(Volume.delta(10,10),0)
        v.add(Volume.delta(1,10),0)
        precondition(v.down == 5 && v.up == 1)
        let dir = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let config = ModelConfiguration(url:dir.appending(path:"legacy.store"))
        let id = UUID()
        try autoreleasepool {
            let db = try ModelContainer(for:Legacy.Download.self,configurations:config)
            db.mainContext.insert(Legacy.Download(id))
            try db.mainContext.save()
        }
        let upgraded = try ModelContainer(for:Download.self,configurations:config)
        let item = try upgraded.mainContext.fetch(FetchDescriptor<Download>()).first!
        precondition(item.id == id && item.engine == .urlSession && item.position == nil && item.received == 19)
        precondition(item.resumeData == Data([0,1,2]) && item.torrentData == Data([9,8]))
        item.phase = .queued
        precondition(item.events.last?.kind == "queued")
        print("Inspector and migration checks passed")
    }
}
