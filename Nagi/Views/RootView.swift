import SwiftUI
import UniformTypeIdentifiers
import QuickLook

enum Page: String, CaseIterable, Identifiable {
    case transfers, completed, files, settings
    var id: Self { self }
    var icon: String {
        switch self {
        case .transfers: "arrow.down.circle"
        case .completed: "checkmark.circle"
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
    @State private var preview: URL?

    var body: some View {
        Group {
            if library.loading {
                ProgressView("restoring")
            } else if let problem = library.startupError {
                ContentUnavailableView {
                    Label("unavailable", systemImage: "externaldrive.badge.exclamationmark")
                } description: { Text(problem) } actions: {
                    Button("retry") { Task { await library.restore() } }
                }
            } else if UIDevice.current.userInterfaceIdiom == .pad {
                NavigationSplitView {
                    List(Page.allCases, selection: Binding<Page?>(
                        get: { selected }, set: { if let page = $0 { selected = page } }
                    )) { page in
                        NavigationLink(value: page) { Label(tr(page.rawValue), systemImage: page.icon) }
                    }.navigationTitle("Nagi")
                } detail: { detail(selected) }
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
        .sheet(isPresented: $adding) { AddView(choice: library.engineChoice) { url, choice in
            selected = .transfers
            library.add(url, choice: choice)
        } }
        .alert("problem", isPresented: Binding(get: { library.message != nil },
                                             set: { if !$0 { library.message = nil } })) {
            Button("ok") { library.message = nil }
        } message: { Text(library.message ?? "") }
        .onChange(of: scene) { _, phase in
            if phase == .active && !library.loading { library.refresh() }
            if phase == .background { library.save() }
        }
        .sensoryFeedback(.success, trigger: library.items.count) { old, new in new > old }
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
            case .transfers, .completed:
                TaskList(completed: page == .completed, preview: $preview)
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
                        .accessibilityIdentifier("addDownload")
                }
            }
        }
    }
}

struct AddView: View {
    @State var choice: EngineChoice
    var link: URL? { Links.parse(input) ?? Torrent.magnet(input.trimmingCharacters(in:.whitespacesAndNewlines)) }
    let submit: (URL, EngineChoice) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("linkHint", text: $input, axis: .vertical)
                        .lineLimit(2...6).focused($focused)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL).accessibilityIdentifier("linkField")
                    PasteButton(payloadType: String.self) { strings in input = strings.first ?? "" }
                } footer: {
                    if !input.isEmpty && link == nil { Text("invalid").foregroundStyle(.red) }
                    else if Links.parse(input)?.scheme?.lowercased() == "http" { Text("insecure") }
                    else { Text("privacy") }
                }
                Section {
                    EnginePicker(selection: $choice)
                } footer: { Text("autoHint") }
                Button {
                    if let url = link { submit(url, choice); dismiss() }
                } label: { Label("start", systemImage: "arrow.down").frame(maxWidth: .infinity) }
                    .buttonStyle(.glassProminent).disabled(link == nil)
                    .listRowBackground(Color.clear).accessibilityIdentifier("startDownload")
            }
            .navigationTitle("add").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("close") { dismiss() } } }
            .onAppear { focused = true }
        }
        .presentationDetents([.large])
    }
}

struct SettingsView: View {
    @Environment(Library.self) private var library
    var body: some View {
        @Bindable var library = library
        Form {
            Section {
                EnginePicker(selection: $library.engineChoice)
                NavigationLink("backgroundSettings") { BackgroundSettings() }
                NavigationLink("p2p") { P2PSettings() }
                NavigationLink("ariaSettings") { AriaSettingsView() }
            } footer: { Text("autoHint") }
            Section {
                Stepper(value: $library.limit, in: 1...8) {
                    LabeledContent("concurrency", value: String(library.limit))
                }
                Toggle("notify", isOn: Binding(get: { library.notifications }, set: { value in
                    if value { Task { await library.allowNotifications() } }
                    else { library.notifications = false }
                }))
            } footer: { Text("background") }
            Section {
                LabeledContent("folder", value: "Documents/Downloads")
                LabeledContent("version", value: "0.2.0")
            } footer: { Text("privacy") }
        }
    }
}
