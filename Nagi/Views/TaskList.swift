import SwiftUI

@MainActor @Observable final class Desk {
    static let phases = ["全部","running","queued","paused","seeding","completed","failed","choosing","cancelled"]
    static let icons = ["全部":"tray.full","running":"arrow.down.circle","queued":"clock","paused":"pause.circle","seeding":"arrow.up.circle","completed":"checkmark.circle","failed":"exclamationmark.triangle","Web":"globe","BT":"point.3.connected.trianglepath.dotted","choosing":"checklist","cancelled":"xmark.circle"]
    var selected:UUID?
    var query = ""
    var split = false
    var add = false
    var importFile = false
    var stats = false
    var phase = UserDefaults.standard.string(forKey:"filter06") ?? "全部" { didSet { UserDefaults.standard.set(phase,forKey:"filter06") } }
    var kind = UserDefaults.standard.string(forKey:"kind06") ?? "全部" { didSet { UserDefaults.standard.set(kind,forKey:"kind06") } }
    var sort = UserDefaults.standard.string(forKey:"order06") ?? "队列" { didSet { UserDefaults.standard.set(sort,forKey:"order06") } }
    var tab = "overview"
    var multi = Set<UUID>()
    var selecting = false
    var top:UUID?
    func reset() { phase = "全部"; kind = "全部"; query = ""; multi.removeAll(); selecting = false }
}
struct TaskList:View {
    @Environment(Library.self) var lib
    @Environment(Desk.self) var desk
    @Environment(\.accessibilityReduceMotion) var reduced
    @Binding var preview:URL?
    @AppStorage("mode06") var mode = 1
    @AppStorage("reverse06") var reverse = false
    @AppStorage("columns06") var columns = "状态,进度,大小,速度,类型,引擎,ETA,上传,连接,Peers,Seeder,分享率,已下载,添加时间,完成时间"
    @State private var search = false
    @State private var scrollID:UUID?
    @AppStorage("nameColumn") var nameWidth = 206.0
    @State private var forgetting = [Download]()
    @State private var width:CGFloat = 0
    let keys = ["名称","状态","类型","进度","大小","已下载","速度","上传","ETA","连接","Peers","Seeder","分享率","引擎","添加时间","完成时间"]
    var visible:[String] { ["名称"] + columns.split(separator:",").map(String.init) }
    func numeric(_ i:Download,_ k:String) -> Double {
        let snap = lib.snapshots[i.attempt]
        switch k {
        case "进度":return i.fraction ?? -1
        case "大小":return Double(i.total)
        case "已下载":return Double(i.received)
        case "速度":return Double(lib.rate(i))
        case "上传":return Double(lib.upload(i))
        case "ETA":return Double(Metrics.eta(i.received,i.total,Double(lib.rate(i))) ?? Int.max)
        case "连接":return Double(i.telemetry.connections ?? -1)
        case "Peers":return Double(snap?.peers.count ?? -1)
        case "Seeder":return Double(snap?.peers.filter(\.seed).count ?? -1)
        case "分享率":return i.received > 0 ? Double(snap?.sent ?? 0)/Double(i.received) : -1
        case "添加时间":return i.created.timeIntervalSince1970
        default:return i.finished?.timeIntervalSince1970 ?? 0
        }
    }
    func field(_ i:Download,_ k:String) -> String {
        switch k {
        case "名称":return i.name
        case "状态":return tr(i.state)
        case "类型":return i.kind
        case "引擎":return i.engine.title
        case "大小":return Metrics.size(i.total)
        case "已下载":return Metrics.size(i.received)
        case "进度":return Sea.percent(i.fraction)
        case "速度":return Sea.speed(lib.rate(i))
        case "上传":return Sea.speed(lib.upload(i))
        case "ETA":return Metrics.duration(Metrics.eta(i.received,i.total,Double(lib.rate(i))))
        case "添加时间":return i.created.formatted()
        case "完成时间":return i.finished?.formatted() ?? "—"
        default:
            if ["Peers","Seeder","分享率"].contains(k) && i.manifest == nil { return "—" }
            if ["Peers","Seeder"].contains(k) && desk.selected != i.id { return "—" }
            let n = numeric(i,k)
            return n < 0 ? "—" : n.formatted(.number.precision(.fractionLength(0...2)))
        }
    }
    var rows:[Download] {
        let list = lib.items.filter { i in
            i.matches(desk.phase) && i.matches(desk.kind) && (desk.query.isEmpty || i.name.localizedStandardContains(desk.query) || (i.source.host ?? "").localizedStandardContains(desk.query))
        }
        let k = desk.sort
        if k == "队列" { return list }
        return list.sorted { a,b in
            let x = reverse ? b : a, y = reverse ? a : b
            if ["名称","状态","类型","引擎"].contains(k) { return field(x,k).localizedStandardCompare(field(y,k)) == .orderedAscending }
            return numeric(x,k)>numeric(y,k)
        }
    }
    func pick(_ item:Download) {
        if desk.selecting {
            if !desk.multi.insert(item.id).inserted { desk.multi.remove(item.id) }
        } else { desk.selected = item.id; desk.tab = "overview" }
    }
    @ViewBuilder func actions(_ item:Download) -> some View {
        Control(item:item)
        if let url = item.local, item.phase == .completed { Button("preview",systemImage:"eye") { preview = url }; ShareLink(item:url) }
        if item.phase.occupiesSlot || item.phase == .queued { Button("cancel",systemImage:"xmark.circle") { lib.cancel(item) } }
        Button("forget",systemImage:"trash",role:.destructive) { forgetting = [item] }
    }
    var body:some View {
        @Bindable var desk = desk
        let items = rows
        VStack(spacing:0) {
            Button { desk.stats.toggle() } label: { Summary().frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal).padding(.vertical,10) }.buttonStyle(.plain)
            Divider()
            if items.isEmpty {
                ContentUnavailableView {
                    Label("noTasks",systemImage:"tray")
                } description: { Text("addHint") } actions: {
                    if lib.items.isEmpty { Button("add") { desk.add.toggle() } }
                    else { Button("清除筛选") { desk.reset() } }
                }
            } else if desk.split && mode == 2 && width >= 350 {
                table(items)
            } else { list(items) }
            if desk.selecting { batch(items.filter { desk.multi.contains($0.id) }) }
        }
        .onGeometryChange(for:CGFloat.self) { $0.size.width } action: { width = $0 }
        .searchable(text:$desk.query,isPresented:$search)
        .toolbar {
            ToolbarItem(placement:.topBarLeading) { filters }
            ToolbarItem(placement:.topBarLeading) {
                Button(desk.selecting ? "完成" : "选择") { desk.selecting.toggle();desk.multi.removeAll() }
            }
        }
        .background {
            Group {
                Button("搜索") { search = true }.keyboardShortcut("f")
                if !search {
                    Button("all") { desk.selecting = true; desk.multi = Set(items.map(\.id)) }.keyboardShortcut("a")
                    Button("preview") { preview = items.first { $0.id == desk.selected }?.local }.keyboardShortcut(.space,modifiers:[])
                }
            }.opacity(0).accessibilityHidden(true)
        }
        .sheet(item:Binding(get:{ desk.split ? nil : lib.items.first { $0.id == desk.selected } },set:{ if !desk.split { desk.selected = $0?.id } })) { item in
            NavigationStack { Inspector(item:item).toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("close") { desk.selected = nil }.keyboardShortcut(.cancelAction) }
            } }
        }
        .confirmationDialog("移除记录将取消未完成的任务并清除临时数据。已完成文件会保留。",isPresented:Binding(get:{!forgetting.isEmpty},set:{ if !$0 { forgetting = [] } }),titleVisibility:.visible,presenting:forgetting) { records in
            Button("forget",role:.destructive) {
                for i in records { if desk.selected == i.id { desk.selected = nil }; lib.forget(i) }
                desk.multi.removeAll()
            }
        }
        .dropDestination(for:URL.self) { urls,_ in
            let valid = urls.filter { $0.isFileURL || Links.parse($0.absoluteString) != nil || Torrent.magnet($0.absoluteString) != nil }
            for url in valid {
                if url.isFileURL {
                    Task { do { let item = try await lib.importTorrent(url); pick(item) } catch { lib.message = tr("badTorrent") } }
                } else if let link = Torrent.magnet(url.absoluteString) ?? Links.parse(url.absoluteString) { lib.add(link,choice:lib.engineChoice) }
            }
            return !valid.isEmpty
        }
    }
    func list(_ items:[Download]) -> some View {
        List {
            ForEach(items) { item in
                HStack {
                    if desk.selecting { check(item).onTapGesture { pick(item) } }
                    TransferRow(item:item,compact:desk.split && mode == 0).contentShape(Rectangle()).onTapGesture { pick(item) }.accessibilityAction { pick(item) }
                    if !desk.selecting { Control(item:item).buttonStyle(.borderless).labelStyle(.iconOnly).font(.title2) }
                }.padding(.vertical,6)
                .contextMenu { actions(item) }
                .swipeActions(edge:.leading) { Control(item:item) }
                .swipeActions(allowsFullSwipe:false) {
                    Button("forget",role:.destructive) { forgetting = [item] }
                    if item.phase.occupiesSlot { Button("cancel") { lib.cancel(item) }.tint(.orange) }
                }
                .moveDisabled(desk.sort != "队列")
                .listRowBackground(desk.selected == item.id ? Color.accentColor.opacity(0.12) : Color.clear)
            }.onMove { from,to in lib.reorder(items,from:from,to:to) }
        }.listStyle(.plain)
        .scrollPosition(id:$scrollID)
        .onAppear { scrollID = desk.top }
        .onChange(of:scrollID) { _,v in if let v { desk.top = v } }
        .animation(reduced ? nil : .snappy,value:items.count)
    }
    func check(_ item:Download) -> some View {
        Image(systemName:desk.multi.contains(item.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(.tint)
    }
    func batch(_ selected:[Download]) -> some View {
        HStack {
            Button("all") { desk.multi = Set(rows.map(\.id)) }
            Spacer()
            Button("pause",systemImage:"pause") { for i in selected { lib.pause(i) } }
            Button("resume",systemImage:"play") { for i in selected where i.phase.canRetry { lib.retry(i) } }
            Button("forget",systemImage:"trash",role:.destructive) { forgetting = selected }
        }.labelStyle(.iconOnly).padding().glassEffect().padding(.horizontal)
    }
    var filters:some View {
        @Bindable var desk = desk
        return Menu {
            Picker("filter",selection:$desk.phase) { ForEach(Desk.phases,id:\.self) { Text(tr($0)).tag($0) } }
            Picker("类型",selection:$desk.kind) {
                ForEach(["全部","Web","HTTP","HTTPS","BT","BitTorrent","Magnet","URLSession","aria2"] + Sea.icons.keys.sorted(),id:\.self) { Text($0).tag($0) }
            }
            Picker("order",selection:$desk.sort) { ForEach(["队列"]+keys,id:\.self) { Text($0).tag($0) } }
            Toggle("反向排序",isOn:$reverse)
            if desk.split {
                Picker("布局",selection:$mode) { Text("紧凑").tag(0);Text("详细").tag(1);Text("表格 · 需宽栏").tag(2) }
                Menu("显示列") {
                    Stepper("名称宽度 \(Int(nameWidth))",value:$nameWidth,in:144...480,step:24)
                    ForEach(Array(keys.dropFirst()),id:\.self) { k in
                        Toggle(k,isOn:Binding(get:{visible.contains(k)},set:{ enabled in
                            var a = Array(visible.dropFirst()).filter { $0 != k }
                            if enabled { a.append(k) }
                            columns = a.joined(separator:",")
                        }))
                    }
                }
            }
            Button("清除筛选") { desk.reset() }
        } label: { Image(systemName:desk.phase == "全部" && desk.kind == "全部" ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") }
    }
    func table(_ items:[Download]) -> some View {
        ScrollView([.horizontal,.vertical]) {
            LazyVStack(alignment:.leading,spacing:0,pinnedViews:.sectionHeaders) {
                Section {
                    ForEach(items) { item in
                        HStack {
                            ForEach(visible,id:\.self) { k in
                                Text(field(item,k)).lineLimit(1).truncationMode(.middle).frame(width:k == "名称" ? nameWidth : 112,alignment:.leading)
                            }
                        }.padding(10).background(desk.multi.contains(item.id) || item.id == desk.selected ? Color.accentColor.opacity(0.13) : .clear)
                        .contentShape(Rectangle()).hoverEffect(.highlight).onTapGesture { pick(item) }.contextMenu { actions(item) }
                        Divider()
                    }
                } header: {
                    HStack { ForEach(visible,id:\.self) { k in
                        Button(k + (desk.sort == k ? (reverse ? " ↑":" ↓") : "")) { if desk.sort == k { reverse.toggle() }; desk.sort = k }
                            .frame(width:k == "名称" ? nameWidth : 112,alignment:.leading)
                    } }.padding(10).background(.background)
                }
            }
        }.font(.subheadline).monospacedDigit()
    }
}

struct TransferRow:View {
    @Environment(Library.self) var lib
    let item:Download
    var compact:Bool
    var body:some View {
        HStack(spacing:Sea.gap) {
            if !compact { FileGlyph(name:item.name) }
            VStack(alignment:.leading,spacing:6) {
                Text(item.name).font(.headline).lineLimit(2).truncationMode(.middle)
                if !compact { MeterLine(item:item) }
                ViewThatFits {
                    HStack { PhaseLabel(item:item); Spacer(); progress }
                    VStack(alignment:.leading) { PhaseLabel(item:item); progress }
                }
                if !compact && item.phase.occupiesSlot {
                    Text(statusLine)
                }
                if let issue = item.issue { Text(issue).foregroundStyle(.red).lineLimit(2) }
            }.font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
        }.sensoryFeedback(.success,trigger:item.state) { _,v in v == "completed" }
        .sensoryFeedback(.selection,trigger:item.state) { _,v in v == "paused" || v == "running" }
    }
    var statusLine:String {
        let rate = lib.rate(item)
        let down = item.engine.title + "   ↓ " + Sea.speed(rate)
        if item.manifest != nil { return down + "   ↑ " + Sea.speed(lib.upload(item)) }
        let eta = Metrics.eta(item.received,item.total,Double(rate))
        return down + "   " + Metrics.duration(eta)
    }
    var progress:some View { Text(Metrics.size(item.received)+(item.total > 0 ? " / "+Metrics.size(item.total) : "")) }
}
