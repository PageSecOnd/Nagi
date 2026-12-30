import Foundation
import SwiftData

@MainActor
final class History {
    private let container: ModelContainer
    let context: ModelContext

    init(memory: Bool = false) throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: memory)
        let db = try ModelContainer(for: Download.self, configurations: config)
        container = db
        context = db.mainContext
        context.autosaveEnabled = false
    }

    func load() throws -> [Download] {
        try context.fetch(FetchDescriptor<Download>(sortBy: [SortDescriptor(\Download.created)]))
    }
}
