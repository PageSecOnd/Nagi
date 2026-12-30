import SwiftUI

struct FileList: View {
    @Environment(Library.self) private var library
    @Binding var preview: URL?
    @State private var target: URL?
    @State private var name = ""
    @State private var renaming = false
    @State private var deleting = false
    @State private var exporting = false
    @State private var search = ""

    var body: some View {
        let matches = library.files.filter { search.isEmpty || $0.lastPathComponent.localizedStandardContains(search) }
        List(matches, id: \.self) { file in
            HStack {
                Button { preview = file } label: {
                    HStack(spacing: 14) {
                        FileGlyph(name: file.lastPathComponent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.lastPathComponent).foregroundStyle(.primary).lineLimit(2).truncationMode(.middle)
                            Text(Metrics.size(Files.size(file))).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Menu { actions(file) } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                    .accessibilityLabel("actions")
            }
            .contextMenu { actions(file) }
            .swipeActions(allowsFullSwipe: false) {
                Button("delete", systemImage: "trash", role: .destructive) { target = file; deleting = true }
            }
        }
        .onAppear { library.refresh() }
        .refreshable { await MainActor.run { library.refresh() } }
        .searchable(text: $search)
        .overlay {
            if library.files.isEmpty { ContentUnavailableView("emptyFolder", systemImage: "folder") }
            else if matches.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .alert("rename", isPresented: $renaming) {
            TextField("name", text: $name)
            Button("close", role: .cancel) {}
            Button("save") { if let target { library.rename(target, to: name) } }.disabled(name.isEmpty)
        }
        .confirmationDialog("deleteWarning", isPresented: $deleting, titleVisibility: .visible) {
            Button("delete", role: .destructive) { if let target { library.deleteFile(target) } }
        }
        .sheet(isPresented: $exporting) { if let target { ExportPicker(file: target) } }
    }

    @ViewBuilder private func actions(_ file: URL) -> some View {
        Button("preview", systemImage: "eye") { preview = file }
        ShareLink(item: file)
        Button("export", systemImage: "folder.badge.plus") { target = file; exporting = true }
        Button("rename", systemImage: "pencil") { target = file; name = file.lastPathComponent; renaming = true }
        Button("delete", systemImage: "trash", role: .destructive) { target = file; deleting = true }
    }
}

private struct ExportPicker: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [file], asCopy: true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
