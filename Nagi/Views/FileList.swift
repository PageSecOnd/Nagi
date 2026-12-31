import SwiftUI
import QuickLookThumbnailing

struct DiskItem:Identifiable,Sendable {
    let url:URL
    let folder:Bool
    let size:Int64
    let date:Date
    var id:URL { url }
    var name:String { url.lastPathComponent }
    static func scan(_ folder:URL) throws -> [Self] {
        guard (folder.resolvingSymlinksInPath().path+"/").hasPrefix(Files.directory.resolvingSymlinksInPath().path+"/") else { throw CocoaError(.fileReadNoPermission) }
        let keys:Set<URLResourceKey> = [.isRegularFileKey,.isDirectoryKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]
        return try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles).compactMap { url in
            guard let v = try? url.resourceValues(forKeys:keys),v.isSymbolicLink != true,v.isDirectory == true || v.isRegularFile == true else { return nil }
            return Self(url:url,folder:v.isDirectory == true,size:Int64(v.fileSize ?? 0),date:v.contentModificationDate ?? .distantPast)
        }
    }
}
struct Thumb:View {
    static let cache:NSCache<NSString,UIImage> = {
        let c = NSCache<NSString,UIImage>()
        c.countLimit = 160; c.totalCostLimit = 24*1024*1024
        return c
    }()
    let file:DiskItem
    @State var image:UIImage?
    var body:some View {
        Group {
            if file.folder { Image(systemName:"folder.fill").foregroundStyle(.tint).font(.title) }
            else if let image { Image(uiImage:image).resizable().scaledToFit().clipShape(.rect(cornerRadius:6)) }
            else { FileGlyph(name:file.name) }
        }.task(id:file.date) {
            guard ["图片","视频"].contains(Sea.category(file.name)) else { return }
            let key = "\(file.url.path)-\(file.date.timeIntervalSince1970)" as NSString
            if let cached = Self.cache.object(forKey:key) { image = cached;return }
            let request = QLThumbnailGenerator.Request(fileAt:file.url,size:CGSize(width:104,height:104),scale:2,representationTypes:.thumbnail)
            if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for:request),!Task.isCancelled {
                image = rep.uiImage
                Self.cache.setObject(rep.uiImage,forKey:key,cost:208*208*4)
            }
        }
    }
}
struct FileList:View {
    @Environment(Library.self) var lib
    @Binding var preview:URL?
    @AppStorage("fileGrid") var grid = false
    @AppStorage("fileSort") var sort = 0
    @State var path:[URL] = []
    @State var rows = [DiskItem]()
    @State var search = ""
    @State var name = ""
    @State var selected = Set<URL>()
    @State var editing = false
    @State var renaming = false
    @State var removing = [URL]()
    @State var target:URL?
    @State var info:ExportTarget?
    @State var exporting:ExportTarget?
    @State var moving = [URL]()
    @State var revision = 0
    var folder:URL { path.last ?? Files.directory }
    var matches:[DiskItem] {
        rows.filter { search.isEmpty || $0.name.localizedStandardContains(search) }.sorted { a,b in
            if a.folder != b.folder { return a.folder }
            if sort == 1 { return a.size > b.size }
            if sort == 2 { return a.date > b.date }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
    func reload() { selected.removeAll(); revision += 1 }
    var contents:some View {
        VStack {
            if !path.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        Button("Downloads") { path = [];reload() }
                        ForEach(path,id:\.self) { u in
                            Image(systemName:"chevron.right").font(.caption)
                            Button(u.lastPathComponent) { if let n = path.firstIndex(of:u) { path = Array(path.prefix(n+1));reload() } }
                        }
                    }.padding(.horizontal)
                }
            }
            if grid {
                ScrollView { LazyVGrid(columns:[GridItem(.adaptive(minimum:112))],spacing:18) { ForEach(matches) { row($0) } }.padding() }
            } else {
                List(matches) { f in
                    row(f).swipeActions(allowsFullSwipe:false) { Button("delete",role:.destructive) { removing = [f.url] } }
                }.listStyle(.plain)
            }
            if editing && !selected.isEmpty {
                HStack {
                    ShareLink(items:Array(selected))
                    Button("移动") { moving = Array(selected) }
                    Button("delete",role:.destructive) { removing = Array(selected) }
                }.padding().glassEffect()
            }
        }
    }
    var body:some View {
        contents
        .overlay { if matches.isEmpty { ContentUnavailableView("emptyFolder",systemImage:"folder").allowsHitTesting(false) } }
        .searchable(text:$search)
        .toolbar {
            ToolbarItem(placement:.topBarLeading) {
                Menu {
                    Button(grid ? "列表":"网格") { grid.toggle() }
                    Picker("order",selection:$sort) { Text("名称").tag(0);Text("大小").tag(1);Text("修改时间").tag(2) }
                    Button("新建文件夹") { target = nil;name = "";renaming = true }
                    Button(editing ? "完成":"选择") { editing.toggle();selected.removeAll() }
                } label: { Image(systemName:"ellipsis.circle") }
            }
        }
        .task(id:revision) {
            let current = folder
            do {
                let files = try await Task.detached { try DiskItem.scan(current) }.value
                if !Task.isCancelled { rows = files }
            } catch { lib.message = error.localizedDescription }
        }
        .onChange(of:lib.files) { reload() }
        .refreshable { reload() }
        .alert(target == nil ? "新建文件夹":tr("rename"),isPresented:$renaming) {
            TextField("name",text:$name)
            Button("close",role:.cancel) {}
            Button("save") {
                if let target { lib.rename(target,to:name) }
                else {
                    do { try FileManager.default.createDirectory(at:Files.available(name,in:folder),withIntermediateDirectories:false) }
                    catch { lib.message = error.localizedDescription }
                }
                reload()
            }.disabled(name.isEmpty)
        }
        .confirmationDialog("删除所选文件和文件夹内的全部内容？",isPresented:Binding(get:{!removing.isEmpty},set:{ if !$0 { removing = [] } }),titleVisibility:.visible,presenting:removing) { urls in
            Button("delete",role:.destructive) { for u in urls { lib.deleteFile(u) };reload() }
        }
        .sheet(item:$info) { f in NavigationStack { Form { FileInfo(url:f.id) }.navigationTitle(f.id.lastPathComponent) } }
        .sheet(item:$exporting) { f in ExportPicker(file:f.id) }
        .sheet(isPresented:Binding(get:{!moving.isEmpty},set:{ if !$0 { moving = [] } })) {
            NavigationStack {
                Destination(folder:Files.directory) { dest in
                    do { for u in moving { try lib.relocate(u,into:dest,name:u.lastPathComponent) } }
                    catch { lib.message = error.localizedDescription }
                    moving = [];reload()
                }
            }
        }
    }
    func row(_ f:DiskItem) -> some View {
        let layout = grid ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing:12))
        return layout {
            if editing { Image(systemName:selected.contains(f.url) ? "checkmark.circle.fill":"circle") }
            Thumb(file:f).frame(width:grid ? 92:46,height:grid ? 88:46)
            VStack(alignment:grid ? .center:.leading) {
                Text(f.name).lineLimit(2).truncationMode(.middle)
                Text(f.folder ? f.date.formatted(date:.numeric,time:.omitted) : Metrics.size(f.size)).font(.caption).foregroundStyle(.secondary)
            }
            if !grid { Spacer() }
        }.contentShape(Rectangle()).onTapGesture {
            if editing { if !selected.insert(f.url).inserted { selected.remove(f.url) } }
            else if f.folder { path.append(f.url);search = "";reload() }
            else { preview = f.url }
        }.contextMenu {
            if !f.folder {
                Button("文件信息",systemImage:"info.circle") { info = ExportTarget(id:f.url) }
                Button("preview",systemImage:"eye") { preview = f.url }
            }
            ShareLink(item:f.url)
            Button("export",systemImage:"folder.badge.plus") { exporting = ExportTarget(id:f.url) }
            Button("rename",systemImage:"pencil") { target = f.url;name = f.name;renaming = true }
            Button("移动",systemImage:"folder") { moving = [f.url] }
            Button("delete",systemImage:"trash",role:.destructive) { removing = [f.url] }
        }
    }
}
struct Destination:View {
    let folder:URL
    let move:(URL)->Void
    @State var folders = [DiskItem]()
    var body:some View {
        List {
            Button("移到这里") { move(folder) }
            ForEach(folders) { f in NavigationLink(f.name) { Destination(folder:f.url,move:move) } }
        }.navigationTitle(folder.lastPathComponent).task {
            let dir = folder
            folders = (try? await Task.detached { try DiskItem.scan(dir).filter(\.folder) }.value) ?? []
        }
    }
}
struct ExportPicker: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [file], asCopy: true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
