import SwiftUI
import UniformTypeIdentifiers

struct TorrentPicker: UIViewControllerRepresentable {
    let finish: @MainActor (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // File providers may label torrents as generic data or a provider-specific UTI.
        // Accept files broadly and validate the copied bytes before creating a task.
        let types: [UTType] = [.init(importedAs: "org.bittorrent.torrent"), .data, .item]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    @MainActor final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let finish: @MainActor (URL?) -> Void
        init(_ finish: @escaping @MainActor (URL?) -> Void) { self.finish = finish }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }
    }
}
