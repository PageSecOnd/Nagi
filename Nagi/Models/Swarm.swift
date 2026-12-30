import Foundation

struct Policy: Codable, Sendable {
    var trackers = [String]()
    var dht4 = true, dht6 = true, pex = true
    var peers = 60, concurrent = 2, minutes = 30, ratio = 1
    var seed = "stop"
    var cellular = true, cellularSeed = false, constrained = false, awake = false
    var mask = false
    static let seeds = ["stop","ratio","time","continuous"]
    static func load() -> Self {
        (try? JSONDecoder().decode(Self.self,from:UserDefaults.standard.data(forKey:"p2p") ?? Data())) ?? Self()
    }
    static func parse(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator:\.isWhitespace).map(String.init).filter { Torrent.tracker($0) && seen.insert($0).inserted }
    }
}

enum Geo {
    static func path(_ type: String) -> URL { URL.applicationSupportDirectory.appendingPathComponent("dbip-" + type + ".sqlite") }
    static func lookup(_ ip: String) -> [String] {
        ["country","asn","city"].map { type in
            guard let p = nagi_geo_lookup(path(type).path,ip) else { return "" }
            defer { free(p) }
            return String(cString:p)
        }
    }
    static func install(_ type: String, url: URL) async throws {
        try await Task.detached(priority:.utility) {
            let scope = url.startAccessingSecurityScopedResource()
            defer { if scope { url.stopAccessingSecurityScopedResource() } }
            let source: URL
            if url.isFileURL { source = url }
            else {
                let (tmp,response) = try await URLSession.shared.download(from:url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                source = tmp
            }
            defer { if !url.isFileURL { try? FileManager.default.removeItem(at:source) } }
            let target = path(type)
            let tmp = target.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at:tmp) }
            guard nagi_geo_build(source.path,tmp.path) > 0 else { throw URLError(.cannotParseResponse) }
            if FileManager.default.fileExists(atPath:target.path) {
                _ = try FileManager.default.replaceItemAt(target,withItemAt:tmp)
            } else { try FileManager.default.moveItem(at:tmp,to:target) }
            UserDefaults.standard.set(Date().timeIntervalSince1970,forKey:"geoEpoch")
        }.value
    }
}
func unhex(_ s: String) -> [UInt8] {
    let digits = Array(s.utf8)
    func n(_ a: UInt8) -> UInt8 { a <= 57 ? a &- 48 : (a | 32) &- 87 }
    return stride(from:0,to:digits.count-1,by:2).map { (n(digits[$0]) << 4) | n(digits[$0+1]) }
}
struct PeerInfo: Identifiable, Sendable {
    let ip, port, raw, flags: String
    let down, up, received, sent, completed: Int64
    let seed, incoming: Bool
    let bits: [UInt8]
    let geo: [String]
    var endpoint: String { (ip.contains(":") ? "[\(ip)]" : ip) + ":" + port }
    var id: String { endpoint + raw }
    var country: String {
        let code = geo[0].isEmpty ? String(geo[2].split(separator:",").dropFirst().first ?? "") : geo[0]
        guard code.count == 2, code != "ZZ", code.utf8.allSatisfy({ (65...90).contains($0) }) else { return tr("unknown") }
        let flag = code.unicodeScalars.compactMap { UnicodeScalar($0.value+127397) }.map(String.init).joined()
        return flag + " " + (Locale.current.localizedString(forRegionCode:code) ?? code)
    }
    var client: String {
        let data = unhex(raw)
        guard data.count >= 8, data[0] == 45, data[7] == 45 else { return "Unknown" }
        let names = ["qB":"qBittorrent","TR":"Transmission","UT":"µTorrent","BT":"BitTorrent","DE":"Deluge","A2":"aria2","LT":"libtorrent","lt":"libTorrent","BI":"BiglyBT","AZ":"Vuze","BC":"BitComet","XL":"Xunlei","WW":"WebTorrent","WT":"BitLet","FX":"Freebox"]
        let code = String(decoding:data[1...2],as:UTF8.self)
        guard let name = names[code] else { return "Unknown" }
        return name + " · " + String(decoding:data[3...6],as:UTF8.self)
    }
    init(_ a: [String], geo: [String]) {
        self.geo = geo
        ip = a[1]; port = a[2]; raw = a[3]
        down = Int64(a[4])!; up = Int64(a[5])!; received = Int64(a[6])!; sent = Int64(a[7])!
        completed = Int64(a[8])!; seed = a[9]=="1"; incoming = a[10]=="1"; flags = a[11]; bits = unhex(a[12])
    }
}
struct Sample: Sendable {
    var date = Date()
    let down, up, connections: Int64
}
struct Swarm: Sendable {
    let stamp = Date()
    var state = 0, dht = -1, dht6 = -1, port = 0
    var sent: Int64 = 0, up: Int64 = 0, connections: Int64 = 0
    var peers = [PeerInfo]()
    var inflight = Set<Int>()
    var bits = [UInt8]()
    var files = [Int:Int64]()
    var trackers = [String:[Int]]()
    init(_ s: String, cache: inout [String:[String]]) {
        for line in s.split(separator:"\n") {
            let a = line.split(separator:"\t",omittingEmptySubsequences:false).map(String.init)
            switch a[0] {
            case "S": sent = Int64(a[1])!; up = Int64(a[2])!; connections = Int64(a[3])!
            case "P":
                if cache.count > 2048 { cache.removeAll() }
                if cache[a[1]] == nil { cache[a[1]] = Geo.lookup(a[1]) }
                peers.append(PeerInfo(a,geo:cache[a[1]]!))
            case "I": inflight.insert(Int(a[1])!)
            case "F": files[Int(a[1])!] = Int64(a[2])!
            case "B": bits = unhex(a[1])
            case "T": trackers[String(decoding:unhex(a[1]),as:UTF8.self)] = a.dropFirst(2).compactMap { Int($0) }
            default: state = Int(a[0])!; dht = Int(a[1])!; dht6 = Int(a[2])!; port = Int(a[3])!
            }
        }
    }
}
