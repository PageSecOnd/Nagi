import SwiftUI
import QuickLook

struct Inspector:View {
    let item:Download
    @Binding var preview:URL?
    @Environment(Desk.self) var desk
    @Environment(Library.self) var lib
    @Environment(\.scenePhase) var scene
    @State var torrentSheet = false
    @State var bt = false
    @State var file:URL?
    @State var filter = "全部"
    @State var confirm = false
    @State var sampling:UUID?
    @State private var archived:PieceMap?
    @State private var showOrigin = false
    var tabs:[String] {
        var a = ["overview"]
        if item.manifest != nil { a.append("btDetails") }
        else if item.engine == .aria2 { a.append("segments") }
        if item.manifest == nil { a += ["activeConnections","network"] }
        return a+["stats","事件","files"]
    }
    var trace:Telemetry { item.telemetry }
    var body:some View {
        @Bindable var desk = desk
        List {
            Section {
                VStack(alignment:.leading,spacing:10) {
                    HStack { FileGlyph(name:item.name);Text(item.name).font(.headline).textSelection(.enabled) }
                    HStack { PhaseLabel(item:item);Spacer();Text(item.engine.title + " · " + item.kind) }.font(.caption)
                    MeterLine(item:item)
                    Text(Metrics.size(item.received)+" / "+Metrics.size(item.total)+"   "+Sea.percent(item.fraction))
                        .font(.subheadline).monospacedDigit()
                }.padding(.vertical,6)
                if let t = item.manifest, !t.metadata {
                    Button(item.phase == .choosing ? "选择文件并开始" : tr("btDetails")) { torrentSheet = true }
                }
                Picker("diagnostics",selection:$desk.tab) {
                    ForEach(tabs,id:\.self) { Text(tr($0)).tag($0) }
                }
            }
            switch desk.tab {
            case "segments":
                if let map = trace.stream?.bitmap ?? (item.phase.occupiesSlot || item.phase == .cancelled ? nil : archived) {
                    SegmentPanel(map:map,parts:item.phase.occupiesSlot ? trace.stream?.parts ?? [] : [],paused:item.phase == .paused)
                } else { Text("暂无内核位图。未知长度或尚无快照时仅显示总体进度。") }
            case "activeConnections":
                connections
            case "network":
                network
            case "事件": events
            case "stats": RateChart(trace:trace)
            case "btDetails":
                if item.manifest != nil { Button("diagnostics") { bt = true } }
            case "files":
                if let url = item.local,item.phase == .completed { FileInfo(url:url) }
                else if let t = item.manifest,!t.metadata { Button("files") { torrentSheet = true } }
                else { Text("文件尚不可用") }
            default: overview
            }
        }.listStyle(.insetGrouped)
        .navigationTitle(tr(desk.tab)).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement:.primaryAction) {
                Control(item:item)
                Menu {
                    if item.phase.occupiesSlot || item.phase == .queued { Button("cancel",systemImage:"stop.circle",role:.destructive) { confirm = true } }
                    if let url = item.local,item.phase == .completed {
                        Button("preview",systemImage:"eye") { file = url }
                        ShareLink(item:url)
                    }
                    Button("复制文件名",systemImage:"doc.on.doc") { UIPasteboard.general.string = item.name }
                    if item.source.scheme != "nagi-torrent" {
                        Button("复制完整链接（含参数）",systemImage:"link") { UIPasteboard.general.setItems([["public.utf8-plain-text":item.source.absoluteString]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(120)]) }
                    }
                } label: { Image(systemName:"ellipsis") }
            }
        }
        .confirmationDialog("取消并清除未完成数据？",isPresented:$confirm,titleVisibility:.visible) { Button("cancel",role:.destructive) { lib.cancel(item) } }
        .sheet(isPresented:$torrentSheet,onDismiss:{ lib.inspect(item.attempt,true) }) {
            if let t = item.manifest { TorrentView(item:item,torrent:t) }
        }
        .sheet(isPresented:$bt,onDismiss:{ sync() }) {
            if let t = item.manifest {
                NavigationStack { Diagnostics(item:item,torrent:t).toolbar { ToolbarItem(placement:.cancellationAction) { Button("close") { bt = false } } } }
            }
        }
        .task(id:item.state) {
            archived = nil
            if !item.phase.occupiesSlot,let data = item.savedMap {
                archived = await Task.detached { PieceMap(archive:data) }.value
            }
        }
        .quickLookPreview($file)
        .onAppear { sync(); if !tabs.contains(desk.tab) { desk.tab = "overview" } }
        .onChange(of:scene) { showOrigin = false;sync() }
        .onChange(of:item.attempt) { sync() }
        .onDisappear { if let sampling { lib.inspect(sampling,false) }; sampling = nil }
    }
    func sync() {
        if let sampling { lib.inspect(sampling,false) }
        sampling = scene == .active ? item.attempt : nil
        if let sampling { lib.inspect(sampling,true) }
    }
    @ViewBuilder var overview:some View {
        let rate = lib.rate(item)
        let eta = Metrics.eta(item.received,item.total,Double(rate))
        if let error = item.issue { DisclosureGroup("failed") { Text(error).textSelection(.enabled) }.foregroundStyle(.red) }
        Section {
            LabeledContent("类型",value:item.category)
            if item.manifest == nil { LabeledContent("来源",value:Privacy.origin(item.source)) }
            LabeledContent("实时速度",value:Sea.speed(rate))
            if trace.samples > 0 {
                LabeledContent("平均 / 峰值",value:Sea.speed(Int64(trace.mean))+" / "+Sea.speed(trace.peak))
            }
            if item.total > 0 {
                LabeledContent("剩余容量",value:Metrics.size(max(0,item.total-item.received)))
                if let eta, item.phase == .running {
                    LabeledContent("eta",value:Metrics.duration(eta))
                    LabeledContent("预计完成",value:Date().addingTimeInterval(Double(eta)).formatted())
                }
            }
            if let n = trace.connections { LabeledContent("activeConnections",value:String(n)) }
            if let s = item.settings {
                LabeledContent("connections",value:String(s.connections))
                LabeledContent("splits",value:String(s.splits))
                LabeledContent("minMiB",value:String(s.minMiB))
            }
            if let t = item.manifest {
                Button("diagnostics") { bt = true }
            }
        }.monospacedDigit()
        Section {
            LabeledContent("添加时间",value:item.created.formatted())
            if let start = item.started {
                LabeledContent("首次开始",value:start.formatted())
                LabeledContent("经过时间（含暂停）",value:Metrics.duration(Int((item.finished ?? Date()).timeIntervalSince(start))))
            }
            if let n = item.attempts { LabeledContent("启动次数",value:String(n)) }
            if let end = item.finished { LabeledContent("完成时间",value:end.formatted()) }
            LabeledContent("folder",value:item.relativePath ?? (item.manifest == nil ? "Documents/Downloads" : "BitTorrent"))
        }
        if !trace.points.isEmpty { RateChart(trace:trace) }
    }
    @ViewBuilder var connections:some View {
        if let count = trace.connections { LabeledContent("activeConnections",value:String(count)) }
        if item.engine == .aria2,item.phase.occupiesSlot,let stream = trace.stream {
            Section("按 CUID 关联的已分配分段") {
                ForEach(stream.parts) { part in
                    VStack(alignment:.leading,spacing:6) {
                        Text("CUID \(part.command) · #\(part.index)").font(.headline)
                        if let transaction = trace.transactions.last(where:{$0.command == String(part.command)}) {
                            Text(transaction.host+" · "+transaction.version)
                            Text(transaction.ip+" "+transaction.port).font(Sea.technical)
                            if let range = transaction.fields["Range"] { Text(range).font(Sea.technical) }
                        }
                        Text(Metrics.size(part.received)+" · "+(part.speed.map(Sea.speed) ?? "—"))
                    }
                }
            }
            Text("CUID 为命令编号。同一连接可依次服务多个分段。").font(.caption).foregroundStyle(.secondary)
        }
        Section("最近事务 · 非实时套接字") {
            if trace.transactions.isEmpty { Text("暂无事务数据") }
            ForEach(trace.transactions.reversed()) { row in TransactionView(row:row) }
        }
    }
    @ViewBuilder var network:some View {
        Section {
            LabeledContent("原始来源",value:Privacy.origin(item.source))
            Button(showOrigin ? "隐藏参数" : "显示完整原始链接（可能含凭据）") { showOrigin.toggle() }
            if showOrigin { Text(item.source.absoluteString).font(Sea.technical).textSelection(.enabled).privacySensitive() }
            LabeledContent("network",value:lib.network)
            if let n = trace.connections { LabeledContent("activeConnections",value:String(n)) }
            if let n = trace.stream?.ranges,n >= 0 { LabeledContent("Range 请求入队次数",value:String(n)) }
            if let last = trace.transactions.last {
                LabeledContent("最近响应来源",value:last.host)
                let evidence = trace.transactions.contains { $0.status == "206" && $0.fields["Content-Range"] != nil }
                let accepts = last.fields["Accept-Ranges"]?.lowercased()
                LabeledContent("Range",value:evidence ? "206 · 已确认" : accepts ?? tr("unknown"))
                if item.engine == .urlSession { LabeledContent("重定向链中的额外事务",value:String(max(0,trace.transactions.count-1))) }
            }
            if item.engine == .urlSession { Text("系统管理连接，事务指标在系统回调后显示。") }
        }
        if !trace.certificate.isEmpty {
            Section("TLS · 系统提供的证书链") {
                ForEach(trace.certificate.keys.sorted(),id:\.self) { key in
                    LabeledContent(key,value:trace.certificate[key] ?? "")
                }
            }
        }
        Section("最近的 HTTP 事务 · 最多 32 条") {
            if trace.transactions.isEmpty { Text("暂无响应记录") }
            ForEach(trace.transactions.reversed()) { row in TransactionView(row:row) }
        }
    }
    @ViewBuilder var events:some View {
        let entries = item.events
        let selected = entries.filter { filter == "全部" || filter == $0.kind }
        Picker("filter",selection:$filter) {
            ForEach(["全部"]+Set(entries.map(\.kind)).sorted(),id:\.self) { Text(tr($0)).tag($0) }
        }
        ForEach(selected.reversed()) { event in
            VStack(alignment:.leading) {
                Text(tr(event.kind)).font(.headline)
                Text(event.date.formatted(date:.abbreviated,time:.standard)).font(.caption).foregroundStyle(.secondary)
                if !event.detail.isEmpty { Text(event.detail).textSelection(.enabled) }
            }
        }
        if !entries.isEmpty {
            ShareLink(item:selected.map { $0.date.ISO860Format()+" "+$0.kind }.joined(separator:"\n"))
            Button("清空事件",role:.destructive) { item.journal = nil; filter = "全部";lib.save() }
        }
    }
}
struct TransactionView:View {
    let row:Transaction
    @State var location = ""
    var body:some View {
        DisclosureGroup {
            if !row.command.isEmpty { LabeledContent("CUID",value:row.command) }
            if !row.ip.isEmpty {
                Text(row.ip+" · "+row.port+(row.ip.contains(":") ? " · IPv6":" · IPv4")).task(id:row.ip) {
                    let ip = row.ip
                    location = await Task.detached { Geo.lookup(ip).filter { !$0.isEmpty }.joined(separator:" · ") }.value
                }
                if !location.isEmpty { Text(location) }
            }
            ForEach(row.durations.keys.sorted(),id:\.self) { key in
                LabeledContent(key,value:String(format:"%.1f ms",row.durations[key] ?? 0))
            }
            ForEach(row.fields.keys.sorted(),id:\.self) { key in
                LabeledContent(key,value:row.fields[key] ?? "")
            }
        } label: { Text(row.status+"  "+row.method+" "+row.host+"  "+row.version) }
        .font(Sea.technical).textSelection(.enabled)
    }
}
