import SwiftUI
import Charts

struct Diagnostics: View {
    let item: Download
    let torrent: Torrent
    @Environment(Library.self) var library
    @State var tab = "overview"
    @State var query = ""
    @State var order = "↓"
    @State var filter = "all"
    @State var range = 5
    @State var global = false
    @State var availability = false
    @Environment(\.horizontalSizeClass) private var horizontal
    @State private var panelWidth:CGFloat = 0
    var snapshot: Swarm? { library.snapshots[item.attempt] }
    var peers: [PeerInfo] { snapshot?.peers ?? [] }
    var filtered: [PeerInfo] {
        peers.filter { p in
            guard query.isEmpty || (p.ip + p.country + p.client).localizedCaseInsensitiveContains(query) else { return false }
            switch filter {
            case "Seeder": return p.seed
            case "Leecher": return !p.seed
            case "IPv6": return p.ip.contains(":")
            case "active": return p.down + p.up > 0
            default: return true
            }
        }.sorted { a,b in
            switch order {
            case "↑": return a.up > b.up
            case "%": return a.completed > b.completed
            case "IP": return a.ip < b.ip
            case "country": return a.country < b.country
            case "client": return a.client < b.client
            default: return a.down > b.down
            }
        }
    }
    var body: some View {
        List {
            Picker("diagnostics",selection:$tab) {
                ForEach(["overview","Peers","trackers","Pieces","stats","network"].filter { !torrent.metadata || $0 != "Pieces" },id:\.self) { Text(tr($0)).tag($0) }
            }
            switch tab {
            case "Peers": peerList
            case "trackers": trackers
            case "Pieces":
                Toggle("availability",isOn:$availability)
                let maps = availability ? peers.map(\.bits).filter { !$0.isEmpty } : [snapshot?.bits ?? []]
                if !availability,let map = snapshot?.map {
                    SegmentPanel(map:map,parts:[],paused:item.phase == .paused,live:snapshot?.inflight ?? [])
                } else {
                    PieceGrid(maps:maps,count:torrent.count,inflight:availability ? [] : snapshot?.inflight ?? [])
                    Text("颜色越深，可用比例越高。大种子按区域采样。").font(.caption)
                }
            case "stats": stats
            case "network":
                LabeledContent("network",value:library.wifi ? "Wi-Fi" : library.cellular ? tr("cellular") : "—")
                LabeledContent("lowData",value:library.constrained.description)
                if let s = snapshot {
                    LabeledContent("DHT IPv4",value:s.dht < 0 ? "—" : String(s.dht))
                    LabeledContent("DHT IPv6",value:s.dht6 < 0 ? "—" : String(s.dht6))
                    LabeledContent("TCP · local",value:s.port > 0 ? String(s.port) : "—")
                }
                Text("LPD · Off")
                Text("IPv4 · \(peers.filter { !$0.ip.contains(":") }.count)   IPv6 · \(peers.filter { $0.ip.contains(":") }.count)")
            default:
                Text(item.name).font(.headline)
                Text("aria2 · " + tr(item.phase.rawValue))
                if torrent.metadata && item.phase == .running { Text("resolving") }
                else { Text(torrent.hash).font(.caption.monospaced()).textSelection(.enabled) }
                let speed = library.meters[item.id]?.rate ?? 0
                LabeledContent("↓",value:Metrics.size(item.received) + " · " + Metrics.size(Int64(speed)) + "/s")
                LabeledContent("eta",value:Metrics.duration(Metrics.eta(item.received,item.total,speed)))
                if let s = snapshot {
                    LabeledContent("↑",value:Metrics.size(s.sent) + " · " + Metrics.size(s.up) + "/s")
                    LabeledContent("ratio",value:item.received > 0 ? String(format:"%.3f",Double(s.sent)/Double(item.received)) : "—")
                    LabeledContent("activeConnections",value:String(s.connections))
                    LabeledContent("Seeder / Peers",value:"\(peers.filter(\.seed).count) / \(peers.count)")
                }
            }
        }.listStyle(.insetGrouped).navigationTitle(tr(tab))
        .onGeometryChange(for:CGFloat.self) { $0.size.width } action: { panelWidth = $0 }
        .onAppear { library.inspect(item.attempt,true) }
        .onDisappear { library.inspect(item.attempt,false) }
    }
    @ViewBuilder var peerList: some View {
        TextField("IP · Client · Country",text:$query)
        Picker("order",selection:$order) {
            ForEach(["↓","↑","%","country","client","IP"],id:\.self) { Text(tr($0)).tag($0) }
        }
        Picker("filter",selection:$filter) {
            ForEach(["all","Seeder","Leecher","active","IPv6"],id:\.self) { Text(tr($0)).tag($0) }
        }
        if horizontal == .regular && panelWidth >= 680 {
            PeerTable(peers:filtered,mask:library.policy.mask,total:torrent.total,token:item.attempt,torrent:torrent)
                .frame(height:480).listRowInsets(EdgeInsets())
        }
        if filtered.isEmpty { ContentUnavailableView("暂无匹配的已连接节点",systemImage:"network") }
        ForEach(filtered) { p in
            NavigationLink {
                PeerDetail(token:item.attempt,last:p,torrent:torrent)
            } label: {
                VStack(alignment:.leading,spacing:5) {
                    Text(p.country + " · " + p.client).font(.headline)
                    if p.seed { Label("Seeder",systemImage:"arrow.up.circle.fill").foregroundStyle(.teal) }
                    if !p.geo[1].isEmpty { Text(p.geo[1]).font(.caption) }
                    if torrent.total > 0 { Text(Sea.percent(Double(p.completed)/Double(torrent.total))).font(.caption) }
                    if !library.policy.mask { Text(p.endpoint).font(.caption.monospaced()) }
                    Text("↓ " + Metrics.size(p.down) + "/s   ↑ " + Metrics.size(p.up) + "/s")
                    if torrent.total > 0 { ProgressView(value:Double(p.completed)/Double(torrent.total)) }
                }
            }.contextMenu {
                if !library.policy.mask {
                    Button("IP") { UIPasteboard.general.string = p.ip }
                    Button("IP:Port") { UIPasteboard.general.string = p.endpoint }
                    Button("Peer ID") { UIPasteboard.general.string = p.raw }
                }
            }
        }
    }
    private var trackerTiers: [[String]] {
        if torrent.metadata {
            let items = URLComponents(url:item.source,resolvingAgainstBaseURL:false)?.queryItems ?? []
            let urls = items.filter { $0.name == "tr" }.compactMap(\.value)
            return Policy.parse(urls.joined(separator:" ")).map { [$0] }
        }
        return torrent.trackers + [torrent.extras, torrent.global && !torrent.locked ? library.policy.trackers : []]
    }
    @ViewBuilder var trackers: some View {
        let tiers = trackerTiers
        if tiers.allSatisfy({ $0.isEmpty }) { Text("noTrackers") }
        ForEach(tiers.indices,id:\.self) { i in
            ForEach(tiers[i],id:\.self) { s in
                let u = URL(string:s)
                VStack(alignment:.leading) {
                    let scheme: String = u?.scheme ?? ""
                    let host: String = u?.host ?? "—"
                    Text("Tier \(i+1) · \(scheme)://\(host)").bold()
                    if torrent.disabled.contains(s) { Text("disabled") }
                    else if let a = snapshot?.trackers[s], a.count == 10 {
                        let title = tr(["unknown","announcing","working","failed"][a[0]])
                        Label("\(title) · ✓ \(a[1]) × \(a[2])",systemImage:a[0] == 2 ? "checkmark.circle" : a[0] == 3 ? "exclamationmark.triangle" : "clock")
                        if a[0] == 2 && a[5] > 0 {
                            LabeledContent("预计下次汇报",value:Date(timeIntervalSince1970:Double(a[3])+Double(a[5])).formatted(date:.omitted,time:.standard))
                        }
                        if a[3] > 0 { Text(Date(timeIntervalSince1970:Double(a[3])),style:.time) }
                        if a[4] >= 0 { Text("\(a[4]) ms") }
                        if a[5] > 0 { Text("Interval \(a[5]) s · Min \(a[6]) s") }
                        if a[7] >= 0 { Text("Peers \(a[7])") }
                        if a[8] >= 0 { Text("Seeder \(a[8])") }
                        if a[9] >= 0 { Text("Leecher \(a[9])") }
                    } else { Text("unknown") }
                }
            }
        }
    }
    var series: [Sample] {
        let start = Date().addingTimeInterval(-Double(range*60))
        if !global { return (library.samples[item.attempt] ?? []).filter { $0.date >= start } }
        let values = library.samples.values.flatMap { series in
            Dictionary(grouping:series.filter { $0.date >= start }) { Int($0.date.timeIntervalSince1970/2) }.values.compactMap { $0.last }
        }
        let groups = Dictionary(grouping:values) { Int($0.date.timeIntervalSince1970/2) }
        return groups.keys.sorted().map { k in
            let a = groups[k]!
            return Sample(date:a[0].date,down:a.reduce(0){$0+$1.down},up:a.reduce(0){$0+$1.up},connections:a.reduce(0){$0+$1.connections})
        }
    }
    @ViewBuilder var stats: some View {
        Toggle("globalStats",isOn:$global)
        Picker("range",selection:$range) {
            ForEach([1,5,15,60],id:\.self) { Text("\($0) min").tag($0) }
        }.pickerStyle(.segmented)
        let values = series
        Chart(values,id:\.date) { v in
            LineMark(x:.value("t",v.date),y:.value("B/s",v.down)).foregroundStyle(by:.value("Flow","↓"))
            LineMark(x:.value("t",v.date),y:.value("B/s",v.up)).foregroundStyle(by:.value("Flow","↑"))
        }.frame(height:170)
        Chart(values,id:\.date) { v in
            LineMark(x:.value("t",v.date),y:.value("Connections",v.connections))
        }.frame(height:70)
        if !values.isEmpty {
            ForEach(["↓","↑"],id:\.self) { dir in
                let rates = values.map { dir == "↓" ? $0.down : $0.up }
                Text(dir + " Ø " + Metrics.size(rates.reduce(0,+)/Int64(rates.count)) + "/s · max " + Metrics.size(rates.max() ?? 0) + "/s")
            }
        }
        Section("connectedOnly") {
            let countries = Dictionary(grouping:peers,by:\.country)
            Chart(countries.keys.sorted(),id:\.self) { key in
                BarMark(x:.value("Peers",countries[key]!.count),y:.value("Country",key))
            }.frame(height:CGFloat(max(100,countries.count*32)))
            ForEach(countries.keys.sorted(),id:\.self) { key in
                let a = countries[key]!
                Text(key + " · \(a.count)")
                Text("↓ " + Metrics.size(a.reduce(0){$0+$1.down}) + "/s ↑ " + Metrics.size(a.reduce(0){$0+$1.up}) + "/s")
            }
            let clients = Dictionary(grouping:peers,by:\.client)
            ForEach(clients.keys.sorted(),id:\.self) { key in LabeledContent(key,value:String(clients[key]!.count)) }
        }
    }
}
struct PieceGrid: View {
    let maps: [[UInt8]]
    let count: Int
    var inflight = Set<Int>()
    var body: some View {
        Canvas(rendersAsynchronously:true) { ctx,size in
            let live = Set(inflight.map { $0 / max(1,(count+1599)/1600) })
            let step = max(1,(count+1599)/1600)
            let width = size.width/40
            for i in stride(from:0,to:count,by:step) {
                var hits = 0, total = 0
                for bits in maps {
                    for j in stride(from:i,to:min(count,i+step),by:max(1,step/16)) where j/8 < bits.count {
                        total += 1
                        if bits[j/8] & (128 >> (j%8)) != 0 { hits += 1 }
                    }
                }
                let k = i/step
                let rect = CGRect(x:CGFloat(k%40)*width,y:CGFloat(k/40)*6,width:width-1,height:5)
                let color = hits == 0 ? Color.gray.opacity(0.25) : Color.blue.opacity(0.25+0.75*Double(hits)/Double(total))
                ctx.fill(Path(rect),with:.color(live.contains(k) ? .orange : color))
            }
        }.frame(height:240)
    }
}
struct PeerDetail: View {
    let token: UUID
    @State var last: PeerInfo
    let torrent: Torrent
    @Environment(Library.self) var library
    var body: some View {
        let p = library.snapshots[token]?.peers.first { $0.id == last.id }
        Form {
            if p == nil { Text("disconnected") }
            Section("overview") {
                if !library.policy.mask { Text(last.endpoint).textSelection(.enabled) }
                Text(last.country)
                if !last.geo[1].isEmpty { Text("ASN · AS Organization · " + last.geo[1]) }
                if !last.geo[2].isEmpty { Text(last.geo[2]) }
                Text("≈ " + last.client)
            }
            Section("TCP") {
                Text(last.incoming ? "Inbound" : "Outbound")
                Text(last.seed ? "Seeder" : "Leecher")
                Text("↓ " + Metrics.size(last.down) + "/s · " + Metrics.size(last.received))
                Text("↑ " + Metrics.size(last.up) + "/s · " + Metrics.size(last.sent))
                Text("amChoking · peerChoking · amInterested · peerInterested")
                Text(last.flags)
                if !library.policy.mask { Text(last.raw).textSelection(.enabled) }
            }
            if !last.bits.isEmpty { PieceGrid(maps:[last.bits],count:torrent.count) }
        }.onChange(of:library.snapshots[token]?.stamp) { _,_ in if let p { last = p } }
    }
}

private struct PeerTable:View {
    let peers:[PeerInfo]
    let mask:Bool
    let total:Int64
    let token:UUID
    let torrent:Torrent
    @State private var sort = [KeyPathComparator(\PeerInfo.down,order:.reverse)]
    var body:some View {
        Table(peers.sorted(using:sort),sortOrder:$sort) {
            TableColumn("Client",value:\.client) { p in
                NavigationLink(p.client) { PeerDetail(token:token,last:p,torrent:torrent) }
            }
            TableColumn("IP",value:\.ip) { p in Text(mask ? "•••" : p.endpoint).font(Sea.technical) }
            TableColumn("Country",value:\.country)
            TableColumn("↓",value:\.down) { p in Text(Sea.speed(p.down)) }
            TableColumn("↑",value:\.up) { p in Text(Sea.speed(p.up)) }
            TableColumn("%",value:\.completed) { p in
                Text(p.seed ? "Seeder" : Sea.percent(total > 0 ? Double(p.completed)/Double(total) : nil))
            }
            TableColumn("ASN") { p in Text(p.geo[1]) }
        }.monospacedDigit()
    }
}
