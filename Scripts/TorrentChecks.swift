import Foundation
import CryptoKit

@main
struct Checks {
    static func main() throws {
        let hash = String(repeating:"a",count:40)
        precondition(Torrent.magnet("magnet:?xt=urn:btih:" + hash + "&dn=%E5%87%AA") != nil)
        precondition(Torrent.magnet("magnet:?xt=urn:btih:short") == nil)
        precondition(Torrent.tracker("udp://example.org:6969/announce"))
        precondition(!Torrent.tracker("file:///tmp/x"))
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:f) }
        let payload = Data("abc".utf8)
        let prefix = "d4:infod5:filesld6:lengthi1e4:pathl1:aeed6:lengthi2e4:pathl1:beee4:name4:demo12:piece lengthi16384e6:pieces20:"
        let data = Data(prefix.utf8) + Data(Insecure.SHA1.hash(data:payload)) + Data("7:privatei1eee".utf8)
        try data.write(to:f)
        let t = try Torrent.read(f)
        precondition(t.locked && t.total == 3 && t.files.map(\.id) == [1,2] && t.files[1].path == "demo/b")
        for bad in [Data("de".utf8),Data(data.dropLast()),Data(prefix.replacingOccurrences(of:"1:a",with:"2:..").utf8) + data.dropFirst(prefix.utf8.count)] {
            try bad.write(to:f)
            precondition((try? Torrent.read(f)) == nil)
        }
        print("Magnet, tracker, private multi-file v1, indexes, malformed data and traversal checks passed")
    }
}
