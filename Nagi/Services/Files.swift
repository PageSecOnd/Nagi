import Foundation

enum Files {
    static let directory = URL.documentsDirectory.appending(path: "Downloads", directoryHint: .isDirectory)
    static let staging = URL.applicationSupportDirectory.appending(path: "Incoming", directoryHint: .isDirectory)

    static func prepare() throws {
        for folder in [directory, staging] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    static func clean(_ raw: String) -> String {
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:\u{202e}"))
        let value = raw.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        var result = ""
        for ch in value {
            guard result.utf8.count + ch.utf8.count <= 215 else { break }
            result.append(ch)
        }
        return result.isEmpty ? "Download" : result
    }

    static func available(_ name: String, in folder: URL = directory) -> URL {
        let base = clean(name)
        let ext = (base as NSString).pathExtension
        let stem = (base as NSString).deletingPathExtension
        var target = folder.appendingPathComponent(base)
        var index = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent(stem + " (\(index))" + (ext.isEmpty ? "" : "." + ext))
            index += 1
        }
        return target
    }

    static func incoming(_ token: UUID) -> URL { staging.appendingPathComponent(token.uuidString) }

    static func list() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles]).filter {
                let info = try $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                return info.isRegularFile == true && info.isSymbolicLink != true
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func size(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1)
    }
}
