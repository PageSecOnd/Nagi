import Foundation

struct StreamSnapshot:Sendable {
    var bitmap:PieceMap?
    var parts = [SegmentInfo]()
    var transactions = [Transaction]()
    var ranges = -1
    var incoming:Int64 = -1, outgoing:Int64 = -1
    var time = ProcessInfo.processInfo.systemUptime
    init(_ map:PieceMap) { bitmap = map }
    init(_ raw:String,total:Int64) {
        for line in raw.split(separator:"\n") {
            let a = line.split(separator:"\t",omittingEmptySubsequences:false).map(String.init)
            switch a.first {
            case "B" where a.count == 4:
                bitmap = PieceMap(total,Int64(a[1]) ?? 0,Int(a[2]) ?? 0,unhex(a[3]))
            case "S" where a.count == 7:
                let n = a.dropFirst().compactMap { Int64($0) }
                if n.count == 6 {
                    parts.append(SegmentInfo(command:Int(n[0]),index:Int(n[1]),start:n[2],length:n[3],written:n[4],received:n[5]))
                }
            case "R" where a.count == 2:
                let r = String(decoding:unhex(a[1]),as:UTF8.self).split(separator:"\t",omittingEmptySubsequences:false).map(String.init)
                guard r.count == 19 else { continue }
                var t = Transaction()
                t.command = r[0]; t.method = r[1]; t.host = r[17]+"://"+r[2]; t.ip = r[3]; t.port = r[4]
                t.version = r[5]; t.status = r[6]
                t.fields = ["Try":r[7],"Redirects":r[8]]
                if !r[9].isEmpty { t.fields["Range"] = r[9] }
                for (key,value) in zip(Privacy.fields,r[10..<17]) where !value.isEmpty { t.fields[key] = Privacy.header(key,value) }
                t.durations["发送排队至响应头"] = Double(r[18])
                transactions.append(t)
            default:
                if a.count == 3 { incoming = Int64(a[0]) ?? -1; outgoing = Int64(a[1]) ?? -1; ranges = Int(a[2]) ?? -1 }
            }
        }
    }
}

func unhex(_ s: String) -> [UInt8] {
    let digits = Array(s.utf8)
    func n(_ a: UInt8) -> UInt8 { a <= 57 ? a &- 48 : (a | 32) &- 87 }
    return stride(from:0,to:digits.count-1,by:2).map { (n(digits[$0]) << 4) | n(digits[$0+1]) }
}
