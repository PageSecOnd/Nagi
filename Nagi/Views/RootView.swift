import SwiftUI
import UniformTypeIdentifiers
import QuickLook

enum Page: String, CaseIterable, Identifiable {
    case transfers, stats, files, settings
    var id: Self { self }
    var icon: String {
        switch self {
        case .transfers: "arrow.down.circle"
        case .stats: "chart.xyaxis.line"
        case .files: "folder"
        case .settings: "gearshape"
        }
    }
}

struct RootView: View {
    @Environment(Library.self) private var library
    @Environment(\.scenePhase) private var scene
    @State private var selected: Page = .transfers
    @State private var importing = false
    @State private var picked: URL?
    @State private var parsing = false
    @State private var imported: Download?
    @State private var pendingOpen: URL?
    @State private var adding = false
    @State var importPending = false
    @State private var preview: URL?

    @Environment(\.horizontalSizeClass) var size
    @Environment(\.colorSchemeContrast) var contrast
    @AppStorage("accent") var accent = 0
    @AppStorage("theme") var theme = 0
    @State var desk = Desk()
    @State var width:CGFloat = 0
    var wide:Bool { size == .regular && width >= 740 }
    var navigation: some View {
        Group {
            if library.loading {
                ProgressView("restoring")
            } else if let problem = library.startupError {
                ContentUnavailableView {
                    Label("unavailable", systemImage: "externaldrive.badge.exclamationmark")
                } description: { Text(problem) } actions: {
                    Button("retry") { Task { await library.restore() } }
                }
            } else if wide && selected == .transfers {
                NavigationSplitView {
                    sidebar.navigationSplitViewColumnWidth(min:180,ideal:210,max:280)
                } content: {
                    detail(.transfers).navigationSplitViewColumnWidth(min:285,ideal:455,max:900)
                } detail: {
                    NavigationStack {
                        if let item = library.items.first(where:{$0.id == desk.selected}) {
                            Inspector(item:item).id(item.id)
                        } else { ContentUnavailableView("选择传输任务",systemImage:"sidebar.right") }
                    }
                }.navigationSplitViewStyle(.balanced)
            } else if wide {
                NavigationSplitView { sidebar } detail: { NavigationStack { detail(selected) } }
            } else {
                TabView(selection: $selected) {
                    ForEach(Page.allCases) { page in
                        Tab(tr(page.rawValue), systemImage: page.icon, value: page) {
                            NavigationStack { detail(page) }
                        }
                    }
                }
            }
        }
    }
    var workspace:some View {
        navigation
        .onGeometryChange(for:CGFloat.self) { $0.size.width } action: { width = $0 }
        .tint(contrast == .increased ? Color.blue : Sea.accents.indices.contains(accent) ? Sea.accents[accent] : .blue)
        .preferredColorScheme(theme == 0 ? nil : theme == 1 ? .light : .dark)
        .background {
            Button("settings") { selected = .settings }.keyboardShortcut(",",modifiers:.command).opacity(0).accessibilityHidden(true)
        }
        .onChange(of:wide) { _,v in desk.split = v }
        .onChange(of:desk.add) { adding = true }
        .onChange(of:desk.importFile) { importPending = true;adding = false }
        .onChange(of:desk.stats) { selected = .stats }
        .sensoryFeedback(.error,trigger:library.message) { _,v in v != nil }
        .quickLookPreview($preview)
        .onOpenURL { url in
            if library.loading { pendingOpen = url } else { open(url) }
        }
        .onChange(of: library.loading) { _, loading in
            if !loading, let url = pendingOpen {
                pendingOpen = nil
                open(url)
            }
        }
        .overlay { if parsing { ProgressView("readingTorrent").padding().glassEffect() } }
    }
    var body:some View {
        workspace
        .sheet(isPresented: $importing, onDismiss: {
            if let url = picked {
                picked = nil
                open(url)
            }
        }) {
            TorrentPicker { url in
                picked = url
                importing = false
            }
        }
        .sheet(item: $imported) { item in
            if let torrent = item.manifest { TorrentView(item:item,torrent:torrent) }
        }
        .sheet(isPresented: $adding,onDismiss:{ if importPending { importPending = false;importing = true } }) { AddView(choice:library.engineChoice,draft:library.options) { url,choice,settings in
            selected = .transfers
            desk.reset()
            library.add(url,choice:choice,settings:settings)
        } }
        .alert("problem", isPresented: Binding<Bool>(get: { library.message != nil },
                                             set: { if !$0 { library.message = nil } })) {
            Button("ok") { library.message = nil }
        } message: { Text(library.message ?? "") }
        .onChange(of: scene) { _, phase in
            if phase == .active && !library.loading { library.refresh() }
            if phase == .background { library.save() }
        }
        .environment(desk)
        .sensoryFeedback(.success, trigger: library.items.count) { old, new in new > old }
    }

    var sidebar:some View {
        List {
            Section("transfers") {
                ForEach(Desk.phases + ["Web","BT"],id:\.self) { key in
                    Button {
                        desk.reset()
                        if key == "Web" || key == "BT" { desk.kind = key } else { desk.phase = key }
                        selected = .transfers
                    } label: {
                        Label(tr(key),systemImage:Desk.icons[key] ?? "tray")
                            .foregroundStyle(selected == .transfers && (desk.kind == "全部" ? desk.phase : desk.kind) == key ? Color.accentColor : .primary)
                    }.badge(library.items.filter { $0.matches(key) }.count)
                }
            }
            Section {
                ForEach(Page.allCases.filter { $0 != .transfers }) { p in
                    Button(tr(p.rawValue),systemImage:p.icon) { selected = p }
                }
            }
        }.listStyle(.sidebar).navigationTitle("Nagi")
    }

    private func open(_ url: URL) {
        selected = .transfers
        if url.isFileURL {
            parsing = true
            Task {
                defer { parsing = false }
                do { imported = try await library.importTorrent(url) }
                catch { library.message = error.localizedDescription }
            }
        } else if let link = Torrent.magnet(url.absoluteString) {
            library.add(link,choice:.aria2)
        } else { library.message = tr("badTorrent") }
    }

    private func detail(_ page: Page) -> some View {
        Group {
            switch page {
            case .transfers: TaskList(preview:$preview)
            case .stats: Statistics()
            case .files: FileList(preview: $preview)
            case .settings: SettingsView()
            }
        }
        .navigationTitle(tr(page.rawValue))
        .toolbar {
            if page != .settings {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("importTorrent", systemImage:"doc.badge.plus") { importing = true }
                        .accessibilityIdentifier("importTorrent")
                        .disabled(parsing)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("add", systemImage: "plus") { adding = true }
                        .keyboardShortcut("n",modifiers:.command).accessibilityIdentifier("addDownload")
                }
            }
        }
    }
}
