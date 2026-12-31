import SwiftUI
import QuickLook
import UniformTypeIdentifiers

struct ExportTarget: Identifiable { let id: URL }

struct TorrentView: View {
    @Environment(Library.self) var library
    @Environment(\.dismiss) var dismiss
    let item: Download
    @State var torrent: Torrent
    @State private var selected = Set<Int>()
    @State private var query = ""
    @State private var sizeOrder = false
    @State private var collapsed = Set<String>()
    @State private var preview: URL?
    @State private var export: ExportTarget?
    @State private var confirm = false
    var folder: URL { Torrent.storage(item.attempt) }
    var choosing: Bool { item.phase == .choosing }
    var files: [TorrentFile] {
        torrent.files.filter { query.isEmpty || $0.path.localizedCaseInsensitiveContains(query) }.sorted {
            sizeOrder ? $0.size > $1.size : $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Info Hash",value:torrent.hash).textSelection(.enabled)
                    LabeledContent("Pieces",value:"\(torrent.count) × " + Metrics.size(Int64(torrent.piece)))
                    if torrent.locked { Label("Private",systemImage:"lock") }
                    if let comment = torrent.comment { Text(comment) }
                    if let creator = torrent.creator { Text(creator) }
                    if let date = torrent.date { Text(date,style:.date) }
                    ForEach(torrent.trackers.flatMap { $0 },id:\.self) { Text(URL(string:$0)?.host ?? "—") }
                } header: { Text("aria2 · BitTorrent v1") }
                NavigationLink("diagnostics") { Diagnostics(item:item,torrent:torrent) }.onAppear { library.inspect(item.attempt,true) }
                if choosing {
                    Picker("seedPolicy",selection:$torrent.seed) {
                        Text("defaultPolicy").tag(String?.none)
                        ForEach(Policy.seeds,id:\.self) { Text(tr($0)).tag(Optional($0)) }
                    }
                    if !torrent.locked {
                        Toggle("appendGlobal",isOn:$torrent.global)
                        NavigationLink("trackers") { TrackerEditor(list:$torrent.extras) }
                        ForEach(torrent.trackers.flatMap { $0 },id:\.self) { s in
                            Toggle(URL(string:s)?.host ?? "—",isOn:Binding(get:{ !torrent.disabled.contains(s) },set:{ on in
                                if on { torrent.disabled.removeAll { $0 == s } } else { torrent.disabled.append(s) }
                            }))
                        }
                    }
                    Section {
                        Menu("selection") {
                            Button("all") { selected = Set(torrent.files.map(\.id)) }
                            Button("none") { selected.removeAll() }
                            Button("invert") { selected.formSymmetricDifference(torrent.files.map(\.id)) }
                            Button("largest") { selected = Set(torrent.files.max { $0.size < $1.size }.map { [$0.id] } ?? []) }
                            Button("video") {
                                selected = Set(torrent.files.filter {
                                    UTType(filenameExtension:($0.path as NSString).pathExtension)?.conforms(to:.movie) == true
                                }.map(\.id))
                            }
                        }
                        let bytes = torrent.files.reduce(Int64(0)) { $0 + (selected.contains($1.id) ? $1.size : 0) }
                        Text("\(selected.count) / \(torrent.files.count) · " + Metrics.size(bytes) + " / " + Metrics.size(torrent.total))
                        let space = try? URL.documentsDirectory.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey])
                        LabeledContent("free",value:Metrics.size(space?.volumeAvailableCapacityForImportantUsage ?? -1))
                    } footer: { Text("boundary") }
                } else if item.phase == .completed {
                    Button("export") { export = ExportTarget(id:folder) }
                    Button("delete",role:.destructive) { confirm = true }
                }
                Toggle("sortSize",isOn:$sizeOrder)
                let grouped = self.grouped
                ForEach(grouped.keys.sorted(),id:\.self) { dir in
                    let members = grouped[dir] ?? []
                    Section {
                        if !collapsed.contains(dir) {
                            ForEach(members) { file in row(file) }
                        }
                    } header: {
                        HStack {
                            Button(dir.isEmpty ? "/" : dir) {
                                if !collapsed.insert(dir).inserted { collapsed.remove(dir) }
                            }
                            Spacer()
                            if choosing {
                                Button("selection") {
                                    let ids = Set(members.map(\.id))
                                    if ids.isSubset(of:selected) { selected.subtract(ids) } else { selected.formUnion(ids) }
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text:$query)
            .quickLookPreview($preview)
            .sheet(item:$export) { ExportPicker(file:$0.id) }
            .confirmationDialog("deleteWarning",isPresented:$confirm) {
                Button("delete",role:.destructive) {
                    do { try FileManager.default.removeItem(at:Torrent.root(item.attempt)); library.forget(item); dismiss() }
                    catch { library.message = error.localizedDescription }
                }
            }
            .task { if selected.isEmpty { selected = Set(torrent.chosen) } }
            .navigationTitle(torrent.name)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("close") { dismiss() } }
                if choosing {
                    ToolbarItem(placement:.confirmationAction) {
                        Button("start") {
                            torrent.chosen = selected.sorted()
                            library.choose(item,torrent)
                            dismiss()
                        }.disabled(selected.isEmpty)
                    }
                }
            }
        }
        // Keep detailed sampling alive when the list pushes Diagnostics.
        .onAppear { library.inspect(item.attempt,true) }
        .onDisappear { library.inspect(item.attempt,false) }
    }
    var grouped: [String:[TorrentFile]] { Dictionary(grouping:files) { ($0.path as NSString).deletingLastPathComponent } }

    @ViewBuilder func row(_ file: TorrentFile) -> some View {
        let url = folder.appendingPathComponent(file.path)
        if choosing {
            Button {
                if !selected.insert(file.id).inserted { selected.remove(file.id) }
            } label: {
                HStack {
                    FileGlyph(name:file.path)
                    VStack(alignment:.leading) {
                        Text(url.lastPathComponent).foregroundStyle(.primary)
                        Text(Metrics.size(file.size)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName:selected.contains(file.id) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(.tint)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        } else {
        HStack {
            FileGlyph(name:file.path)
            VStack(alignment:.leading) {
                Text(url.lastPathComponent)
                Text(Metrics.size(file.size)).font(.caption)
                if let bytes = library.snapshots[item.attempt]?.files[file.id], file.size > 0 {
                    ProgressView(value:Double(bytes)/Double(file.size))
                }
            }
            Spacer()
            if (item.phase == .completed || library.snapshots[item.attempt]?.files[file.id] == file.size) && selected.contains(file.id) && url.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/") {
                Menu {
                    Button("preview") { preview = url }
                    ShareLink(item:url)
                    Button("export") { export = ExportTarget(id:url) }
                } label: { Image(systemName:"ellipsis.circle") }
            }
        }
        }
    }
}
