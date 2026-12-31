import SwiftUI
import UniformTypeIdentifiers

enum Sea {
    static let accents:[Color] = [Color(red:0.02,green:0.48,blue:0.76),.teal,.indigo,.orange,.pink,.blue]
    static let gap:CGFloat = 12
    static let technical = Font.caption.monospaced()
    static func speed(_ bytes:Int64) -> String { Metrics.size(bytes)+"/s" }
    static func percent(_ value:Double?) -> String {
        value.map { $0.formatted(.percent.precision(.fractionLength(1))) } ?? "—"
    }
    static func category(_ name:String) -> String { Classification.category(name) }
    static let icons = ["应用":"app.dashed","视频":"film","图片":"photo","音频":"waveform","文档":"doc.text","压缩包":"doc.zipper","其他":"doc"]
    static func space() async -> String {
        await Task.detached {
            let n = try? Files.directory.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
            return Metrics.size(n ?? -1)
        }.value
    }
}
extension Download {
    var kind:String { source.scheme == "magnet" ? "Magnet" : manifest != nil ? "BitTorrent" : source.scheme?.uppercased() ?? "—" }
    func matches(_ key:String) -> Bool {
        key == "全部" || state == key || kind == key || engine.title == key || category == key ||
        (key == "BT" && manifest != nil) || (key == "Web" && manifest == nil)
    }
}
struct FileGlyph:View {
    let name:String
    @ScaledMetric var size:CGFloat = 24
    var body:some View {
        Image(systemName:Sea.icons[Sea.category(name)] ?? "doc")
            .font(.system(size:min(40,size),weight:.medium)).symbolRenderingMode(.hierarchical)
            .foregroundStyle(.tint).frame(width:min(54,size+12)).accessibilityHidden(true)
    }
}
struct PhaseLabel:View {
    @Environment(Library.self) var lib
    let item:Download
    var style:(String,Color,String) {
        if item.phase == .running {
            if lib.snapshots[item.attempt]?.state == 1 { return ("checkmark.shield",.purple,"checking") }
            if item.manifest?.metadata == true { return ("magnifyingglass",.accentColor,"resolving") }
        }
        switch item.phase {
        case .completed:return ("checkmark.circle.fill",.green,item.state)
        case .seeding:return ("arrow.up.circle",.teal,item.state)
        case .failed:return ("exclamationmark.triangle",.red,item.state)
        case .paused,.pausing:return ("pause.circle",.orange,item.state)
        case .running:return ("arrow.down.circle",.accentColor,item.state)
        default:return ("clock",.secondary,item.state)
        }
    }
    var body:some View { Label(tr(style.2),systemImage:style.0).foregroundStyle(style.1) }
}
struct MeterLine:View {
    let item:Download
    @Environment(\.accessibilityReduceMotion) var reduced
    var body:some View {
        if let value = item.fraction {
            ProgressView(value:value).tint(item.phase == .completed ? .green : Color.accentColor)
                .animation(reduced ? nil : .linear(duration:0.22),value:value)
        } else if item.phase == .running { ProgressView().controlSize(.small) }
    }
}
struct Control:View {
    let item:Download
    @Environment(Library.self) var lib
    var body:some View {
        if [.running,.seeding,.queued].contains(item.phase) {
            Button("pause",systemImage:"pause.circle") { lib.pause(item) }
        } else if item.phase.canRetry {
            Button(tr(item.phase == .paused ? "resume" : "retry"),systemImage:"play.circle") { lib.retry(item) }
        }
    }
}
struct Summary:View {
    @Environment(Library.self) var lib
    @State private var space = "—"
    var body:some View {
        let running = lib.items.filter { $0.phase.occupiesSlot }
        let down = running.reduce(Int64(0)) { $0+lib.rate($1) }
        let up = running.reduce(Int64(0)) { $0+lib.upload($1) }
        VStack(alignment:.leading,spacing:6) {
            ViewThatFits {
                HStack(spacing:16) { rates(down,up) }
                VStack(alignment:.leading) { rates(down,up) }
            }.font(.headline)
            Text("活跃 \(running.count)  ·  等待 \(lib.items.filter { $0.phase == .queued }.count)  ·  可用 \(space)")
                .font(.caption).foregroundStyle(.secondary)
        }.monospacedDigit().task { space = await Sea.space() }
    }
    @ViewBuilder func rates(_ d:Int64,_ u:Int64) -> some View {
        Label(Sea.speed(d),systemImage:"arrow.down").foregroundStyle(.tint)
        Label(Sea.speed(u),systemImage:"arrow.up").foregroundStyle(.teal)
    }
}
