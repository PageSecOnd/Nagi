import ActivityKit
struct NagiAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        let name: String
        let count: Int
        let progress: Double?
        let rate: String
        let sizes: String
        let eta: String
        let status: String
        let island: Bool
    }
}
