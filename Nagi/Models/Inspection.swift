import Foundation

struct PieceMap: Sendable {
    let total, width: Int64
    let count: Int
    let bytes: [UInt8]
    let done: Int
    init?(_ total: Int64, _ width: Int64, _ count: Int, _ bytes: [UInt8]) {
        guard total > 0, width > 0, count > 0, (total-1)/width == Int64(count-1),
              bytes.count == (count-1)/8+1 else { return nil }
        self.total = total
        self.width = width
        self.count = count
        self.bytes = bytes
        let tail = (8-count%8)%8
        done = bytes.dropLast().reduce(0) { $0+$1.nonzeroBitCount } + (bytes.last! >> tail).nonzeroBitCount
    }
    var archive:Data {
        var data = Data("\(total) \(width) \(count)\n".utf8)
        data.append(contentsOf:bytes)
        return data
    }
    init?(archive:Data) {
        guard let line = archive.prefix(96).firstIndex(of:10) else { return nil }
        let keys = String(decoding:archive[..<line],as:UTF8.self).split(separator:" ").compactMap { Int64($0) }
        guard keys.count == 3,let length = Int(exactly:keys[2]) else { return nil }
        self.init(keys[0],keys[1],length,Array(archive[(line+1)...]))
    }
    func complete(_ i:Int) -> Bool {
        i >= 0 && i < count && bytes[i/8] & (0x80 >> (i%8)) != 0
    }
    func span(_ i:Int) -> Range<Int64>? {
        guard i >= 0 && i < count else { return nil }
        let start = Int64(i)*width
        return start..<(start+min(width,total-start))
    }
    func index(_ offset:Int64) -> Int? {
        offset < 0 || offset >= total ? nil : Int(offset/width)
    }
    func completed(_ indices:Range<Int>) -> Int {
        var i = indices.lowerBound, n = 0
        while i < indices.upperBound {
            if i%8 == 0 && indices.upperBound-i >= 8 { n += bytes[i/8].nonzeroBitCount; i += 8 }
            else { if complete(i) { n += 1 }; i += 1 }
        }
        return n
    }
}

enum Privacy {
    static func origin(_ url:URL?) -> String {
        guard let url, let host = url.host, let scheme = url.scheme, ["http","https"].contains(scheme) else { return "—" }
        return scheme + "://" + host + (url.port.map { ":\($0)" } ?? "")
    }
    static let fields = ["Content-Type","Content-Length","Content-Range","Content-Encoding","Last-Modified","ETag","Content-Disposition","Accept-Ranges","Cache-Control","Date","Server","CF-Cache-Status","X-Cache","Age"]
    static func header(_ key:String,_ value:String) -> String {
        guard fields.contains(key), !value.contains("://"), !value.contains("?") else { return "•••" }
        return String(value.prefix(256))
    }
    // Only non-credential preferences may be replayed by aria2 on redirects.
    static func allowed(_ input:String) -> Bool {
        guard input.utf8.count <= 1024 else { return false }
        return input.split(separator:"\n").allSatisfy { line in
            let a = line.split(separator:":",maxSplits:1)
            guard a.count == 2, ["accept","accept-language","cache-control","referer"].contains(a[0].lowercased()),
                  line.utf8.allSatisfy({ (32...126).contains($0) }) else { return false }
            let v = a[1].trimmingCharacters(in:.whitespaces)
            if a[0].lowercased() == "referer" {
                guard let url = URL(string:v), url.scheme == "https" else { return false }
                return v == origin(url)+"/"
            }
            return !v.isEmpty && !v.contains("://") && !v.contains("?")
        }
    }
}

struct Volume: Codable,Sendable {
    var down:Int64 = 0, up:Int64 = 0
    mutating func add(_ d:Int64,_ u:Int64) {
        down += min(Int64.max-down,max(0,d))
        up += min(Int64.max-up,max(0,u))
    }
    static func delta(_ current:Int64,_ previous:Int64) -> Int64 {
        current >= previous && previous >= 0 ? current-previous : 0
    }
}

struct SegmentInfo:Identifiable,Sendable {
    let command,index:Int
    let start,length,written,received:Int64
    var id:String { "\(command)-\(index)" }
    var speed:Int64?
}
struct Transaction:Codable,Sendable,Identifiable {
    var id = UUID()
    var host = "", ip = "", method = "", version = "", status = "", command = "", port = ""
    var fields = [String:String]()
    var durations = [String:Double]()
    init() {}
    init(_ m:URLSessionTaskTransactionMetrics) {
        host = Privacy.origin(m.request.url)
        ip = m.remoteAddress ?? ""
        port = m.remotePort.map { String($0) } ?? ""
        method = m.request.httpMethod ?? ""
        version = m.networkProtocolName ?? ""
        if let r = m.response as? HTTPURLResponse {
            status = String(r.statusCode)
            for k in Privacy.fields {
                if let v = r.value(forHTTPHeaderField:k) { fields[k] = Privacy.header(k,v) }
            }
        }
        fields["Reuse"] = String(m.isReusedConnection)
        fields["Proxy"] = String(m.isProxyConnection)
        fields["Range"] = m.request.value(forHTTPHeaderField:"Range")
        if let v = m.negotiatedTLSProtocolVersion { fields["TLS"] = String(format:"0x%04X",v.rawValue) }
        if let v = m.negotiatedTLSCipherSuite { fields["Cipher"] = String(format:"0x%04X",v.rawValue) }
        fields["Body bytes"] = String(m.countOfResponseBodyBytesReceived)
        let times:[(String,Date?,Date?)] = [
            ("DNS",m.domainLookupStartDate,m.domainLookupEndDate),
            ("Connect",m.connectStartDate,m.connectEndDate),
            ("TLS",m.secureConnectionStartDate,m.secureConnectionEndDate),
            ("Request",m.requestStartDate,m.requestEndDate),
            ("TTFB",m.requestStartDate,m.responseStartDate),
            ("Receive",m.responseStartDate,m.responseEndDate),
            ("Total",m.fetchStartDate,m.responseEndDate)]
        for (key,a,b) in times { if let a,let b { durations[key] = b.timeIntervalSince(a)*1000 } }
    }
}
