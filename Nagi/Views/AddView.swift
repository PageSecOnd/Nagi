import SwiftUI

struct AddView:View {
    @State var choice:EngineChoice
    @State var draft:AriaOptions
    let submit:(URL,EngineChoice,AriaOptions?) -> Void
    @Environment(Library.self) var library
    @Environment(Desk.self) var desk
    @Environment(\.dismiss) var dismiss
    @State private var input = ""
    @State private var free = "—"
    @State private var headers = ""
    @State private var limit = 0
    @State private var duplicate = false
    @FocusState private var focused:Bool
    var lines:[String] { input.split(whereSeparator:\.isNewline).map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty } }
    var links:[URL] { lines.compactMap { Links.parse($0) ?? Torrent.magnet($0) } }
    var custom:Bool { choice != .urlSession && links.contains { $0.scheme != "magnet" && $0.pathExtension.lowercased() != "torrent" } }
    func start() {
        var seen = Set<URL>()
        var options = draft
        options.taskLimit = limit
        options.headers = headers
        for url in links where seen.insert(url).inserted { submit(url,choice,custom ? options : nil) }
        dismiss()
    }
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    TextField("linkHint",text:$input,axis:.vertical).lineLimit(3...8).focused($focused)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.default).accessibilityIdentifier("linkField")
                    PasteButton(payloadType:String.self) { strings in input = strings.joined(separator:"\n") }
                    Button("importTorrent",systemImage:"doc.badge.plus") { dismiss();desk.importFile.toggle() }
                } footer: {
                    if lines.count != links.count { Text("invalid").foregroundStyle(.red) }
                    else if links.contains(where:{$0.scheme == "http"}) { Text("insecure") }
                    else { Text("每行一个 HTTP、HTTPS 或 Magnet 链接。不会预先请求文件。") }
                }
                Section {
                    ForEach(Array(links.prefix(6).enumerated()),id:\.offset) { _,url in
                        if url.scheme == "magnet" { Label("Magnet",systemImage:"link") }
                        else { LabeledContent(Files.clean(url.lastPathComponent),value:Sea.category(url.lastPathComponent)) }
                    }
                    LabeledContent("可用空间",value:free)
                    LabeledContent("folder",value:"Documents/Downloads · HTTP")
                    EnginePicker(selection:$choice)
                } footer: { Text("BT 使用 aria2。自动模式下，前台创建的普通任务使用 aria2。") }
                if custom {
                    DisclosureGroup("高级 · aria2 HTTP") {
                        Picker("connections",selection:$draft.connections) { ForEach(AriaOptions.counts,id:\.self) { Text(String($0)).tag($0) } }
                        Picker("splits",selection:$draft.splits) { ForEach(AriaOptions.counts,id:\.self) { Text(String($0)).tag($0) } }
                        Stepper("最小分段 \(draft.minMiB) MiB",value:$draft.minMiB,in:1...1024)
                        LabeledContent("限速 KiB/s · 0 不限") { TextField("KiB/s",value:$limit,format:.number.grouping(.never)).keyboardType(.numberPad) }
                        Stepper("重试 \(draft.retries) 次",value:$draft.retries,in:0...100)
                        Stepper("重试间隔 \(draft.waitSeconds) s",value:$draft.waitSeconds,in:0...600)
                        TextField("User-Agent",text:$draft.agent).textInputAutocapitalization(.never)
                        TextField("Headers",text:$headers,axis:.vertical).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Text("每行一个字段。仅支持 Accept、Accept-Language、Cache-Control 和 HTTPS 根地址 Referer。重定向时可能转发，请勿输入凭据。").font(.caption).foregroundStyle(Privacy.allowed(headers) ? Color.secondary : .red)
                    }
                }
                Button {
                    let urls = Set(links)
                    if urls.count < links.count || library.items.contains(where:{urls.contains($0.source)}) { duplicate = true }
                    else { start() }
                } label: { Label("start",systemImage:"arrow.down").frame(maxWidth:.infinity) }
                .buttonStyle(.glassProminent).listRowBackground(Color.clear).accessibilityIdentifier("startDownload")
                .disabled(links.isEmpty || links.count != lines.count || (custom && (!Privacy.allowed(headers) || !(0...1048576).contains(limit) || draft.validated.agent != draft.agent)))
            }
            .confirmationDialog("包含重复链接，批次内将合并相同地址。仍要添加？",isPresented:$duplicate,titleVisibility:.visible) { Button("start") { start() } }
            .navigationTitle("add").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("close") { dismiss() }.keyboardShortcut(.cancelAction) } }
            .task { focused = true; free = await Sea.space() }
        }
    }
}
