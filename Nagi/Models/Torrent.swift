import Foundation
import CryptoKit

struct TorrentFile: Codable, Identifiable, Sendable {
    let id: Int
    let path: String
    let size: Int64
}
struct Torrent: Codable, Sendable {
    var name: String
    var hash = ""
    var files: [TorrentFile] = []
    var trackers: [[String]] = []
    var locked = false
    var piece = 0
    var count = 0
    var comment: String?
    var creator: String?
    var date: Date?
    var chosen: [Int] = []
    var extras: [String] = []
    var disabled: [String] = []
    var seed: String?
    var global = false
    var total: Int64 { files.reduce(0) { $0 + $1.size } }
    var metadata: Bool { files.isEmpty }
    static func root(_ id: UUID) -> URL {
        URL.applicationSupportDirectory.appending(path: "Torrents/" + id.uuidString, directoryHint: .isDirectory)
    }
    static func storage(_ id: UUID) -> URL { root(id).appending(path: "data", directoryHint: .isDirectory) }
    static func safe(_ s: String) -> Bool {
        !s.isEmpty && s != "." && s != ".." && s.utf8.count <= 240 &&
        s.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/\\:"))) == nil
    }
    static func tracker(_ s: String) -> Bool {
        guard s.utf8.count < 4096, !s.contains(","), !s.contains(where: \.isWhitespace),
              let u = URLComponents(string: s), let host = u.host, !host.isEmpty,
              ["http","https","udp"].contains(u.scheme?.lowercased() ?? ""),
              u.user == nil, u.password == nil, u.fragment == nil, u.url != nil,
              (1...65535).contains(u.port ?? (u.scheme == "udp" ? 0 : 80)) else { return false }
        return true
    }
    static func magnet(_ text: String) -> URL? {
        guard text.utf8.count <= 32768, let c = URLComponents(string: text),
              c.scheme?.lowercased() == "magnet", c.host == nil, c.path.isEmpty,
              let items = c.queryItems else { return nil }
        let hashes = Set(items.filter { $0.name == "xt" }.compactMap(\.value).map { $0.lowercased() })
        guard hashes.count == 1, let hash = hashes.first,
              hash.range(of: "^urn:btih:([a-f0-9]{40}|[a-z2-7]{32})$", options: .regularExpression) != nil else { return nil }
        var result = URLComponents()
        result.scheme = "magnet"
        result.queryItems = [URLQueryItem(name:"xt",value:hash)] + items.filter {
            ($0.name == "tr" && tracker($0.value ?? "")) || $0.name == "dn"
        }
        return result.url
    }

    static func read(_ url: URL) throws -> Torrent {
        guard (1...16_777_216).contains(Files.size(url)) else { throw TorrentError.invalid }
        var parser = Bencode(data: try Data(contentsOf: url))
        let root = try parser.value(0)
        guard parser.i == parser.data.count, let span = parser.span,
              let info = root["info"], let name = (info["name.utf-8"] ?? info["name"])?.text,
              safe(name), info["name"].map({ safe($0.text ?? "") }) != false else { throw TorrentError.invalid }
        if info["meta version"] != nil { throw TorrentError.v2 }
        var t = Torrent(name: name)
        t.hash = Insecure.SHA1.hash(data: parser.data[span]).map { String(format:"%02x",$0) }.joined()
        t.locked = info["private"] != nil && info["private"]?.number != 0
        t.creator = root["created by"]?.text
        t.comment = root["comment"]?.text
        if let d = root["creation date"]?.number { t.date = Date(timeIntervalSince1970: Double(d)) }
        t.trackers = (root["announce-list"]?.list ?? []).map { ($0.list ?? []).compactMap(\.text).filter(tracker) }
        if t.trackers.isEmpty, let s = root["announce"]?.text, tracker(s) { t.trackers = [[s]] }
        let multi = info["files"] != nil
        let entries = info["files"]?.list ?? [info]
        guard (1...20000).contains(entries.count), multi != (info["length"] != nil) else { throw TorrentError.invalid }
        var seen = Set<String>()
        var sum: Int64 = 0
        for f in entries {
            guard let size = f["length"]?.number, size >= 0, size <= Int64.max - sum,
                  f["symlink path"] == nil, f["attr"]?.text?.contains("l") != true else { throw TorrentError.invalid }
            var components = [name]
            if multi {
                for key in ["path","path.utf-8"] where f[key] != nil {
                    guard let path = f[key]?.list, (1...64).contains(path.count),
                          path.allSatisfy({ safe($0.text ?? "") }) else { throw TorrentError.invalid }
                    components = [name] + path.compactMap(\.text)
                }
                guard components.count > 1 else { throw TorrentError.invalid }
            }
            let path = components.joined(separator:"/")
            guard path.utf8.count < 750, seen.insert(path.lowercased()).inserted else { throw TorrentError.invalid }
            sum += size
            t.files.append(TorrentFile(id:t.files.count + 1,path:path,size:size))
        }
        guard sum > 0, let piece = info["piece length"]?.number, (1...67_108_864).contains(piece),
              let bits = info["pieces"]?.bytes, bits.count % 20 == 0,
              (sum-1)/piece+1 == Int64(bits.count/20) else { throw TorrentError.invalid }
        t.piece = Int(piece)
        t.count = bits.count/20
        return t
    }
}

enum TorrentError: LocalizedError {
    case invalid, v2
    var errorDescription: String? { tr(self == .v2 ? "unsupportedV2" : "badTorrent") }
}
private struct Node {
    var bytes: Data?
    var number: Int64?
    var list: [Node]?
    var map: [String:Node]?
    var text: String? { bytes.flatMap { String(data:$0,encoding:.utf8) } }
    subscript(_ k: String) -> Node? { map?[k] }
}
private struct Bencode {
    let data: Data
    var i = 0
    var nodes = 0
    var span: Range<Int>?
    mutating func number(_ sep: UInt8) throws -> Int64 {
        let start = i
        while i < data.count && data[i] != sep && i-start <= 20 { i += 1 }
        let s = String(decoding:data[start..<i],as:UTF8.self)
        guard i < data.count, data[i] == sep, let n = Int64(s), String(n) == s else { throw TorrentError.invalid }
        i += 1
        return n
    }
    mutating func value(_ depth: Int) throws -> Node {
        nodes += 1
        guard depth < 80, nodes < 400000, i < data.count else { throw TorrentError.invalid }
        let c = data[i]
        if c == 105 { i += 1; return Node(number:try number(101)) }
        if c != 100 && c != 108 {
            let n = try number(58)
            guard n >= 0, n <= data.count-i else { throw TorrentError.invalid }
            i += Int(n)
            return Node(bytes:data.subdata(in:i-Int(n)..<i))
        }
        i += 1
        var list = [Node](), map = [String:Node]()
        while i < data.count && data[i] != 101 {
            if c == 108 { list.append(try value(depth+1)) }
            else {
                guard let key = try value(depth+1).text, map[key] == nil else { throw TorrentError.invalid }
                let start = i
                map[key] = try value(depth+1)
                if depth == 0 && key == "info" { span = start..<i }
            }
        }
        guard i < data.count else { throw TorrentError.invalid }
        i += 1
        return c == 108 ? Node(list:list) : Node(map:map)
    }
}
